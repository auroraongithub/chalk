import Foundation
import Observation

/// One editable row: a block flattened with its depth in the tree.
struct Row: Identifiable, Hashable {
    var id = UUID()
    var kind: Block.Kind
    var text: String = ""
    var depth: Int = 0
    var checked = false
    var toggle = false
    var color: String?
    var icon: String?
    var language: String?
    var url: String?
    var width: Double?
    var collapsed = false

    var isHeading: Bool { [.h1, .h2, .h3, .h4].contains(kind) }
    var foldable: Bool { kind == .toggle || (isHeading && toggle) }
    var hasText: Bool { ![.divider, .columns, .column, .callout, .empty, .image].contains(kind) }
    var isContainer: Bool { [.callout, .columns, .column].contains(kind) }
}

/// The notes being edited: a flat list of rows (tree <-> flat), with the editing operations.
@MainActor
@Observable
final class EditorDocument {
    var rows: [Row] = []
    /// Which row should take the keyboard, and where the cursor goes.
    var focus: (id: UUID, cursor: Int, token: Int)?
    var onChange: ((String) -> Void)?
    /// Folder that image paths like `images/x.jpg` are relative to.
    var baseDir: URL?
    /// The image showing its resize handle.
    var selectedImage: UUID?
    /// Cards being practiced from a Flashcards section (shown as a sheet by the editor).
    var practicing: [Flashcard]?
    /// The row being dragged to a new place.
    var dragging: UUID?
    private var token = 0
    private var undoStack: [[Row]] = []

    init(markdown: String = "") {
        load(markdown)
    }

    func load(_ md: String) {
        rows = Self.flatten(NotionMD.parse(md))
        if rows.isEmpty { rows = [Row(kind: .text)] }
    }

    var markdown: String { NotionMD.serialize(Self.tree(rows)) }

    func changed() {
        onChange?(markdown)
    }

    // MARK: tree <-> rows

    nonisolated static func flatten(_ blocks: [Block], depth: Int = 0) -> [Row] {
        var out: [Row] = []
        for b in blocks {
            out.append(Row(kind: b.kind, text: b.text, depth: depth, checked: b.checked, toggle: b.toggle, color: b.color,
                           icon: b.icon, language: b.language, url: b.url, width: b.width, collapsed: b.foldable))
            out += flatten(b.children, depth: depth + 1)
        }
        return out
    }

    nonisolated static func tree(_ rows: [Row]) -> [Block] {
        var i = 0
        return build(rows, &i, depth: 0)
    }

    nonisolated private static func build(_ rows: [Row], _ i: inout Int, depth: Int) -> [Block] {
        var out: [Block] = []
        while i < rows.count {
            let r = rows[i]
            if r.depth < depth { break }
            if r.depth > depth, !out.isEmpty {
                out[out.count - 1].children += build(rows, &i, depth: depth + 1)
                continue
            }
            i += 1
            var b = Block(kind: r.kind, text: r.text, checked: r.checked, toggle: r.toggle, color: r.color, icon: r.icon,
                          language: r.language, url: r.url)
            b.width = r.width
            b.id = r.id
            out.append(b)
        }
        return out
    }

    // MARK: visibility

    /// Rows not hidden inside a folded toggle.
    var visible: [Row] {
        var out: [Row] = []
        var hideBelow: Int?
        for r in rows {
            if let h = hideBelow {
                if r.depth > h { continue }
                hideBelow = nil
            }
            out.append(r)
            if r.foldable && r.collapsed { hideBelow = r.depth }
        }
        return out
    }

    func index(_ id: UUID) -> Int? { rows.firstIndex { $0.id == id } }

    /// `question :: answer` lines inside a section called Flashcards (a heading or toggle).
    func flashcards(under id: UUID) -> [Flashcard] {
        guard let i = index(id), [.h1, .h2, .h3, .h4, .toggle].contains(rows[i].kind),
              rows[i].text.lowercased().contains("flashcard") else { return [] }
        return rows[(i + 1)..<end(of: i)].compactMap { Flashcard(line: $0.text) }
    }

