import SwiftMath
import SwiftUI
import UIKit

/// A Notion-style block editor over Notion-flavored Markdown. Used for notes, transcripts and Study.
struct NotesEditor: View {
    @Bindable var doc: EditorDocument
    var readOnly = false
    @State private var focused: UUID?
    @State private var slash: (id: UUID, query: String)?
    @State private var menuFor: UUID?
    @State private var photoFor: UUID??
    @State private var drop: (id: UUID, place: EditorDocument.DropPlace)?
    @State private var heights: [UUID: CGFloat] = [:]

    var body: some View {
        ScrollView {
            // no gaps between rows: every point of the page is a drop target while dragging a block
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(doc.visible) { row in
                    BlockRow(row: row, doc: doc, readOnly: readOnly, focused: $focused, slash: $slash, menuFor: $menuFor)
                        // the margin belongs to the row, so its fold arrow there takes taps
                        .padding(.leading, 32)
                        .padding(.vertical, 1)
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[row.id] = $0 }
                        .overlay { if let d = drop, d.id == row.id { DropMark(place: d.place, depth: row.depth).padding(.leading, 32) } }
                        .onDrag {
                            doc.dragging = readOnly ? nil : row.id
                            return NSItemProvider(object: row.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: RowDrop(row: row, height: heights[row.id] ?? 30, doc: doc, drop: $drop))
                        .transition(.opacity)
                }
                // tap below the last block to keep writing
                Color.clear
                    .frame(height: 240)
                    .contentShape(Rectangle())
                    .onTapGesture { tapEnd() }
                    .onDrop(of: [.text], delegate: EndDrop(doc: doc, drop: $drop))
            }
            .padding(.trailing, 14)
            .padding(.top, 8)
            .animation(.smooth(duration: 0.25), value: doc.visible.map(\.id))
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if let s = slash {
                SlashMenu(query: s.query) { choice in
                    pick(choice, for: s.id)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if focused != nil && !readOnly {
                FormatBar(doc: doc, id: focused, slashTap: { if let f = focused { slash = (f, "") } })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.2), value: slash?.id)
        .animation(.smooth(duration: 0.2), value: focused)
        .onChange(of: focused) { _, f in if f != nil { doc.selectedImage = nil } }
        .modifier(ImagePicker(doc: doc, request: $photoFor))
        .sheet(item: Binding(get: { menuFor.map(SheetID.init) }, set: { menuFor = $0?.id })) { s in
            BlockMenu(doc: doc, id: s.id) { menuFor = nil }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: Binding(get: { doc.practicing != nil }, set: { if !$0 { doc.practicing = nil } })) {
            FlashcardsView(cards: doc.practicing ?? [], showAnswer: Demo.screen == "flashcards-answer")
        }
    }

    private func tapEnd() {
        guard !readOnly else { return }
        if doc.selectedImage != nil { withAnimation(.smooth(duration: 0.2)) { doc.selectedImage = nil } }
        if let last = doc.rows.last, last.kind == .text, last.text.isEmpty, last.depth == 0 {
            doc.requestFocus(last.id)
        } else {
            doc.insert(after: nil, Row(kind: .text))
        }
    }

    private func pick(_ c: SlashChoice, for id: UUID) {
        // remove the typed "/query" first
        FormatState.shared.coordinator?.consumeSlash()
        slash = nil
        if c.kind == .image {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            photoFor = .some(id)
            return
        }
        if c.keyPoints { doc.keyPoints(id) } else { doc.turn(id, into: c.kind, toggle: c.toggle, columns: c.columns) }
    }
}

private struct SheetID: Identifiable { let id: UUID }

/// Drop on the top half of a row to put a block above it, the bottom half to put it below.
/// On a toggle, anywhere below the top third puts it inside.
private struct RowDrop: DropDelegate {
    let row: Row
    let height: CGFloat
    let doc: EditorDocument
    @Binding var drop: (id: UUID, place: EditorDocument.DropPlace)?

    private func place(_ info: DropInfo) -> EditorDocument.DropPlace {
        let y = info.location.y / max(height, 1)
        if row.foldable {
            if y < 0.33 { return .before }
            return row.collapsed && y > 0.75 ? .after : .inside
        }
        return y < 0.5 ? .before : .after
    }

