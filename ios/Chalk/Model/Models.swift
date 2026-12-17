import Foundation
import SwiftData

@Model
final class SchoolYear {
    var name: String
    var created: Date
    @Relationship(deleteRule: .cascade, inverse: \Subject.year) var subjects: [Subject] = []

    init(name: String) {
        self.name = name
        self.created = .now
    }
}

@Model
final class Subject {
    var name: String
    var created: Date
    var year: SchoolYear?
    /// Names and terms fed to the transcription so they're spelled right.
    var words: [String] = []
    /// The weekly meetings, encoded `[ClassTime]` (see Timetable). Empty when no schedule is set.
    var scheduleData: Data = Data()
    /// A notification at each meeting's start time.
    var remind: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \Term.subject) var terms: [Term] = []

    init(name: String, year: SchoolYear?) {
        self.name = name
        self.created = .now
        self.year = year
    }

    var sortedTerms: [Term] { terms.sorted { $0.created < $1.created } }
    var latestTerm: Term? { sortedTerms.last }
    var lectures: [Lecture] { terms.flatMap(\.lectures).filter { !$0.isDeleted } }
    var lastUsed: Date { lectures.map(\.started).max() ?? created }
}

@Model
final class Term {
    var name: String
    var created: Date
    var subject: Subject?
    @Relationship(deleteRule: .cascade, inverse: \Lecture.term) var lectures: [Lecture] = []

    init(name: String, subject: Subject?) {
        self.name = name
        self.created = .now
        self.subject = subject
    }

    var sortedLectures: [Lecture] { lectures.filter { !$0.isDeleted }.sorted { $0.started > $1.started } }
}

enum LectureState: String, Codable {
    case recording, transcribing, done
}

@Model
final class Lecture {
    @Attribute(.unique) var id: String
    var title: String
    var started: Date
    var duration: Double
    var term: Term?
    var stateRaw: String
    var marks: [Double] = []
    var pieces: Int = 0
    var piecesDone: Int = 0
    var model: String = ""

    init(id: String = Lecture.newID(), title: String = "", started: Date = .now, term: Term?) {
        self.id = id
        self.title = title
        self.started = started
        self.duration = 0
        self.term = term
        self.stateRaw = LectureState.recording.rawValue
    }

    var state: LectureState {
        get { LectureState(rawValue: stateRaw) ?? .done }
        set { stateRaw = newValue.rawValue }
    }

    var subject: Subject? { term?.subject }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return started.formatted(.dateTime.month(.abbreviated).day())
    }

    static func newID() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        let suffix = String(UUID().uuidString.prefix(6)).lowercased()
        return f.string(from: .now) + "-" + suffix
    }
}

extension Double {
    /// 75 -> "1:15", 3725 -> "1:02:05"
    var clock: String {
        let t = Int(self.rounded(.down))
        let h = t / 3600, m = t / 60 % 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// A length to glance at: 5320 -> "1:28", 1500 -> "25 min"
    var short: String {
        let m = Int(self / 60)
        return m >= 60 ? String(format: "%d:%02d", m / 60, m % 60) : "\(max(m, 1)) min"
    }
}