    /// Index after the row and all its children.
    func end(of i: Int) -> Int {
        var j = i + 1
        while j < rows.count, rows[j].depth > rows[i].depth { j += 1 }
        return j
    }

    func hasChildren(_ id: UUID) -> Bool {
        guard let i = index(id), i + 1 < rows.count else { return false }
        return rows[i + 1].depth > rows[i].depth
    }

    /// Number for a numbered-list row (1-based, counting siblings above it).
    func number(_ id: UUID) -> Int {
        guard let i = index(id) else { return 1 }
        let d = rows[i].depth
        var n = 1
        var j = i - 1
        while j >= 0 {
            if rows[j].depth < d { break }
            if rows[j].depth == d {
                if rows[j].kind == .numbered { n += 1 } else { break }
            }
            j -= 1
        }
        return n
    }

    /// The background of the nearest callout around a row.
    /// Depth of the callout a row sits in.
    func calloutDepth(_ id: UUID) -> Int {
        guard let i = index(id) else { return 0 }
        var d = rows[i].depth
        var j = i - 1
        while j >= 0 && d > 0 {
            if rows[j].depth < d {
                if rows[j].kind == .callout { return rows[j].depth }
                d = rows[j].depth
            }
            j -= 1
        }
        return 0
    }

    /// The last visible row of a callout gets the box's rounded bottom.
    func endsCallout(_ id: UUID) -> Bool {
        let v = visible
        guard let i = v.firstIndex(where: { $0.id == id }) else { return true }
        guard i + 1 < v.count else { return true }
        let next = v[i + 1]
        let mine = v[i].kind == .callout ? v[i].depth : calloutDepth(id)
        return next.depth <= mine
    }

    func calloutColor(_ id: UUID) -> String? {
        guard let i = index(id) else { return nil }
        var d = rows[i].depth
        var j = i - 1
        while j >= 0 && d > 0 {
            if rows[j].depth < d {
                if rows[j].kind == .callout { return rows[j].color ?? "gray_bg" }
                d = rows[j].depth
            }
            j -= 1
        }
        return nil
    }

    // MARK: undo