    func validateDrop(info: DropInfo) -> Bool { doc.dragging != nil && doc.dragging != row.id }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let p = place(info)
        if drop?.id != row.id || drop?.place != p { drop = (row.id, p) }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if drop?.id == row.id { drop = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { drop = nil; doc.dragging = nil }
        guard let d = doc.dragging else { return false }
        let p = place(info)
        withAnimation(.smooth) { doc.move(d, to: row.id, place: p) }
        return true
    }
}

/// Dropping below the last block moves the block to the end of the notes.
private struct EndDrop: DropDelegate {
    let doc: EditorDocument
    @Binding var drop: (id: UUID, place: EditorDocument.DropPlace)?

    private var last: Row? { doc.rows.last { $0.depth == 0 } }

    func validateDrop(info: DropInfo) -> Bool { doc.dragging != nil && last != nil && doc.dragging != last?.id }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if let l = last, drop?.id != l.id || drop?.place != .after { drop = (l.id, .after) }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { drop = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { drop = nil; doc.dragging = nil }
        guard let d = doc.dragging, let l = last else { return false }
        withAnimation(.smooth) { doc.move(d, to: l.id, place: .after) }
        return true
    }
}

/// Where a dragged block will land: a line above or below the row, indented one level for "inside".
private struct DropMark: View {
    let place: EditorDocument.DropPlace
    let depth: Int

    var body: some View {
        VStack(spacing: 0) {
            if place != .before { Spacer(minLength: 0) }
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 3)
                .padding(.leading, CGFloat(depth + (place == .inside ? 1 : 0)) * 22)
            if place == .before { Spacer(minLength: 0) }
        }
        .offset(y: place == .before ? -2 : 2)
        .background {
            if place == .inside {
                RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.1))
                    .padding(.leading, CGFloat(depth) * 22)
                    .padding(.horizontal, -6)
            }
        }
        .allowsHitTesting(false)
    }
}

/// One row: the handle (bullet, number, checkbox, toggle arrow) and the text.
struct BlockRow: View {
    let row: Row
    let doc: EditorDocument
    let readOnly: Bool
    @Binding var focused: UUID?
    @Binding var slash: (id: UUID, query: String)?
    @Binding var menuFor: UUID?

    var body: some View {
        // a fold arrow hangs in the margin, so headings line up with the text around them
        HStack(alignment: .firstTextBaseline, spacing: hangs ? 0 : 6) {
            leading
            content
            if !cards.isEmpty {
                Button { doc.practicing = cards } label: {
                    Label("Practice \(cards.count)", systemImage: "rectangle.on.rectangle.angled")
                }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .font(.subheadline.weight(.medium))
                    .frame(minWidth: 44, minHeight: 32)
                    .contentShape(Rectangle())
            }
        }
        // a highlighted line gets room around its text; the colour spills into the margin so the text stays aligned
        .padding(.vertical, highlighted ? 4 : 0)
        .padding(.leading, CGFloat(indent) * 22)
        .padding(.top, topPad)
        .padding(.vertical, row.kind == .callout ? 0 : 1)
        .background(background)
        // a callout's box reaches 8 pt below its last line; keep a clear gap past that
        .padding(.top, highlighted ? 14 : 0)
        // a gutter on the right that only the drag handle uses
        .padding(.trailing, 26)
        .overlay(alignment: .trailing) { if showsHandle { DragHandle(id: row.id, doc: doc) } }
        .contextMenu {
            if !readOnly {
                if row.kind == .image { ImageActions(doc: doc, row: row) }
                else { BlockActions(doc: doc, id: row.id, more: { menuFor = row.id }) }
            }
        }
    }

    private var cards: [Flashcard] { row.text.lowercased().contains("flashcard") ? doc.flashcards(under: row.id) : [] }

    /// Lines inside a callout sit level with the box's edge, not one step in.
    private var indent: Int { max(0, row.depth - (doc.calloutColor(row.id) != nil ? 1 : 0)) }

    private var highlighted: Bool {
        guard let c = row.color, c.hasSuffix("_bg") else { return false }
        return row.kind != .callout && doc.calloutColor(row.id) == nil
    }

    /// The row being edited (or the image being resized) shows a handle to drag it somewhere else.
    private var showsHandle: Bool {
        !readOnly && (focused == row.id || doc.selectedImage == row.id)
    }

    private var hangs: Bool {
        ![.bullet, .numbered, .todo, .quote].contains(row.kind) && row.foldable
    }

    private var topPad: CGFloat {
        switch row.kind {
        case .h1: 18
        case .h2: 14
        case .h3, .h4: 10
        default: 0
        }
    }

    private var font: UIFont {
        switch row.kind {
        case .h1, .h2, .h3, .h4: Look.serif(plainFont)
        default: plainFont
        }
    }

