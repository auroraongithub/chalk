import Foundation
import SwiftData

/// One `question :: answer` line from a class's notes.
struct ReviewCard: Identifiable, Hashable {
    /// "<class id>|<hash of the question>": stays the same while the question does.
    var id: String
    var lectureID: String
    var question: String
    var answer: String

    static func key(_ lectureID: String, _ question: String) -> String {
        lectureID + "|" + String(NotesSync.hash(question.lowercased()), radix: 36)
    }
}

/// Where a card sits: its school year, subject, term and class (store IDs), for the Review tree and its counts.
struct CardPlace: Hashable {
    var year: String
    var subject: String
    var term: String
    var lecture: String

    var groups: [String] { ["y:" + year, "s:" + subject, "t:" + term, "l:" + lecture] }
}

enum CardParse {
    /// The cards inside a Flashcards section (a heading or toggle whose title says flashcards).
    static func cards(lectureID: String, md: String) -> [ReviewCard] {
        var out: [ReviewCard] = []
        var inCards = false
        var seen: Set<String> = []
        for raw in md.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if line.hasPrefix("#") || lower.hasPrefix("<summary") {
                inCards = lower.contains("flashcard")
                continue
            }
            if lower.hasPrefix("</details") { inCards = false; continue }
            guard inCards, let c = Flashcard(line: strip(line)) else { continue }
            let id = ReviewCard.key(lectureID, c.question)
            if seen.insert(id).inserted {
                out.append(ReviewCard(id: id, lectureID: lectureID, question: c.question, answer: c.answer))
            }
        }
        return out
    }

    /// A list line without its marker: "- ", "* ", "1. ".
    static func strip(_ line: String) -> String {
        var s = Substring(line)
        if s.hasPrefix("- ") || s.hasPrefix("* ") { s = s.dropFirst(2) }
        else if let dot = s.firstIndex(of: "."), s[..<dot].allSatisfy(\.isNumber), !s[..<dot].isEmpty {
            s = s[s.index(after: dot)...]
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// The notes with cards added after the last card under the Flashcards heading, or in a new
    /// Flashcards toggle at the end.
    static func adding(_ cards: [(String, String)], to md: String) -> String {
        var lines = md.components(separatedBy: "\n")
        let new = cards.map { "\($0.0) :: \($0.1)" }
        if let h = lines.firstIndex(where: { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("#") && t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("flashcards")
        }) {
            let level = lines[h].trimmingCharacters(in: .whitespaces).prefix { $0 == "#" }.count
            var end = h + 1
            var last = h
            while end < lines.count {
                let t = lines[end].trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("#"), t.prefix(while: { $0 == "#" }).count <= level { break }
                if Flashcard(line: strip(t)) != nil { last = end }
                end += 1
            }
            let indent = last == h ? "" : String(lines[last].prefix { $0 == " " || $0 == "\t" })
            lines.insert(contentsOf: new.map { indent + $0 }, at: last + 1)
            return lines.joined(separator: "\n")
        }
        let base = md.trimmingCharacters(in: .newlines)
        return (base.isEmpty ? "" : base + "\n\n") + "## Flashcards {toggle=\"true\"}\n" + new.joined(separator: "\n") + "\n"
    }

    /// The notes with one card's line replaced (or removed when `with` is nil). The line's indent and marker stay.
    static func replacing(_ card: ReviewCard, in md: String, with new: (String, String)?) -> String? {
        var lines = md.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { l in
            guard let c = Flashcard(line: strip(l.trimmingCharacters(in: .whitespaces))) else { return false }
            return ReviewCard.key(card.lectureID, c.question) == card.id
        }) else { return nil }
        if let new {
            let l = lines[i]
            let indent = l.prefix { $0 == " " || $0 == "\t" }
            let body = l.dropFirst(indent.count)
            let marker = body.hasPrefix("- ") ? "- " : body.hasPrefix("* ") ? "* " : ""
            lines[i] = String(indent) + marker + new.0 + " :: " + new.1
        } else {
            lines.remove(at: i)
        }
        return lines.joined(separator: "\n")
    }
}

/// Spaced repetition for every card in every class: when each is due, what's paused, and how many new cards today.
@MainActor
@Observable
final class ReviewStore {
    static let shared = ReviewStore()

    struct CardState: Codable {
        /// Nil until the card is first practiced.
        var due: Date?
        var step = 0
        var paused = false
    }

    private struct Saved: Codable {
        var cards: [String: CardState] = [:]
        var pausedGroups: Set<String> = []
        var newDay: String = ""
        var newCount = 0
    }

    /// Days until a card comes back after each "Got it" in a row.
    static let intervals = [1, 3, 8, 21, 45, 90, 180]
    /// New cards brought in per day, so a long class doesn't bury the rest.
    static let newPerDay = 20

    private var saved = Saved()
    /// Bumped on every change so the Review screen recounts.
    private(set) var revision = 0

    private var url: URL { URL.documentsDirectory.appending(path: "review.json") }

