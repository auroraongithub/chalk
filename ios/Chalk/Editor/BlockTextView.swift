import SwiftUI
import UIKit

/// The text of one row: a UITextView that grows with its content and speaks to the document.
struct BlockTextView: UIViewRepresentable {
    let row: Row
    let doc: EditorDocument
    let font: UIFont
    let color: UIColor
    var placeholder: String = ""
    var onSlash: (UUID, String?) -> Void
    var onFocus: (UUID?) -> Void
    var readOnly = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> RowTextView {
        let v = RowTextView()
        v.isScrollEnabled = false
        v.backgroundColor = .clear
        v.textContainerInset = UIEdgeInsets(top: 3, left: 0, bottom: 3, right: 0)
        v.textContainer.lineFragmentPadding = 0
        v.delegate = context.coordinator
        v.coordinator = context.coordinator
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.autocorrectionType = row.kind == .code || row.kind == .equation ? .no : .default
        v.smartQuotesType = row.kind == .code ? .no : .default
        context.coordinator.view = v
        // a tap on a time like [12:34] plays the recording from there instead of placing the cursor
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tappedTime(_:)))
        tap.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        context.coordinator.apply(row.text, to: v, force: true)
        return v
    }

    func updateUIView(_ v: RowTextView, context: Context) {
        let c = context.coordinator
        c.parent = self
        v.isEditable = !readOnly
        v.placeholder = placeholder
        c.apply(row.text, to: v, force: c.lastFont != font || c.lastColor != color)
        if let f = doc.focus, f.id == row.id, f.token != c.focusToken {
            c.focusToken = f.token
            DispatchQueue.main.async {
                if !v.isFirstResponder { v.becomeFirstResponder() }
                let len = (v.text as NSString).length
                v.selectedRange = NSRange(location: min(f.cursor, len), length: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RowTextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 300
        let s = uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude))
        return CGSize(width: w, height: max(s.height, font.lineHeight + 6))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: BlockTextView
        weak var view: RowTextView?
        var source = ""
        var focusToken = -1
        var lastFont: UIFont?
        var lastColor: UIColor?
        var slashAt: Int?

        init(_ p: BlockTextView) { parent = p }

        func apply(_ md: String, to v: UITextView, force: Bool) {
            guard force || md != source else { return }
            source = md
            lastFont = parent.font
            lastColor = parent.color
            let sel = v.selectedRange
            let a = NSMutableAttributedString(attributedString: parent.row.kind == .code || parent.row.kind == .equation
                ? NSAttributedString(string: md) : InlineMD.parse(md))
            InlineMD.style(a, font: parent.font, color: parent.color)
            if parent.row.kind != .code && parent.row.kind != .equation { NoteTimes.mark(a) }
            v.attributedText = a
            v.typingAttributes = [.font: parent.font, .foregroundColor: parent.color]
            if v.isFirstResponder { v.selectedRange = NSRange(location: min(sel.location, a.length), length: 0) }
            (v as? RowTextView)?.updatePlaceholder()
        }

        private func time(at g: UIGestureRecognizer) -> Double? {
            guard NoteTimes.shared.seek != nil, let v = view, let a = v.attributedText, a.length > 0 else { return nil }
            let p = g.location(in: v)
            guard let pos = v.closestPosition(to: p) else { return nil }
            let i = v.offset(from: v.beginningOfDocument, to: pos)
            for j in [i, i - 1] where j >= 0 && j < a.length {
                if let t = a.attribute(.chalkTime, at: j, effectiveRange: nil) as? Double {
                    // closestPosition snaps to the nearest gap: make sure the finger is really on the time
                    if let r = v.position(from: v.beginningOfDocument, offset: j),
                       let e = v.position(from: r, offset: 1), let range = v.textRange(from: r, to: e),
                       v.firstRect(for: range).insetBy(dx: -12, dy: -8).contains(p) {
                        return t
                    }
                }
            }
            return nil
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { time(at: g) != nil }

        @objc func tappedTime(_ g: UITapGestureRecognizer) {
            if let t = time(at: g) { NoteTimes.shared.seek?(t) }
        }

        private func current(_ v: UITextView) -> String {
            parent.row.kind == .code || parent.row.kind == .equation ? v.text : InlineMD.serialize(v.attributedText)
        }

        func textViewDidChange(_ v: UITextView) {
            let md = current(v)
            source = md
            (v as? RowTextView)?.updatePlaceholder()
            if parent.doc.shortcut(parent.row.id, typed: md) { return }
            parent.doc.setText(parent.row.id, md)
            // keep the / menu's query in step
            if let s = slashAt {
                let t = v.text as NSString
                if s >= t.length || t.substring(with: NSRange(location: s, length: 1)) != "/" || v.selectedRange.location <= s {
                    slashAt = nil
                    parent.onSlash(parent.row.id, nil)
                } else {
                    let q = t.substring(with: NSRange(location: s + 1, length: v.selectedRange.location - s - 1))
                    if q.contains(" ") && q.count > 12 { slashAt = nil; parent.onSlash(parent.row.id, nil) } else { parent.onSlash(parent.row.id, q) }
                }
            }
            v.invalidateIntrinsicContentSize()
        }

        func textView(_ v: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            let kind = parent.row.kind
            if text.count > 1 && text.contains("\n") && kind != .code && kind != .equation {
                let a = v.attributedText ?? NSAttributedString()
                let before = InlineMD.serialize(a.attributedSubstring(from: NSRange(location: 0, length: range.location)))
                let afterStart = range.location + range.length
                let after = InlineMD.serialize(a.attributedSubstring(from: NSRange(location: afterStart, length: a.length - afterStart)))
                let lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
                    .map { InlineMD.serialize(NSAttributedString(string: $0)) }
                parent.doc.paste(parent.row.id, before: before, lines: lines, after: after)
                return false
            }
            if text == "\n" && kind != .code && kind != .equation {
                if slashAt != nil {
                    // Return closes the block menu
                    slashAt = nil
                    parent.onSlash(parent.row.id, nil)
                    return false
                }
                let a = v.attributedText ?? NSAttributedString()
                let before = a.attributedSubstring(from: NSRange(location: 0, length: range.location))
                let afterStart = range.location + range.length
                let after = a.attributedSubstring(from: NSRange(location: afterStart, length: a.length - afterStart))
                parent.doc.split(parent.row.id, before: InlineMD.serialize(before), after: InlineMD.serialize(after))
                return false
            }
            if text.isEmpty && range.location == 0 && range.length == 0 {
                parent.doc.backspaceAtStart(parent.row.id)
                return false
            }
            let prev = range.location == 0 ? " " : (v.text as NSString).substring(with: NSRange(location: range.location - 1, length: 1))
            if text == "/" && prev.trimmingCharacters(in: .whitespaces).isEmpty && kind != .code && kind != .equation {
                // only at the start of a row or after a space, so "input/output" stays plain typing
                slashAt = range.location
                parent.onSlash(parent.row.id, "")
            }
            return true
        }

        func textViewDidBeginEditing(_ v: UITextView) {
            parent.onFocus(parent.row.id)
            FormatState.shared.view = view
        }

        func textViewDidEndEditing(_ v: UITextView) {
            if slashAt != nil { slashAt = nil; parent.onSlash(parent.row.id, nil) }
            if FormatState.shared.view === view { FormatState.shared.view = nil }
        }

        func textViewDidChangeSelection(_ v: UITextView) {
            FormatState.shared.refresh()
        }

        /// Removes the "/query" text after a / menu choice.
        func consumeSlash() {
            guard let v = view, let s = slashAt else { return }
            let t = v.text as NSString
            let endLoc = max(s + 1, v.selectedRange.location)
            if endLoc <= t.length {
                let m = NSMutableAttributedString(attributedString: v.attributedText)
                m.deleteCharacters(in: NSRange(location: s, length: endLoc - s))
                v.attributedText = m
                v.selectedRange = NSRange(location: s, length: 0)
            }
            slashAt = nil
            let md = current(v)
            source = md
            parent.doc.setText(parent.row.id, md)
        }

        // MARK: formatting

        func toggle(_ key: NSAttributedString.Key, value: Any = true) {
            guard let v = view else { return }
            let r = v.selectedRange
            if r.length == 0 {
                var t = v.typingAttributes
                if t[key] != nil { t[key] = nil } else { t[key] = value }
                // show the format right away: style a sample character with the new marks
                let sample = NSMutableAttributedString(string: " ", attributes: t)
                InlineMD.style(sample, font: parent.font, color: parent.color)
                v.typingAttributes = sample.attributes(at: 0, effectiveRange: nil)
                return
            }
            let m = NSMutableAttributedString(attributedString: v.attributedText)
            var all = true
            m.enumerateAttribute(key, in: r) { val, _, _ in if val == nil { all = false } }
            if all { m.removeAttribute(key, range: r) } else { m.addAttribute(key, value: value, range: r) }
            InlineMD.style(m, font: parent.font, color: parent.color)
            v.attributedText = m
            v.selectedRange = r
            textViewDidChange(v)
        }

        func setColor(_ name: String?) {
            guard let v = view else { return }
            let r = v.selectedRange
            guard r.length > 0 else { return }
            let m = NSMutableAttributedString(attributedString: v.attributedText)
            if let name { m.addAttribute(.mdColor, value: name, range: r) } else { m.removeAttribute(.mdColor, range: r) }
            InlineMD.style(m, font: parent.font, color: parent.color)
            v.attributedText = m
            v.selectedRange = r
            textViewDidChange(v)
        }

        func setLink(_ url: String?) {
            guard let v = view else { return }
            let r = v.selectedRange
            guard r.length > 0 else { return }
            let m = NSMutableAttributedString(attributedString: v.attributedText)
            if let url, !url.isEmpty { m.addAttribute(.mdLink, value: url, range: r) } else { m.removeAttribute(.mdLink, range: r) }
            InlineMD.style(m, font: parent.font, color: parent.color)
            v.attributedText = m
            v.selectedRange = r
            textViewDidChange(v)
        }

        func has(_ key: NSAttributedString.Key) -> Bool {
            guard let v = view else { return false }
            let r = v.selectedRange
            if r.length == 0 { return v.typingAttributes[key] != nil }
            var all = true
            v.attributedText.enumerateAttribute(key, in: r) { val, _, _ in if val == nil { all = false } }
            return all
        }
    }
}

final class RowTextView: UITextView {
    weak var coordinator: BlockTextView.Coordinator?
    var placeholder = "" { didSet { updatePlaceholder() } }
    private let ph = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        ph.textColor = .tertiaryLabel
        ph.isUserInteractionEnabled = false
        addSubview(ph)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        ph.font = (typingAttributes[.font] as? UIFont) ?? font
        ph.frame = CGRect(x: 0, y: textContainerInset.top, width: bounds.width, height: ph.font.lineHeight)
    }

    func updatePlaceholder() {
        ph.text = placeholder
        ph.isHidden = !(text ?? "").isEmpty || !isFirstResponder && placeholder.hasPrefix("Type")
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        updatePlaceholder()
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        updatePlaceholder()
        return ok
    }
}