    private var plainFont: UIFont {
        switch row.kind {
        case .h1: .systemFont(ofSize: 28, weight: .bold)
        case .h2: .systemFont(ofSize: 22, weight: .bold)
        case .h3: .systemFont(ofSize: 19, weight: .semibold)
        case .h4: .systemFont(ofSize: 17, weight: .semibold)
        case .code: .monospacedSystemFont(ofSize: 14, weight: .regular)
        case .equation: .monospacedSystemFont(ofSize: 15, weight: .regular)
        case .quote: .preferredFont(forTextStyle: .body)
        default: .preferredFont(forTextStyle: .body)
        }
    }

    /// A callout with a text colour (not a background) is drawn as a rule down its side in that colour, with its
    /// short first line as a title in that colour: how "Key points" looks. A background colour gives a filled box.
    private static func ruled(_ color: String?) -> UIColor? {
        guard let c = color, !c.hasSuffix("_bg") else { return nil }
        return NotionColor.base(c)
    }

    private var isKeyTitle: Bool {
        guard Self.ruled(doc.calloutColor(row.id)) != nil, let i = doc.index(row.id), i > 0 else { return false }
        // only a short title line; a callout that starts straight with its points keeps them in the normal colour
        return doc.rows[i - 1].kind == .callout && row.text.count <= 40
    }

    private var textColor: UIColor {
        if row.kind == .todo && row.checked { return .secondaryLabel }
        if isKeyTitle, let c = Self.ruled(doc.calloutColor(row.id)) { return c }
        if let c = row.color, !c.hasSuffix("_bg"), let base = NotionColor.base(c) { return base }
        return .label
    }

    private var placeholder: String {
        switch row.kind {
        case .h1: "Heading 1"
        case .h2: "Heading 2"
        case .h3: "Heading 3"
        case .h4: "Heading 4"
        case .bullet, .numbered: "List"
        case .todo: "To-do"
        case .toggle: "Toggle"
        case .quote: "Quote"
        case .code: "Code"
        case .equation: "Equation"
        default: focused == row.id ? "Type / for blocks" : ""
        }
    }