    private init() {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s }
    }

    private func save() {
        revision += 1
        if let d = try? JSONEncoder().encode(saved) { try? d.write(to: url, options: .atomic) }
    }

    func state(_ id: String) -> CardState { saved.cards[id] ?? CardState() }

    func isPaused(_ card: ReviewCard, _ place: CardPlace?) -> Bool {
        if state(card.id).paused { return true }
        return place?.groups.contains { saved.pausedGroups.contains($0) } ?? false
    }

    func isGroupPaused(_ key: String) -> Bool { saved.pausedGroups.contains(key) }

    func setGroupPaused(_ key: String, _ on: Bool) {
        if on { saved.pausedGroups.insert(key) } else { saved.pausedGroups.remove(key) }
        save()
    }

    func setPaused(_ ids: [String], _ on: Bool) {
        for id in ids { var s = state(id); s.paused = on; saved.cards[id] = s }
        save()
    }

    private static var today: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: .now)
    }

    private var newLeft: Int {
        Self.newPerDay - (saved.newDay == Self.today ? saved.newCount : 0)
    }

    /// The cards due now: practiced cards whose day has come, then new cards up to today's allowance.
    /// `cards` should run oldest class first, so new cards come in class order.
    func due(_ cards: [ReviewCard], places: [String: CardPlace]) -> Set<String> {
        let end = Calendar.current.startOfDay(for: .now).addingTimeInterval(86400)
        var out: Set<String> = []
        var fresh = max(0, newLeft)
        for c in cards where !isPaused(c, places[c.lectureID]) {
            if let d = state(c.id).due {
                if d < end { out.insert(c.id) }
            } else if fresh > 0 {
                out.insert(c.id)
                fresh -= 1
            }
        }
        return out
    }

    /// How many practiced cards come back tomorrow.
    func dueTomorrow(_ cards: [ReviewCard], places: [String: CardPlace]) -> Int {
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(86400)
        let end = start.addingTimeInterval(86400)
        return cards.filter { c in
            guard !isPaused(c, places[c.lectureID]), let d = state(c.id).due else { return false }
            return d >= start && d < end
        }.count
    }

    /// Again: back to the start, due tomorrow (and shown again in this round). Got it: the next, longer gap.
    func grade(_ card: ReviewCard, gotIt: Bool) {
        var s = state(card.id)
        if s.due == nil {
            if saved.newDay != Self.today { saved.newDay = Self.today; saved.newCount = 0 }
            saved.newCount += 1
        }
        s.step = gotIt ? min(s.step + 1, Self.intervals.count) : 0
        let days = gotIt ? Self.intervals[min(s.step, Self.intervals.count) - 1] : 1
        s.due = Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(days) * 86400)
        saved.cards[card.id] = s
        save()
    }

    /// Keeps a card's progress when its question is edited.
    func move(_ from: String, to: String) {
        guard from != to, let s = saved.cards.removeValue(forKey: from) else { return }
        saved.cards[to] = s
        save()
    }

    /// A deleted class's cards.
    func forgetClass(_ lectureID: String) {
        saved.cards = saved.cards.filter { !$0.key.hasPrefix(lectureID + "|") }
        save()
    }

    func forget(_ ids: [String]) {
        for id in ids { saved.cards.removeValue(forKey: id) }
        save()
    }

    // MARK: cards from the notes

    /// Every card in every class, oldest class first, and where each class sits.
    static func deck(_ lectures: [Lecture]) -> (cards: [ReviewCard], places: [String: CardPlace]) {
        var cards: [ReviewCard] = []
        var places: [String: CardPlace] = [:]
        for l in lectures.sorted(by: { $0.started < $1.started }) {
            guard let term = l.term, let subject = term.subject else { continue }
            guard let md = LectureFiles(id: l.id).notes, md.contains("::") else { continue }
            let found = CardParse.cards(lectureID: l.id, md: md)
            guard !found.isEmpty else { continue }
            cards += found
            places[l.id] = CardPlace(year: subject.year?.cardKey ?? "",
                                     subject: subject.cardKey,
                                     term: term.cardKey,
                                     lecture: l.id)
        }
        return (cards, places)
    }

    /// Writes an edited card back into its class's notes. Returns false if the line wasn't found.
    @discardableResult
    func edit(_ card: ReviewCard, question: String, answer: String) -> Bool {
        let files = LectureFiles(id: card.lectureID)
        guard let md = files.notes,
              let new = CardParse.replacing(card, in: md, with: (question, answer)) else { return false }
        NotesSync.shared.saveEdited(card.lectureID, new)
        move(card.id, to: ReviewCard.key(card.lectureID, question))
        return true
    }

    /// Adds new cards to a class's notes, under its Flashcards heading (made if there's none).
    /// Returns how many were new.
    @discardableResult
    func add(_ cards: [(String, String)], to lectureID: String) -> Int {
        let files = LectureFiles(id: lectureID)
        let md = files.notes ?? ""
        let have = Set(CardParse.cards(lectureID: lectureID, md: md).map(\.id))
        let fresh = cards.filter { !have.contains(ReviewCard.key(lectureID, $0.0)) && !$0.0.isEmpty && !$0.1.isEmpty }
        guard !fresh.isEmpty else { return 0 }
        NotesSync.shared.saveEdited(lectureID, CardParse.adding(fresh, to: md))
        NotesSync.shared.revision["review", default: 0] += 1
        return fresh.count
    }

    /// Takes cards out of their notes for good.
    func delete(_ cards: [ReviewCard]) {
        for (lecture, group) in Dictionary(grouping: cards, by: \.lectureID) {
            let files = LectureFiles(id: lecture)
            guard var md = files.notes else { continue }
            for c in group { if let new = CardParse.replacing(c, in: md, with: nil) { md = new } }
            NotesSync.shared.saveEdited(lecture, md)
        }
        forget(cards.map(\.id))
    }
}

/// Keys for the Review tree and for pausing a whole year, subject or term. They have to stay the same across
/// launches (pauses are saved), so they come from the name and when each was made, not from the store's IDs.
extension SchoolYear { var cardKey: String { name + "@" + String(Int(created.timeIntervalSince1970 * 1000)) } }
extension Subject { var cardKey: String { name + "@" + String(Int(created.timeIntervalSince1970 * 1000)) } }
extension Term { var cardKey: String { (subject?.cardKey ?? "") + "/" + name + "@" + String(Int(created.timeIntervalSince1970 * 1000)) } }
