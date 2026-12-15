import SwiftUI
import UIKit

/// A Notion-style block editor over Notion-flavored Markdown. Used for notes, transcripts and Study.
struct NotesEditor: View {
    @Bindable var doc: EditorDocument
    var readOnly = false
    @State private var focused: UUID?
    @State private var slash: (id: UUID, query: String)?
    @State private var menuFor: UUID?
    @State private var dragging: UUID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(doc.visible) { row in
                    BlockRow(row: row, doc: doc, readOnly: readOnly, focused: $focused, slash: $slash, menuFor: $menuFor)
                        .onDrag {
                            dragging = row.id
                            return NSItemProvider(object: row.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: RowDrop(target: row.id, doc: doc, dragging: $dragging))
                        .transition(.opacity)
                }
                // tap below the last block to keep writing
                Color.clear
                    .frame(height: 240)
                    .contentShape(Rectangle())
                    .onTapGesture { tapEnd() }
            }
            .padding(.horizontal, 20)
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
        .sheet(item: Binding(get: { menuFor.map(SheetID.init) }, set: { menuFor = $0?.id })) { s in
            BlockMenu(doc: doc, id: s.id) { menuFor = nil }
                .presentationDetents([.medium, .large])
        }
    }

    private func tapEnd() {
        guard !readOnly else { return }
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
        doc.turn(id, into: c.kind, toggle: c.toggle, columns: c.columns)
    }
}

private struct SheetID: Identifiable { let id: UUID }

private struct RowDrop: DropDelegate {
    let target: UUID
    let doc: EditorDocument
    @Binding var dragging: UUID?

    func performDrop(info: DropInfo) -> Bool {
        guard let d = dragging else { return false }
        withAnimation(.smooth) { doc.move(d, after: target) }
        dragging = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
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
        }
        .padding(.leading, CGFloat(row.depth) * 22)
        .padding(.top, topPad)
        .padding(.vertical, row.kind == .callout ? 0 : 1)
        .background(background)
        .contextMenu { if !readOnly { BlockActions(doc: doc, id: row.id, more: { menuFor = row.id }) } }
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

    private var textColor: UIColor {
        if row.kind == .todo && row.checked { return .secondaryLabel }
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
            HStack(spacing: 6) {
                Text(row.icon ?? "💡")
                Spacer(minLength: 0)
            }
            .padding(.top, 8)
        case .columns:
            Label("Columns", systemImage: "rectangle.split.3x1").font(.caption).foregroundStyle(.tertiary)
        case .column:
            Text("Column").font(.caption2).foregroundStyle(.tertiary)
        case .image:
            Label(row.text.isEmpty ? "Image" : row.text, systemImage: "photo").foregroundStyle(.secondary)
        case .code:
            VStack(alignment: .leading, spacing: 4) {
                if let l = row.language { Text(l).font(.caption2).foregroundStyle(.secondary) }
                text
            }
            .padding(10)
            .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 8))
        case .equation:
            text
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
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
        if row.kind == .callout {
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
        } else if let c = row.color, c.hasSuffix("_bg") {
            RoundedRectangle(cornerRadius: 4).fill(bgColor(c))
        }
    }

    private func bgColor(_ name: String) -> Color {
        Color(NotionColor.colors(name).1 ?? UIColor.secondarySystemFill)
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
                    ForEach(SlashChoice.all.filter { $0.kind != .divider }) { c in
                        Button { doc.turn(id, into: c.kind, toggle: c.toggle, columns: c.columns); done() } label: {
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
        .init(title: "Code", symbol: "chevron.left.forwardslash.chevron.right", kind: .code, keywords: "code snippet"),
        .init(title: "Block Equation", symbol: "function", kind: .equation, keywords: "math equation tex latex"),
        .init(title: "Divider", symbol: "minus", kind: .divider, keywords: "divider line hr"),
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