    @ViewBuilder private var leading: some View {
        switch row.kind {
        case .bullet:
            Text(["•", "◦", "▪︎"][row.depth % 3]).font(.body).frame(width: 16)
        case .numbered:
            Text("\(doc.number(row.id)).").font(.body.monospacedDigit()).frame(minWidth: 16, alignment: .trailing)
        case .todo:
            Button { doc.toggleChecked(row.id) } label: {
                Image(systemName: row.checked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(row.checked ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(readOnly)
        case .quote:
            Rectangle().fill(.primary).frame(width: 3).frame(maxHeight: .infinity)
        default:
            if row.foldable {
                Button { withAnimation(.smooth) { doc.toggleCollapsed(row.id) } } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(row.collapsed ? 0 : 90))
                        .frame(width: 16)
                        .padding(.trailing, 4)
                        .contentShape(Rectangle())
                }
                .frame(width: 0, alignment: .trailing)
                .buttonStyle(.plain)
                .accessibilityLabel(row.collapsed ? "Show" : "Hide")
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch row.kind {
        case .divider:
            Divider().padding(.vertical, 8)
        case .empty:
            Color.clear.frame(height: 12)
        case .callout:
            // the box's top edge; the icon stays in the Markdown for Notion but isn't shown here
            Color.clear.frame(height: 4).padding(.top, 4)
        case .columns:
            Label("Columns", systemImage: "rectangle.split.3x1").font(.caption).foregroundStyle(.tertiary)
        case .column:
            Text("Column").font(.caption2).foregroundStyle(.tertiary)
        case .image:
            ImageBlock(row: row, doc: doc, readOnly: readOnly)
        case .code:
            VStack(alignment: .leading, spacing: 4) {
                if let l = row.language { Text(l).font(.caption2).foregroundStyle(.secondary) }
                text
            }
            .padding(10)
            .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 8))
        case .equation:
            // drawn as math; tap it to edit the LaTeX
            let showMath = (readOnly || focused != row.id) && !row.text.trimmingCharacters(in: .whitespaces).isEmpty
                && MathView.renders(row.text)
            ZStack {
                text.opacity(showMath ? 0 : 1)
                if showMath {
                    MathView(latex: row.text)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { if !readOnly { doc.requestFocus(row.id) } }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color(.tertiarySystemFill).opacity(showMath ? 0 : 1), in: .rect(cornerRadius: 8))
        case .toggle where row.collapsed && doc.hasChildren(row.id) == false && !readOnly:
            text
        default:
            text
        }
    }

    private var text: some View {
        BlockTextView(row: row, doc: doc, font: font, color: textColor, placeholder: placeholder,
                      onSlash: { id, q in
                          if let q { slash = (id, q) } else if slash?.id == id { slash = nil }
                      },
                      onFocus: { focused = $0 }, readOnly: readOnly)
            .strikethrough(row.kind == .todo && row.checked)
    }

    @ViewBuilder private var background: some View {
        if row.kind == .callout, let c = Self.ruled(row.color) {
            rule(c).padding(.leading, CGFloat(row.depth) * 22).padding(.top, 4).padding(.bottom, -2)
        } else if let c = Self.ruled(doc.calloutColor(row.id)) {
            rule(c).padding(.leading, CGFloat(doc.calloutDepth(row.id)) * 22)
                .padding(.bottom, doc.endsCallout(row.id) ? 0 : -2)
        } else if row.kind == .callout {
            let r: CGFloat = doc.endsCallout(row.id) ? 8 : 0
            UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: r, bottomTrailingRadius: r, topTrailingRadius: 8)
                .fill(bgColor(row.color ?? "gray_bg"))
                .padding(.leading, CGFloat(row.depth) * 22)
                .padding(.horizontal, -10)
                .padding(.bottom, r > 0 ? 0 : -2)
        } else if let c = doc.calloutColor(row.id) {
            let r: CGFloat = doc.endsCallout(row.id) ? 8 : 0
            UnevenRoundedRectangle(bottomLeadingRadius: r, bottomTrailingRadius: r)
                .fill(bgColor(c))
                .padding(.leading, CGFloat(doc.calloutDepth(row.id)) * 22)
                .padding(.horizontal, -10)
                // close the 2 pt gap between rows, so the box reads as one piece
                .padding(.bottom, r > 0 ? -8 : -2)
        } else if highlighted, let c = row.color {
            // same edges and corners as a callout, so the two line up
            RoundedRectangle(cornerRadius: 8).fill(bgColor(c))
                .padding(.leading, CGFloat(indent) * 22)
                .padding(.top, topPad)
                .padding(.horizontal, -10)
        }
    }

    private func rule(_ c: UIColor) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color(c)).frame(width: 2.5)
            Spacer(minLength: 0)
        }
        .padding(.leading, -10)
    }

    private func bgColor(_ name: String) -> Color {
        Color(NotionColor.colors(name).1 ?? UIColor.secondarySystemFill)
    }
}

/// Hold and drag to move a block (with what's inside it) above, below or into a toggle. Sits in the right margin.
private struct DragHandle: View {
    let id: UUID
    let doc: EditorDocument

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .frame(width: 26, height: 36)
            .contentShape(Rectangle())
            .onDrag {
                doc.dragging = id
                return NSItemProvider(object: id.uuidString as NSString)
            }
            .accessibilityLabel("Move block")
    }
}

/// The long-press menu of an image.
private struct ImageActions: View {
    let doc: EditorDocument
    let row: Row

    var body: some View {
        if row.width != nil {
            Button("Full Width", systemImage: "arrow.left.and.right") { doc.setWidth(row.id, nil) }
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { doc.duplicate(row.id) }
        Button("Move Up", systemImage: "arrow.up") { withAnimation(.smooth) { doc.move(row.id, up: true) } }
        Button("Move Down", systemImage: "arrow.down") { withAnimation(.smooth) { doc.move(row.id, up: false) } }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            if doc.selectedImage == row.id { doc.selectedImage = nil }
            withAnimation(.smooth) { doc.delete(row.id) }
        }
    }
}

/// The long-press menu of a block.
struct BlockActions: View {
    let doc: EditorDocument
    let id: UUID
    var more: () -> Void