    func snapshot() {
        undoStack.append(rows)
        if undoStack.count > 100 { undoStack.removeFirst() }
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func undo() {
        guard let r = undoStack.popLast() else { return }
        rows = r
        changed()
    }

    // MARK: editing

    private var typingRow: UUID?
    private var typingAt: Date = .distantPast

    func setText(_ id: UUID, _ text: String) {
        guard let i = index(id), rows[i].text != text else { return }
        // one undo step per burst of typing in a row
        if typingRow != id || Date().timeIntervalSince(typingAt) > 2 { snapshot() }
        typingRow = id
        typingAt = .now
        rows[i].text = text
        changed()
    }

    func requestFocus(_ id: UUID, cursor: Int = Int.max) {
        token += 1
        focus = (id, cursor, token)
    }

    /// Pasted text with several lines: each line becomes its own row of the same kind.
    func paste(_ id: UUID, before: String, lines: [String], after: String) {
        guard let i = index(id), let first = lines.first else { return }
        snapshot()
        rows[i].text = before + first
        var at = i + 1
        var last = rows[i].id
        for (k, l) in lines.dropFirst().enumerated() {
            let isLast = k == lines.count - 2
            let r = Row(kind: continuing(rows[i].kind), text: l + (isLast ? after : ""), depth: rows[i].depth)
            rows.insert(r, at: at)
            at += 1
            last = r.id
        }
        if lines.count == 1 { rows[i].text += after }
        changed()
        let lastText = lines.count == 1 ? before + first : lines.last!
        requestFocus(last, cursor: (lastText as NSString).length)
    }

    /// Return key: the text after the cursor moves into a new row below.
    func split(_ id: UUID, before: String, after: String) {
        guard let i = index(id) else { return }
        snapshot()
        let r = rows[i]
        // Return on an empty list item ends the list
        if before.isEmpty && after.isEmpty && [.bullet, .numbered, .todo, .quote].contains(r.kind) {
            rows[i].kind = .text
            changed()
            requestFocus(r.id, cursor: 0)
            return
        }
        rows[i].text = before
        var new = Row(kind: continuing(r.kind), text: after, depth: r.depth)
        var at = i + 1
        if r.foldable {
            // a new row under an open toggle goes inside it, as its first child
            if r.collapsed { at = end(of: i) } else {
                new.depth = r.depth + 1
                new.kind = .text
            }
        } else if r.isHeading {
            new.kind = .text
        }
        rows.insert(new, at: at)
        changed()
        requestFocus(new.id, cursor: 0)
    }

    private func continuing(_ k: Block.Kind) -> Block.Kind {
        [.bullet, .numbered, .todo].contains(k) ? k : (k == .toggle ? .toggle : .text)
    }

    /// Backspace at the start of a row.
    func backspaceAtStart(_ id: UUID) {
        guard let i = index(id) else { return }
        snapshot()
        let r = rows[i]
        if r.kind != .text {
            rows[i].kind = .text
            rows[i].toggle = false
            changed()
            requestFocus(r.id, cursor: 0)
            return
        }
        if r.depth > 0 {
            outdent(id, snap: false)
            requestFocus(r.id, cursor: 0)
            return
        }
        guard let p = (0..<i).last(where: { rows[$0].hasText && isShown(rows[$0].id) }) else { return }
        let joinAt = (rows[p].text as NSString).length
        rows[p].text += r.text
        // children of the removed row move up a level
        let e = end(of: i)
        for j in (i + 1)..<e { rows[j].depth = max(0, rows[j].depth - 1) }
        rows.remove(at: i)
        changed()
        requestFocus(rows[p].id, cursor: joinAt)
    }

    func isShown(_ id: UUID) -> Bool { visible.contains { $0.id == id } }

    func insert(after id: UUID?, _ row: Row) {
        snapshot()
        if let id, let i = index(id) {
            var r = row
            r.depth = rows[i].depth
            rows.insert(r, at: end(of: i))
            if r.hasText { requestFocus(r.id, cursor: 0) }
        } else {
            rows.append(row)
            if row.hasText { requestFocus(row.id, cursor: 0) }
        }
        changed()
    }

    /// A "Key points" block: a callout in red text (drawn as a red rule with a red title), title line and a first point.
    func keyPoints(_ id: UUID) {
        guard let i = index(id) else { return }
        snapshot()
        let d = rows[i].depth
        let text = rows[i].text
        rows[i] = Row(id: rows[i].id, kind: .callout, depth: d, color: "red", icon: "📌")
        rows.insert(Row(kind: .text, text: "**Key points**", depth: d + 1), at: i + 1)
        let point = Row(kind: .bullet, text: text, depth: d + 1)
        rows.insert(point, at: i + 2)
        requestFocus(point.id)
        changed()
    }

    /// Turn a row into another kind (the / menu and "Turn into").
    func turn(_ id: UUID, into kind: Block.Kind, toggle: Bool = false, columns: Int = 0) {
        guard let i = index(id) else { return }
        snapshot()
        switch kind {
        case .divider:
            if rows[i].text.isEmpty { rows[i].kind = .divider } else { rows.insert(Row(kind: .divider, depth: rows[i].depth), at: i + 1) }
            let next = Row(kind: .text, depth: rows[i].depth)
            rows.insert(next, at: end(of: i))
            requestFocus(next.id, cursor: 0)
        case .callout:
            let d = rows[i].depth
            let text = rows[i].text
            rows[i] = Row(id: rows[i].id, kind: .callout, depth: d, color: "gray_bg", icon: "💡")
            let inner = Row(kind: .text, text: text, depth: d + 1)
            rows.insert(inner, at: i + 1)
            requestFocus(inner.id)
        case .columns:
            let d = rows[i].depth
            let text = rows[i].text
            rows[i] = Row(id: rows[i].id, kind: .columns, depth: d)
            var at = i + 1
            var first: UUID?
            for c in 0..<max(2, columns) {
                rows.insert(Row(kind: .column, depth: d + 1), at: at); at += 1
                let r = Row(kind: .text, text: c == 0 ? text : "", depth: d + 2)
                if first == nil { first = r.id }
                rows.insert(r, at: at); at += 1
            }
            if let first { requestFocus(first) }
        default:
            rows[i].kind = kind
            rows[i].toggle = toggle
            if rows[i].foldable { rows[i].collapsed = false }
            if kind == .todo { rows[i].checked = false }
            requestFocus(rows[i].id)
        }
        changed()
    }

    func indent(_ id: UUID) {
        guard let i = index(id), i > 0 else { return }
        // the row above (at the same or a deeper level) becomes the parent
        let maxDepth = rows[i - 1].depth + 1
        guard rows[i].depth < maxDepth else { return }
        snapshot()
        let e = end(of: i)
        for j in i..<e { rows[j].depth += 1 }
        if let p = (0..<i).last(where: { rows[$0].depth == rows[i].depth - 1 }), rows[p].foldable {
            rows[p].collapsed = false
        }
        changed()
    }

    func outdent(_ id: UUID, snap: Bool = true) {
        guard let i = index(id), rows[i].depth > 0 else { return }
        if snap { snapshot() }
        let e = end(of: i)
        for j in i..<e { rows[j].depth -= 1 }
        changed()
    }

    /// Moves a row with its children up or down past its neighbour at the same level.
    func move(_ id: UUID, up: Bool) {
        guard let i = index(id) else { return }
        let d = rows[i].depth
        let e = end(of: i)
        let block = Array(rows[i..<e])
        if up {
            guard let p = (0..<i).last(where: { rows[$0].depth <= d }), rows[p].depth == d else { return }
            snapshot()
            rows.removeSubrange(i..<e)
            rows.insert(contentsOf: block, at: p)
        } else {
            guard e < rows.count, rows[e].depth == d else { return }
            snapshot()
            let ne = end(of: e)
            let after = Array(rows[e..<ne])
            rows.replaceSubrange(i..<ne, with: after + block)
        }
        changed()
    }

    enum DropPlace { case before, after, inside }

    /// Drag and drop: put a row (with its children) after another row.
    func move(_ id: UUID, after target: UUID) {
        guard let t = index(target) else { return }
        move(id, to: target, place: rows[t].foldable && !rows[t].collapsed ? .inside : .after)
    }

    /// Drag and drop: put a row (with its children) above, below or inside another row.
    /// Below goes after the target's own children; inside makes it the target's first child.
    func move(_ id: UUID, to target: UUID, place: DropPlace) {
        guard id != target, let i = index(id) else { return }
        let e = end(of: i)
        guard let t = index(target), !(i..<e).contains(t) else { return }
        snapshot()
        var block = Array(rows[i..<e])
        rows.removeSubrange(i..<e)
        guard let t2 = index(target) else { return }
        let at: Int
        let depth: Int
        switch place {
        case .before: at = t2; depth = rows[t2].depth
        case .after: at = end(of: t2); depth = rows[t2].depth
        case .inside:
            at = t2 + 1
            depth = rows[t2].depth + 1
            rows[t2].collapsed = false
        }
        let delta = depth - block[0].depth
        for k in block.indices { block[k].depth = max(0, block[k].depth + delta) }
        rows.insert(contentsOf: block, at: at)
        changed()
    }

    // MARK: images

    /// Where an image row's file is: a full URL, or a path relative to `baseDir`.
    func imageURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if let u = URL(string: path), u.scheme != nil { return u }
        return baseDir?.appending(path: path)
    }

