import Foundation

/// Transcript edits, kept separate so they can be unit tested.
enum Transcript {
    static func replace(_ pieces: inout [Piece], lineID: String, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for i in pieces.indices {
            if let j = pieces[i].lines.firstIndex(where: { $0.id == lineID }) {
                if t.isEmpty {
                    pieces[i].lines.remove(at: j)
                } else {
                    pieces[i].lines[j].text = t
                    pieces[i].lines[j].edited = true
                }
                return
            }
        }
    }

    /// Words in the fixed text that weren't in the original: offered for the subject's word list.
    static func newWords(from old: String, to new: String) -> [String] {
        func words(_ s: String) -> [String] {
            s.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-'")).inverted)
                .filter { $0.count > 1 }
        }
        let before = Set(words(old).map { $0.lowercased() })
        var seen = Set<String>()
        return words(new).filter { w in
            let k = w.lowercased()
            guard !before.contains(k), !seen.contains(k) else { return false }
            seen.insert(k)
            return true
        }
    }
}