/// The selection's formatting, for the format bar.
@MainActor
@Observable
final class FormatState {
    static let shared = FormatState()
    weak var view: RowTextView? { didSet { refresh() } }
    private(set) var bold = false
    private(set) var italic = false
    private(set) var underline = false
    private(set) var strike = false
    private(set) var code = false
    private(set) var hasSelection = false

    var coordinator: BlockTextView.Coordinator? { view?.coordinator }

    func refresh() {
        guard let c = coordinator else { hasSelection = false; return }
        bold = c.has(.mdBold)
        italic = c.has(.mdItalic)
        underline = c.has(.mdUnderline)
        strike = c.has(.mdStrike)
        code = c.has(.mdCode)
        hasSelection = (view?.selectedRange.length ?? 0) > 0
    }

    func toggle(_ k: NSAttributedString.Key) {
        coordinator?.toggle(k)
        refresh()
    }
}


extension NSAttributedString.Key {
    /// Seconds into the recording, on a time like [12:34] in the notes.
    static let chalkTime = NSAttributedString.Key("chalk.time")
}

/// Times in the notes ([12:34], [1:02:05]) are tappable when the notes belong to a class with a recording.
@MainActor
final class NoteTimes {
    static let shared = NoteTimes()
    /// Set by the class page while it's open.
    var seek: ((Double) -> Void)?

    private static let pattern = try! NSRegularExpression(pattern: #"\[(?:(\d{1,2}):)?(\d{1,2}):(\d{2})\]"#)

    static func mark(_ a: NSMutableAttributedString) {
        let s = a.string as NSString
        for m in pattern.matches(in: a.string, range: NSRange(location: 0, length: s.length)) {
            func n(_ i: Int) -> Double { m.range(at: i).location == NSNotFound ? 0 : Double(s.substring(with: m.range(at: i))) ?? 0 }
            let t = n(1) * 3600 + n(2) * 60 + n(3)
            a.addAttribute(.chalkTime, value: t, range: m.range)
            a.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: m.range)
            a.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue, range: m.range)
        }
    }
}