    var body: some View {
        Button("Turn Into…", systemImage: "arrow.triangle.2.circlepath") { more() }
        Button("Duplicate", systemImage: "plus.square.on.square") { doc.duplicate(id) }
        Button("Move Up", systemImage: "arrow.up") { withAnimation(.smooth) { doc.move(id, up: true) } }
        Button("Move Down", systemImage: "arrow.down") { withAnimation(.smooth) { doc.move(id, up: false) } }
        Button("Indent", systemImage: "increase.indent") { doc.indent(id) }
        Button("Outdent", systemImage: "decrease.indent") { doc.outdent(id) }
        Menu("Color", systemImage: "paintpalette") {
            Button("Default") { doc.setColor(id, nil) }
            ForEach(NotionColor.names, id: \.self) { c in
                Button(NotionColor.title(c)) { doc.setColor(id, c) }
            }
            Divider()
            ForEach(NotionColor.names, id: \.self) { c in
                Button("\(NotionColor.title(c)) Background") { doc.setColor(id, c + "_bg") }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(.smooth) { doc.delete(id) } }
    }
}

/// The sheet with every block type and colour, for "Turn into".
struct BlockMenu: View {
    let doc: EditorDocument
    let id: UUID
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Turn Into") {
                    ForEach(SlashChoice.all.filter { $0.kind != .divider && $0.kind != .image }) { c in
                        Button {
                            if c.keyPoints { doc.keyPoints(id) } else { doc.turn(id, into: c.kind, toggle: c.toggle, columns: c.columns) }
                            done()
                        } label: {
                            Label(c.title, systemImage: c.symbol)
                        }
                        .tint(.primary)
                    }
                }
                Section("Color") {
                    Button("Default") { doc.setColor(id, nil); done() }.tint(.primary)
                    ForEach(NotionColor.names, id: \.self) { c in
                        Button { doc.setColor(id, c); done() } label: {
                            Label { Text(NotionColor.title(c)) } icon: { Text("A").foregroundStyle(Color(NotionColor.base(c)!)) }
                        }
                        .tint(.primary)
                    }
                }
                Section("Background") {
                    ForEach(NotionColor.names, id: \.self) { c in
                        Button { doc.setColor(id, c + "_bg"); done() } label: {
                            Label {
                                Text(NotionColor.title(c))
                            } icon: {
                                RoundedRectangle(cornerRadius: 4).fill(Color(NotionColor.colors(c + "_bg").1!)).frame(width: 22, height: 22)
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            .navigationTitle("Block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark", action: done) }
            }
        }
    }
}

/// An entry of the / menu.
struct SlashChoice: Identifiable, Hashable {
    var id: String { title }
    let title: String
    let symbol: String
    let kind: Block.Kind
    var toggle = false
    var columns = 0
    var keyPoints = false
    var keywords = ""

    static let all: [SlashChoice] = [
        .init(title: "Text", symbol: "textformat", kind: .text, keywords: "plain paragraph"),
        .init(title: "Heading 1", symbol: "textformat.size.larger", kind: .h1, keywords: "h1 title"),
        .init(title: "Heading 2", symbol: "textformat.size", kind: .h2, keywords: "h2"),
        .init(title: "Heading 3", symbol: "textformat.size.smaller", kind: .h3, keywords: "h3"),
        .init(title: "Heading 4", symbol: "textformat.size.smaller", kind: .h4, keywords: "h4"),
        .init(title: "Bulleted List", symbol: "list.bullet", kind: .bullet, keywords: "bullet ul"),
        .init(title: "Numbered List", symbol: "list.number", kind: .numbered, keywords: "ol number"),
        .init(title: "To-do List", symbol: "checklist", kind: .todo, keywords: "todo check task"),
        .init(title: "Toggle List", symbol: "chevron.right.circle", kind: .toggle, keywords: "toggle fold collapse"),
        .init(title: "Toggle Heading 1", symbol: "chevron.right.2", kind: .h1, toggle: true, keywords: "toggle h1"),
        .init(title: "Toggle Heading 2", symbol: "chevron.right.2", kind: .h2, toggle: true, keywords: "toggle h2"),
        .init(title: "Toggle Heading 3", symbol: "chevron.right.2", kind: .h3, toggle: true, keywords: "toggle h3"),
        .init(title: "Toggle Heading 4", symbol: "chevron.right.2", kind: .h4, toggle: true, keywords: "toggle h4"),
        .init(title: "Quote", symbol: "text.quote", kind: .quote, keywords: "quote blockquote"),
        .init(title: "Callout", symbol: "exclamationmark.bubble", kind: .callout, keywords: "callout note warning"),
        .init(title: "Key Points", symbol: "pin", kind: .callout, keyPoints: true, keywords: "key points important exam review"),
        .init(title: "Code", symbol: "chevron.left.forwardslash.chevron.right", kind: .code, keywords: "code snippet"),
        .init(title: "Block Equation", symbol: "function", kind: .equation, keywords: "math equation tex latex"),
        .init(title: "Divider", symbol: "minus", kind: .divider, keywords: "divider line hr"),
        .init(title: "Image", symbol: "photo", kind: .image, keywords: "image photo picture"),
        .init(title: "2 Columns", symbol: "rectangle.split.2x1", kind: .columns, columns: 2, keywords: "columns"),
        .init(title: "3 Columns", symbol: "rectangle.split.3x1", kind: .columns, columns: 3, keywords: "columns"),
        .init(title: "4 Columns", symbol: "rectangle.split.3x1", kind: .columns, columns: 4, keywords: "columns"),
        .init(title: "5 Columns", symbol: "rectangle.split.3x1", kind: .columns, columns: 5, keywords: "columns"),
    ]