    /// Puts an image in place of an empty text row, or below the row.
    func placeImage(_ path: String, at id: UUID?) {
        snapshot()
        let img = Row(kind: .image, url: path)
        var at = rows.count
        var depth = 0
        if let id, let i = index(id) {
            depth = rows[i].depth
            if rows[i].kind == .text && rows[i].text.isEmpty {
                rows[i] = Row(id: rows[i].id, kind: .image, depth: depth, url: path)
                at = i + 1
            } else {
                at = end(of: i)
                var r = img
                r.depth = depth
                rows.insert(r, at: at)
                at += 1
            }
        } else {
            rows.append(img)
        }
        let placed = id.flatMap { index($0) }.map { rows[$0].kind == .image ? rows[$0].id : rows[at - 1].id } ?? img.id
        // keep a line to write in under the image
        if at >= rows.count || rows[at].depth < depth || !rows[at].hasText {
            let next = Row(kind: .text, depth: depth)
            rows.insert(next, at: min(at, rows.count))
        }
        selectedImage = placed
        changed()
    }

    /// nil puts the image back to full width.
    func setWidth(_ id: UUID, _ w: Double?) {
        guard let i = index(id), rows[i].width != w else { return }
        snapshot()
        rows[i].width = w
        changed()
    }

    func delete(_ id: UUID) {
        guard let i = index(id) else { return }
        snapshot()
        let e = end(of: i)
        rows.removeSubrange(i..<e)
        if rows.isEmpty { rows = [Row(kind: .text)] }
        changed()
        if let p = (0..<min(i, rows.count)).last(where: { rows[$0].hasText }) { requestFocus(rows[p].id) }
    }

