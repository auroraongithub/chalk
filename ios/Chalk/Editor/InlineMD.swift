import UIKit

extension NSAttributedString.Key {
    static let mdBold = NSAttributedString.Key("chalk.bold")
    static let mdItalic = NSAttributedString.Key("chalk.italic")
    static let mdStrike = NSAttributedString.Key("chalk.strike")
    static let mdUnderline = NSAttributedString.Key("chalk.underline")
    static let mdCode = NSAttributedString.Key("chalk.code")
    static let mdEquation = NSAttributedString.Key("chalk.equation")
    static let mdLink = NSAttributedString.Key("chalk.link")
    static let mdColor = NSAttributedString.Key("chalk.color")
}

/// Inline Notion-flavored Markdown <-> attributed text with marker attributes.
/// Supports **bold**, *italic*, ~~strike~~, `code`, $equation$, [link](url),
/// <span underline="true">…</span> and <span color="red">…</span>.
enum InlineMD {
    static let order: [NSAttributedString.Key] = [.mdColor, .mdUnderline, .mdLink, .mdBold, .mdItalic, .mdStrike, .mdCode, .mdEquation]

    // MARK: parse

    static func parse(_ s: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var attrs: [NSAttributedString.Key: Any] = [:]
        var spans: [[NSAttributedString.Key: Any]] = []
        let c = Array(s)
        var i = 0
        var buf = ""

        func flush() {
            if !buf.isEmpty { out.append(NSAttributedString(string: buf, attributes: attrs)); buf = "" }
        }
        func toggle(_ k: NSAttributedString.Key) {
            flush()
            if attrs[k] != nil { attrs[k] = nil } else { attrs[k] = true }
        }
        func starts(_ p: String) -> Bool {
            let pc = Array(p)
            return i + pc.count <= c.count && Array(c[i..<i + pc.count]) == pc
        }
        func find(_ p: String, from: Int) -> Int? {
            let pc = Array(p)
            var j = from
            while j + pc.count <= c.count {
                if Array(c[j..<j + pc.count]) == pc { return j }
                j += 1
            }
            return nil
        }

        while i < c.count {
            let ch = c[i]
            if ch == "\\", i + 1 < c.count, "*_~`$[]\\<".contains(c[i + 1]) {
                buf.append(c[i + 1]); i += 2; continue
            }
            if ch == "`", let e = find("`", from: i + 1) {
                flush()
                var a = attrs; a[.mdCode] = true
                out.append(NSAttributedString(string: String(c[(i + 1)..<e]), attributes: a))
                i = e + 1; continue
            }
            if ch == "$", i + 1 < c.count, c[i + 1] != " ", c[i + 1] != "$", let e = find("$", from: i + 1), e > i + 1 {
                flush()
                var a = attrs; a[.mdEquation] = true
                out.append(NSAttributedString(string: String(c[(i + 1)..<e]), attributes: a))
                i = e + 1; continue
            }
            if starts("**") && (attrs[.mdBold] != nil || find("**", from: i + 2) != nil) { toggle(.mdBold); i += 2; continue }
            if starts("~~") && (attrs[.mdStrike] != nil || find("~~", from: i + 2) != nil) { toggle(.mdStrike); i += 2; continue }
            if ch == "*" && (attrs[.mdItalic] != nil || find("*", from: i + 1) != nil) { toggle(.mdItalic); i += 1; continue }
            if ch == "[", let mid = find("](", from: i + 1), let e = find(")", from: mid + 2) {
                flush()
                let url = String(c[(mid + 2)..<e])
                let inner = parse(String(c[(i + 1)..<mid])).mutableCopy() as! NSMutableAttributedString
                let full = NSRange(location: 0, length: inner.length)
                for (k, v) in attrs { inner.addAttribute(k, value: v, range: full) }
                inner.addAttribute(.mdLink, value: url, range: full)
                out.append(inner)
                i = e + 1; continue
            }
            if starts("<span"), let e = find(">", from: i) {
                flush()
                let tag = String(c[i...e])
                spans.append(attrs)
                if let m = tag.firstMatch(of: /color="([^"]*)"/) { attrs[.mdColor] = String(m.1) }
                if tag.contains("underline=\"true\"") { attrs[.mdUnderline] = true }
                i = e + 1; continue
            }
            if starts("</span>"), let prev = spans.popLast() {
                flush()
                // keep bold/italic/etc opened inside the span, restore span-level ones
                attrs[.mdColor] = prev[.mdColor]
                attrs[.mdUnderline] = prev[.mdUnderline]
                i += 7; continue
            }
            buf.append(ch)
            i += 1
        }
        flush()
        return out
    }

    // MARK: serialize

    static func serialize(_ a: NSAttributedString) -> String {
        var out = ""
        var open: [(NSAttributedString.Key, String)] = []  // key, value signature
        let full = NSRange(location: 0, length: a.length)

        func sig(_ k: NSAttributedString.Key, _ v: Any?) -> String? {
            guard let v else { return nil }
            if k == .mdColor || k == .mdLink { return "\(v)" }
            return "1"
        }
        func opener(_ k: NSAttributedString.Key, _ v: String) -> String {
            switch k {
            case .mdBold: return "**"
            case .mdItalic: return "*"
            case .mdStrike: return "~~"
            case .mdCode: return "`"
            case .mdEquation: return "$"
            case .mdLink: return "["
            case .mdColor: return "<span color=\"\(v)\">"
            case .mdUnderline: return "<span underline=\"true\">"
            default: return ""
            }
        }
        func closer(_ k: NSAttributedString.Key, _ v: String) -> String {
            switch k {
            case .mdBold: return "**"
            case .mdItalic: return "*"
            case .mdStrike: return "~~"
            case .mdCode: return "`"
            case .mdEquation: return "$"
            case .mdLink: return "](\(v))"
            case .mdColor, .mdUnderline: return "</span>"
            default: return ""
            }
        }
        func escape(_ s: String, code: Bool) -> String {
            if code { return s }
            var r = ""
            for ch in s {
                if "*~`$[]\\".contains(ch) { r.append("\\") }
                r.append(ch)
            }
            return r.replacingOccurrences(of: "\\<span", with: "<span")
        }

        a.enumerateAttributes(in: full) { attrs, range, _ in
            let want: [(NSAttributedString.Key, String)] = order.compactMap { k in sig(k, attrs[k]).map { (k, $0) } }
            // keep the longest common prefix open, close the rest, open what's new
            var keep = 0
            while keep < open.count, keep < want.count, open[keep] == want[keep] { keep += 1 }
            for (k, v) in open[keep...].reversed() { out += closer(k, v) }
            open = Array(open[..<keep])
            for (k, v) in want[keep...] { out += opener(k, v); open.append((k, v)) }
            let text = (a.string as NSString).substring(with: range)
            out += escape(text, code: attrs[.mdCode] != nil || attrs[.mdEquation] != nil)
        }
        for (k, v) in open.reversed() { out += closer(k, v) }
        return out
    }

    // MARK: display

    /// Applies fonts and colours for display, from the marker attributes.
    static func style(_ a: NSMutableAttributedString, font: UIFont, color: UIColor) {
        let full = NSRange(location: 0, length: a.length)
        a.addAttribute(.foregroundColor, value: color, range: full)
        a.enumerateAttributes(in: full) { attrs, range, _ in
            var traits: UIFontDescriptor.SymbolicTraits = []
            if attrs[.mdBold] != nil { traits.insert(.traitBold) }
            if attrs[.mdItalic] != nil { traits.insert(.traitItalic) }
            var f = font
            if attrs[.mdCode] != nil || attrs[.mdEquation] != nil {
                f = UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: traits.contains(.traitBold) ? .semibold : .regular)
            } else if !traits.isEmpty, let d = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)) {
                f = UIFont(descriptor: d, size: font.pointSize)
            }
            a.addAttribute(.font, value: f, range: range)
            a.removeAttribute(.underlineStyle, range: range)
            a.removeAttribute(.strikethroughStyle, range: range)
            a.removeAttribute(.backgroundColor, range: range)
            if attrs[.mdUnderline] != nil || attrs[.mdLink] != nil {
                a.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if attrs[.mdStrike] != nil {
                a.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if attrs[.mdCode] != nil {
                a.addAttribute(.backgroundColor, value: UIColor.tertiarySystemFill, range: range)
                a.addAttribute(.foregroundColor, value: UIColor.systemPink, range: range)
            }
            if attrs[.mdEquation] != nil {
                a.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: range)
            }
            if let c = attrs[.mdColor] as? String {
                let (fg, bg) = NotionColor.colors(c)
                if let fg { a.addAttribute(.foregroundColor, value: fg, range: range) }
                if let bg { a.addAttribute(.backgroundColor, value: bg, range: range) }
            }
            if attrs[.mdLink] != nil, attrs[.mdColor] == nil {
                a.addAttribute(.foregroundColor, value: UIColor.link, range: range)
            }
        }
    }
}

/// Notion's colour names.
enum NotionColor {
    static let names = ["gray", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red"]

    static func base(_ n: String) -> UIColor? {
        switch n {
        case "gray": return .systemGray
        case "brown": return .brown
        case "orange": return .systemOrange
        case "yellow": return UIColor { $0.userInterfaceStyle == .dark ? .systemYellow : UIColor(red: 0.75, green: 0.55, blue: 0, alpha: 1) }
        case "green": return .systemGreen
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "red": return .systemRed
        default: return nil
        }
    }

    /// "red" -> red text; "red_bg" -> red background.
    static func colors(_ name: String) -> (UIColor?, UIColor?) {
        if name.hasSuffix("_bg") {
            return (nil, base(String(name.dropLast(3)))?.withAlphaComponent(0.18))
        }
        return (base(name), nil)
    }

    static func title(_ n: String) -> String { n.prefix(1).uppercased() + n.dropFirst() }
}
