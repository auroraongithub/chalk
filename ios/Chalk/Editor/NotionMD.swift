import Foundation

/// A block of a notes document, Notion-style. `text` holds inline Markdown (see InlineMD).
struct Block: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case text, h1, h2, h3, h4, bullet, numbered, todo, toggle, quote, callout, code, equation, divider
        case columns, column, image, empty
    }

    var id = UUID()
    var kind: Kind
    var text: String = ""
    var checked = false
    /// Headings only: a toggle heading.
    var toggle = false
    var color: String?
    var icon: String?
    var language: String?
    var url: String?
    /// Images only: display width in points (nil = full width).
    var width: Double?
    var children: [Block] = []

    var isHeading: Bool { [.h1, .h2, .h3, .h4].contains(kind) }
    /// Blocks whose children can be folded away.
    var foldable: Bool { kind == .toggle || (isHeading && toggle) }
    /// Blocks that hold other blocks rather than text.
    var isContainer: Bool { [.callout, .columns, .column].contains(kind) }
}

/// Notion-flavored Markdown <-> blocks. Children are indented one tab per level.
/// Anything it doesn't recognise is kept as a text block, so nothing is lost.
enum NotionMD {
    // MARK: parse

    static func parse(_ md: String) -> [Block] {
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        return parseBlocks(lines, &i, level: 0)
    }

    private static func indent(_ line: String) -> Int {
        var n = 0
        var spaces = 0
        for c in line {
            if c == "\t" { n += 1; spaces = 0 } else if c == " " {
                spaces += 1
                if spaces == 4 { n += 1; spaces = 0 }
            } else { break }
        }
        return n
    }

    private static func strip(_ line: String, _ level: Int) -> String {
        var s = Substring(line)
        var left = level
        while left > 0, let c = s.first {
            if c == "\t" { s = s.dropFirst(); left -= 1 } else if s.hasPrefix("    ") { s = s.dropFirst(4); left -= 1 } else { break }
        }
        return String(s)
    }

