import Foundation
import SwiftData

/// Developer: a school year of made-up classes to try things on, kept apart from real ones.
/// Its classes have ids starting "sample-": they're never sent to the notes server or exported.
@MainActor
enum SampleData {
    static let yearName = "Sample Classes"

    static func isSample(_ id: String) -> Bool { id.hasPrefix("sample-") }

    static func exists(_ ctx: ModelContext) -> Bool {
        let n = yearName
        return ((try? ctx.fetchCount(FetchDescriptor<SchoolYear>(predicate: #Predicate { $0.name == n }))) ?? 0) > 0
    }

    static func add(_ ctx: ModelContext) {
        remove(ctx)
        let y = SchoolYear(name: yearName)
        // oldest, so it sits below the real school years
        y.created = .distantPast
        ctx.insert(y)
        let plan: [(String, [(String, [Double])])] = [
            ("IT 212 Database Systems", [("Prelim", [40, 37, 33]), ("Midterm", [9, 6, 2])]),
            ("Philosophy of the Human Person", [("Prelim", [30, 23]), ("Midterm", [8, 1])]),
            ("Physics 2", [("Prelim", [26, 19, 12]), ("Midterm", [5])]),
        ]
        var first = true
        for (sIndex, (name, terms)) in plan.enumerated() {
            let s = Subject(name: name, year: y)
            s.created = .now.addingTimeInterval(Double(-sIndex))
            ctx.insert(s)
            for (tIndex, (tName, days)) in terms.enumerated() {
                let t = Term(name: tName, subject: s)
                t.created = .now.addingTimeInterval(Double(tIndex - 10))
                ctx.insert(t)
                for ago in days {
                    let start = Calendar.current.startOfDay(for: .now.addingTimeInterval(-86400 * ago)).addingTimeInterval(9.5 * 3600)
                    let id = "sample-" + Lecture.newID()
                    let l = Lecture(id: id, started: start, term: t)
                    l.duration = 4800 + ago * 41
                    l.stateRaw = LectureState.done.rawValue
                    l.pieces = 160
                    l.piecesDone = 160
                    if Int(ago) % 3 == 0 { l.marks = [600 + ago * 20] }
                    ctx.insert(l)
                    Demo.writeTranscript(id)
                    let f = LectureFiles(id: id)
                    f.notes = first ? Demo.notes : notes(name, Int(ago))
                    first = false
                    var st = SyncState()
                    st.phase = .ready
                    st.ended = true
                    st.created = true
                    f.saveSync(st)
                }
            }
        }
        try? ctx.save()
        Log.add("sample classes added")
    }

    static func remove(_ ctx: ModelContext) {
        let all = (try? ctx.fetch(FetchDescriptor<Lecture>())) ?? []
        for l in all where isSample(l.id) { ClassDelete.run(l, ctx: ctx) }
        let n = yearName
        for y in (try? ctx.fetch(FetchDescriptor<SchoolYear>(predicate: #Predicate { $0.name == n }))) ?? [] {
            ctx.delete(y)
        }
        try? ctx.save()
    }

    private static func notes(_ subject: String, _ seed: Int) -> String {
        let bank = Demo.cardBank[subject] ?? []
        let cards = (0..<min(bank.count, 3 + seed % 3)).map { bank[(seed + $0) % bank.count] }
        return """
        Notes for this class of \(subject). The professor reviewed last meeting, then went through the new topic with examples.

        <callout icon="📌" color="red">
        \t**Key points**
        \t- Expect this on the next quiz [\(seed % 50 + 5):12]
        </callout>

        ## Main topic {toggle="true"}
        \t- The idea explained in plain words
        \t- An example worked through in class

        ## Flashcards {toggle="true"}
        \(cards.map { "\t" + $0 }.joined(separator: "\n"))
        """
    }
}