    static func matching(_ q: String) -> [SlashChoice] {
        let q = q.lowercased().trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return all }
        return all.filter { $0.title.lowercased().contains(q) || $0.keywords.contains(q) }
    }
}

struct SlashMenu: View {
    let query: String
    let pick: (SlashChoice) -> Void

    var body: some View {
        let items = SlashChoice.matching(query)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("No results").foregroundStyle(.secondary).padding()
                }
                ForEach(items) { c in
                    Button { pick(c) } label: {
                        Label(c.title, systemImage: c.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 260)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

/// The bar above the keyboard: block menu, inline formats, indent, undo.
struct FormatBar: View {
    let doc: EditorDocument
    let id: UUID?
    let slashTap: () -> Void
    @State private var fmt = FormatState.shared
    @State private var linkPrompt = false
    @State private var link = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                bar("plus", "Add block") { slashTap() }
                Divider().frame(height: 20)
                bar("bold", "Bold", on: fmt.bold) { fmt.toggle(.mdBold) }
                bar("italic", "Italic", on: fmt.italic) { fmt.toggle(.mdItalic) }
                bar("underline", "Underline", on: fmt.underline) { fmt.toggle(.mdUnderline) }
                bar("strikethrough", "Strikethrough", on: fmt.strike) { fmt.toggle(.mdStrike) }
                bar("chevron.left.forwardslash.chevron.right", "Code", on: fmt.code) { fmt.toggle(.mdCode) }
                bar("function", "Equation") { fmt.toggle(.mdEquation) }
                bar("link", "Link") { linkPrompt = true }
                Menu {
                    Button("Default") { fmt.coordinator?.setColor(nil) }
                    ForEach(NotionColor.names, id: \.self) { c in
                        Button(NotionColor.title(c)) { fmt.coordinator?.setColor(c) }
                    }
                    Divider()
                    ForEach(NotionColor.names, id: \.self) { c in
                        Button("\(NotionColor.title(c)) Background") { fmt.coordinator?.setColor(c + "_bg") }
                    }
                } label: {
                    Image(systemName: "paintpalette").frame(width: 40, height: 40)
                }
                .accessibilityLabel("Color")
                Divider().frame(height: 20)
                bar("decrease.indent", "Outdent") { if let id { doc.outdent(id) } }
                bar("increase.indent", "Indent") { if let id { doc.indent(id) } }
                bar("arrow.uturn.backward", "Undo") { doc.undo() }
                    .disabled(!doc.canUndo)
                bar("keyboard.chevron.compact.down", "Hide keyboard") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 48)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .alert("Link", isPresented: $linkPrompt) {
            TextField("https://", text: $link).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { fmt.coordinator?.setLink(nil) }
            Button("Add") { fmt.coordinator?.setLink(link); link = "" }
        }
    }

    private func bar(_ symbol: String, _ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 40, height: 40)
                .foregroundStyle(on ? Color.accentColor : .primary)
                .background(on ? Color.accentColor.opacity(0.15) : .clear, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}


/// LaTeX drawn as math (block equations).
struct MathView: UIViewRepresentable {
    let latex: String
    var fontSize: CGFloat = 19

    /// Whether the LaTeX parses; if not, the source is shown as typed.
    static func renders(_ latex: String) -> Bool {
        var error: NSError?
        _ = MTMathListBuilder.build(fromString: latex, error: &error)
        return error == nil
    }

    func makeUIView(context: Context) -> MTMathUILabel {
        let l = MTMathUILabel()
        l.labelMode = .display
        l.textAlignment = .center
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    func updateUIView(_ l: MTMathUILabel, context: Context) {
        l.latex = latex
        l.fontSize = fontSize
        l.textColor = .label
        l.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MTMathUILabel, context: Context) -> CGSize? {
        let s = uiView.intrinsicContentSize
        return CGSize(width: proposal.width ?? s.width, height: max(s.height, 24))
    }
}