    private static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }

    private static func parseBlocks(_ lines: [String], _ i: inout Int, level: Int) -> [Block] {
        var out: [Block] = []
        while i < lines.count {
            let raw = lines[i]
            if isBlank(raw) { i += 1; continue }
            let ind = indent(raw)
            if ind < level { break }
            if ind > level, !out.isEmpty {
                // deeper lines belong to the block before
                let before = i
                let kids = parseBlocks(lines, &i, level: level + 1)
                out[out.count - 1].children += kids
                // a stray closing tag stops the deeper parse without moving on: skip it, or this never ends
                if i == before { i += 1 }
                continue
            }
            let line = strip(raw, level).trimmingCharacters(in: .whitespaces)
            if isClosing(line) {
                // a closing tag with nothing open at the top level: skip it rather than drop the rest
                if level == 0 { i += 1; continue }
                break
            }
            i += 1
            out.append(parseOne(line, lines, &i, level: level))
        }
        return out
    }

    private static func isClosing(_ l: String) -> Bool {
        ["</details>", "</callout>", "</columns>", "</column>"].contains(l)
    }

    private static func closing(_ tag: String, _ lines: [String], _ i: inout Int, level: Int) {
        while i < lines.count, isBlank(lines[i]) { i += 1 }
        if i < lines.count, strip(lines[i], level).trimmingCharacters(in: .whitespaces) == "</\(tag)>" { i += 1 }
    }

    private static func parseOne(_ line0: String, _ lines: [String], _ i: inout Int, level: Int) -> Block {
        var (line, attrs) = splitAttrs(line0)
        func make(_ k: Block.Kind, _ t: String) -> Block {
            var b = Block(kind: k, text: t)
            b.color = attrs["color"]
            if attrs["toggle"] == "true" { b.toggle = true }
            return b
        }

        // containers
        if line.hasPrefix("<details") {
            var b = make(.toggle, "")
            let tagAttrs = tagAttributes(line)
            b.color = tagAttrs["color"] ?? b.color
            if let r = line.range(of: "<summary>"), let e = line.range(of: "</summary>") {
                b.text = String(line[r.upperBound..<e.lowerBound])
            } else if i < lines.count {
                let next = strip(lines[i], level).trimmingCharacters(in: .whitespaces)
                if next.hasPrefix("<summary>") {
                    b.text = next.replacingOccurrences(of: "<summary>", with: "").replacingOccurrences(of: "</summary>", with: "")
                    i += 1
                }
            }
            b.children = parseBlocks(lines, &i, level: level + 1)
            closing("details", lines, &i, level: level)
            return b
        }
        if line.hasPrefix("<callout") {
            let a = tagAttributes(line)
            var b = Block(kind: .callout)
            b.icon = a["icon"]
            b.color = a["color"]
            b.children = parseBlocks(lines, &i, level: level + 1)
            closing("callout", lines, &i, level: level)
            return b
        }
        if line.hasPrefix("<columns") {
            var b = Block(kind: .columns)
            b.children = parseBlocks(lines, &i, level: level + 1)
            closing("columns", lines, &i, level: level)
            return b
        }
        if line.hasPrefix("<column") {
            var b = Block(kind: .column)
            b.children = parseBlocks(lines, &i, level: level + 1)
            closing("column", lines, &i, level: level)
            return b
        }
        if line == "<empty-block/>" { return Block(kind: .empty) }

        // fenced code and equations
        if line.hasPrefix("```") {
            var b = Block(kind: .code)
            let lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            b.language = lang.isEmpty ? nil : lang
            var body: [String] = []
            while i < lines.count {
                let l = strip(lines[i], level)
                i += 1
                if l.trimmingCharacters(in: .whitespaces) == "```" { break }
                body.append(l)
            }
            b.text = body.joined(separator: "\n")
            return b
        }
        if line.hasPrefix("$$") {
            var b = Block(kind: .equation)
            let rest = String(line.dropFirst(2))
            if rest.hasSuffix("$$") && rest.count >= 2 {
                b.text = String(rest.dropLast(2)).trimmingCharacters(in: .whitespaces)
                return b
            }
            var body: [String] = rest.isEmpty ? [] : [rest]
            while i < lines.count {
                let l = strip(lines[i], level).trimmingCharacters(in: .whitespaces)
                i += 1
                if l == "$$" { break }
                if l.hasSuffix("$$") { body.append(String(l.dropLast(2))); break }
                body.append(l)
            }
            b.text = body.joined(separator: "\n")
            return b
        }

        if line == "---" || line == "***" { return Block(kind: .divider) }

        for (p, k) in [("#### ", Block.Kind.h4), ("### ", .h3), ("## ", .h2), ("# ", .h1)] where line.hasPrefix(p) {
            return make(k, String(line.dropFirst(p.count)))
        }
        if let m = line.firstMatch(of: /^[-*+] \[( |x|X)\] ?(.*)$/) {
            var b = make(.todo, String(m.2))
            b.checked = m.1 != " "
            return b
        }
        if let m = line.firstMatch(of: /^[-*+] (.*)$/) {
            // "- <details>": a toggle written inside a list item; read it as the toggle
            let rest = String(m.1)
            if rest.hasPrefix("<details") || rest.hasPrefix("<callout") { return parseOne(rest, lines, &i, level: level) }
            return make(.bullet, rest)
        }
        if line == "-" || line == "*" { return make(.bullet, "") }
        if let m = line.firstMatch(of: /^\d+[.)] (.*)$/) { return make(.numbered, String(m.1)) }
        if line.hasPrefix("> ") || line == ">" { return make(.quote, String(line.dropFirst(min(2, line.count)))) }
        if let m = line.firstMatch(of: /^!\[(.*)\]\((.*)\)$/) {
            // Obsidian-style width: ![caption|320](url)
            var alt = String(m.1)
            var w: Double?
            if let bar = alt.lastIndex(of: "|"), let n = Double(alt[alt.index(after: bar)...]), n > 0 {
                w = n
                alt = String(alt[..<bar])
            }
            var b = make(.image, alt)
            b.url = String(m.2)
            b.width = w
            return b
        }
        if line.hasPrefix("\\"), let next = line.dropFirst().first, "#->+0123456789".contains(next) {
            // an escaped block marker: plain text that only looks like a list, heading or tag
            return make(.text, String(line.dropFirst()))
        }
        return make(.text, line)
    }

    /// `text {color="red" toggle="true"}` -> ("text", [color: red, toggle: true])
    private static func splitAttrs(_ line: String) -> (String, [String: String]) {
        guard let m = line.firstMatch(of: /\s*\{((?:\s*[a-z_]+="[^"]*")+)\s*\}\s*$/) else { return (line, [:]) }
        var attrs: [String: String] = [:]
        for a in String(m.1).matches(of: /([a-z_]+)="([^"]*)"/) { attrs[String(a.1)] = String(a.2) }
        return (String(line[..<m.range.lowerBound]), attrs)
    }

    private static func tagAttributes(_ line: String) -> [String: String] {
        var attrs: [String: String] = [:]
        let head = line.split(separator: ">", maxSplits: 1).first.map(String.init) ?? line
        for a in head.matches(of: /([a-z_]+)="([^"]*)"/) { attrs[String(a.1)] = String(a.2) }
        return attrs
    }

    // MARK: serialize

    static func serialize(_ blocks: [Block]) -> String {
        var out: [String] = []
        write(blocks, level: 0, into: &out)
        return out.joined(separator: "\n") + "\n"
    }

    private static func attrs(_ b: Block, toggle: Bool = false) -> String {
        var parts: [String] = []
        if toggle { parts.append("toggle=\"true\"") }
        if let c = b.color, !c.isEmpty { parts.append("color=\"\(c)\"") }
        return parts.isEmpty ? "" : " {" + parts.joined(separator: " ") + "}"
    }

    private static func write(_ blocks: [Block], level: Int, into out: inout [String]) {
        let pad = String(repeating: "\t", count: level)
        var number = 0
        for (idx, b) in blocks.enumerated() {
            // a blank line between top-level blocks that aren't list items in a run
            if level == 0, idx > 0, !(isListy(b) && isListy(blocks[idx - 1]) && b.kind == blocks[idx - 1].kind) {
                out.append("")
            }
            number = b.kind == .numbered ? number + 1 : 0
            switch b.kind {
            case .text: out.append(pad + escapeText(oneLine(b.text)) + attrs(b))
            case .h1, .h2, .h3, .h4:
                let n = ["h1": 1, "h2": 2, "h3": 3, "h4": 4][b.kind.rawValue]!
                out.append(pad + String(repeating: "#", count: n) + " " + b.text + attrs(b, toggle: b.toggle))
            case .bullet: out.append(pad + "- " + oneLine(b.text) + attrs(b))
            case .numbered: out.append(pad + "\(number). " + oneLine(b.text) + attrs(b))
            case .todo: out.append(pad + "- [\(b.checked ? "x" : " ")] " + oneLine(b.text) + attrs(b))
            case .quote: out.append(pad + "> " + oneLine(b.text) + attrs(b))
            case .divider: out.append(pad + "---")
            case .empty: out.append(pad + "<empty-block/>")
            case .image:
                let w = b.width.map { "|\(Int($0.rounded()))" } ?? ""
                out.append(pad + "![\(b.text)\(w)](\(b.url ?? ""))")
            case .code:
                out.append(pad + "```" + (b.language ?? ""))
                for l in b.text.components(separatedBy: "\n") { out.append(pad + l) }
                out.append(pad + "```")
            case .equation:
                out.append(pad + "$$")
                for l in b.text.components(separatedBy: "\n") { out.append(pad + l) }
                out.append(pad + "$$")
            case .toggle:
                out.append(pad + (b.color.map { "<details color=\"\($0)\">" } ?? "<details>"))
                out.append(pad + "<summary>\(b.text)</summary>")
                write(b.children, level: level + 1, into: &out)
                out.append(pad + "</details>")
                continue
            case .callout:
                var tag = "<callout"
                if let i = b.icon { tag += " icon=\"\(i)\"" }
                if let c = b.color { tag += " color=\"\(c)\"" }
                out.append(pad + tag + ">")
                write(b.children, level: level + 1, into: &out)
                out.append(pad + "</callout>")
                continue
            case .columns:
                out.append(pad + "<columns>")
                write(b.children, level: level + 1, into: &out)
                out.append(pad + "</columns>")
                continue
            case .column:
                out.append(pad + "<column>")
                write(b.children, level: level + 1, into: &out)
                out.append(pad + "</column>")
                continue
            }
            write(b.children, level: level + 1, into: &out)
        }
    }

    /// Rows other than code and equations are one line in Markdown.
    private static func oneLine(_ s: String) -> String {
        s.contains("\n") ? s.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ") : s
    }

    /// Text that would read back as another block gets a leading backslash.
    private static func escapeText(_ s: String) -> String {
        // `, $, *, [ and < at the start are already escaped by the inline format
        let looksLikeBlock = s.firstMatch(of: /^(#{1,4} |[-+] |[-+]$|\d+[.)] |> |>$|---$)/) != nil
        return looksLikeBlock ? "\\" + s : s
    }

    private static func isListy(_ b: Block) -> Bool { [.bullet, .numbered, .todo].contains(b.kind) }
}