    func duplicate(_ id: UUID) {
        guard let i = index(id) else { return }
        snapshot()
        let e = end(of: i)
        let copy = rows[i..<e].map { r -> Row in var c = r; c.id = UUID(); return c }
        rows.insert(contentsOf: copy, at: e)
        changed()
    }

    func setColor(_ id: UUID, _ color: String?) {
        guard let i = index(id) else { return }
        snapshot()
        rows[i].color = color
        changed()
    }

    func setIcon(_ id: UUID, _ icon: String) {
        guard let i = index(id) else { return }
        rows[i].icon = icon
        changed()
    }

    func toggleChecked(_ id: UUID) {
        guard let i = index(id) else { return }
        rows[i].checked.toggle()
        changed()
    }

    func toggleCollapsed(_ id: UUID) {
        guard let i = index(id) else { return }
        rows[i].collapsed.toggle()
    }

    func setAllCollapsed(_ on: Bool) {
        for i in rows.indices where rows[i].foldable { rows[i].collapsed = on }
    }

    var anyOpen: Bool { rows.contains { $0.foldable && !$0.collapsed } }

    func setLanguage(_ id: UUID, _ lang: String) {
        guard let i = index(id) else { return }
        rows[i].language = lang.isEmpty ? nil : lang
        changed()
    }

    /// Markdown shortcuts typed at the start of a text row: "# ", "- ", "[] ", "> ", "1. " ...
    func shortcut(_ id: UUID, typed text: String) -> Bool {
        guard let i = index(id), rows[i].kind == .text else { return false }
        let table: [(String, Block.Kind, Bool)] = [
            ("# ", .h1, false), ("## ", .h2, false), ("### ", .h3, false), ("#### ", .h4, false),
            ("- ", .bullet, false), ("* ", .bullet, false), ("+ ", .bullet, false), ("1. ", .numbered, false),
            ("[] ", .todo, false), ("[ ] ", .todo, false), ("> ", .toggle, false), ("\" ", .quote, false),
            ("``` ", .code, false), ("--- ", .divider, false), ("---", .divider, false),
        ]
        for (p, k, t) in table where text == p {
            snapshot()
            rows[i].text = ""
            if k == .divider {
                rows[i].kind = .divider
                let next = Row(kind: .text, depth: rows[i].depth)
                rows.insert(next, at: i + 1)
                requestFocus(next.id, cursor: 0)
            } else {
                rows[i].kind = k
                rows[i].toggle = t
                if rows[i].foldable { rows[i].collapsed = false }
                requestFocus(rows[i].id, cursor: 0)
            }
            changed()
            return true
        }
        return false
    }
}

struct Flashcard: Hashable {
    var question: String
    var answer: String

    init?(line: String) {
        guard let r = line.range(of: "::") else { return nil }
        question = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        answer = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        if question.isEmpty || answer.isEmpty { return nil }
    }
    /// "question :: answer" as a pair, or nil.
    static func split(_ line: String) -> (String, String)? {
        Flashcard(line: line).map { ($0.question, $0.answer) }
    }
}
