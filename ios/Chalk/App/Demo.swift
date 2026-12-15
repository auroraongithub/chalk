import Foundation
import SwiftData

/// Demo data for simulator screenshots: launch with `-demo -screen <name>`.
enum Demo {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }

    static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static var screen: String { arg("-screen") ?? "" }
    /// UI test of the notes sync: demo classes, but synced for real with the server given in -server/-token.
    static var e2e: Bool { ProcessInfo.processInfo.arguments.contains("-e2e") }

    static let transcript: [String] = [
        "Okay good morning class, upo na kayo.",
        "So last meeting we talked about ER diagrams, diba. Today naman, normalization.",
        "Normalization, ang purpose niya is para ma-reduce yung redundancy sa database natin.",
        "Yung paulit-ulit na data, yun yung gusto nating tanggalin.",
        "First normal form, or 1NF. Simple lang to: bawat cell dapat isa lang yung value.",
        "Walang repeating groups.",
        "Halimbawa, kung may student table tayo tapos yung phone column may tatlong numbers, hindi yan 1NF.",
        "Tandaan niyo to ha, lalabas to sa prelim: 1NF is atomic values.",
        "Second normal form, 2NF. Dapat 1NF na siya, tapos walang partial dependency.",
        "Ibig sabihin, kung composite key, lahat ng non-key columns dapat naka-depend sa buong key.",
        "Example, enrollment table with student ID and course code as the key.",
        "Kung yung student name naka-depend lang sa student ID, partial dependency yan.",
        "Okay, yung quiz natin next Friday, coverage is ER diagrams up to 2NF.",
    ]

    @MainActor static func seed(_ ctx: ModelContext) {
        UserDefaults.standard.set(screen != "onboarding", forKey: "onboarded")
        let y0 = SchoolYear(name: "2025–2026")
        y0.created = .now.addingTimeInterval(-86400 * 400)
        let y = SchoolYear(name: "2026–2027")
        ctx.insert(y0)
        ctx.insert(y)
        let old = Subject(name: "Purposive Communication", year: y0)
        ctx.insert(old)
        let ot = Term(name: "Finals", subject: old)
        ctx.insert(ot)

        let db = Subject(name: "IT 212 Database Systems", year: y)
        db.words = ["normalization", "1NF", "2NF", "composite key", "Sir Dela Cruz"]
        let phil = Subject(name: "Philosophy of the Human Person", year: y)
        let phys = Subject(name: "Physics 2", year: y)
        [db, phil, phys].forEach(ctx.insert)
        let prelim = Term(name: "Prelim", subject: db)
        prelim.created = .now.addingTimeInterval(-86400 * 40)
        let mid = Term(name: "Midterm", subject: db)
        let pt = Term(name: "Prelim", subject: phil)
        let ph = Term(name: "Prelim", subject: phys)
        [prelim, mid, pt, ph].forEach(ctx.insert)

        let days: [(Term, Double, String)] = [
            (mid, 1, "main"), (mid, 3, ""), (mid, 8, ""), (prelim, 30, ""), (prelim, 33, ""),
            (pt, 2, ""), (pt, 9, ""), (ph, 4, ""), (ot, 300, ""),
        ]
        for (term, ago, tag) in days {
            var d = Calendar.current.startOfDay(for: .now.addingTimeInterval(-86400 * ago))
            d = d.addingTimeInterval(9.5 * 3600)
            let l = Lecture(id: tag == "main" ? "demo-main" : Lecture.newID() + "\(Int(ago))", started: d, term: term)
            l.duration = 5400 - ago * 37
            l.stateRaw = LectureState.done.rawValue
            l.pieces = 180
            l.piecesDone = 180
            ctx.insert(l)
            if tag == "main" {
                l.marks = [161]
                writeTranscript(l.id)
                let f = LectureFiles(id: l.id)
                if e2e {
                    l.pieces = f.loadPieces().count
                    l.piecesDone = l.pieces
                    continue
                }
                f.notes = notes
                var st = SyncState()
                st.phase = .ready
                st.ended = true
                f.saveSync(st)
            }
        }
        if screen == "lecture-transcribing" {
            let l = Lecture(id: "demo-busy", started: .now.addingTimeInterval(-3000), term: mid)
            l.stateRaw = LectureState.transcribing.rawValue
            l.duration = 2950
            l.pieces = 98
            l.piecesDone = 61
            ctx.insert(l)
            writeTranscript(l.id)
        }
        try? ctx.save()
        if screen == "live" { RecordingSession.shared.demo(ctx: ctx, term: mid) }
    }

    static let notes = """
    Normalization organizes tables so each fact is stored once. Today covered **1NF** and **2NF**; 3NF is next meeting.

    <callout icon="⚠️" color="yellow_bg">
    	**Quiz next Friday:** ER diagrams up to 2NF. Sir said to know how to spot a partial dependency.
    </callout>

    ## Why normalize {toggle="true"}
    	- Removes redundancy: the same data isn't repeated across rows
    	- Avoids update, insert and delete anomalies
    	- "Para ma-reduce yung redundancy sa database natin"

    ## First normal form (1NF) {toggle="true"}
    	- Every cell holds one atomic value
    	- No repeating groups
    	<details>
    	<summary>Example</summary>
    		A student table with a phone column holding 3 numbers is **not** in 1NF. Split them into rows or a separate table.
    	</details>

    ## Second normal form (2NF) {toggle="true"}
    	- Already in 1NF, and no **partial dependency**
    	- With a composite key, every non-key column depends on the *whole* key
    	<details>
    	<summary>Example</summary>
    		Enrollment(student_id, course_code, student_name): student_name depends only on student_id, so it's a partial dependency. Move it to a Student table.
    	</details>

    <details>
    <summary>Flashcards</summary>
    	- What does 1NF require? :: Atomic values and no repeating groups
    	- What is a partial dependency? :: A non-key column that depends on only part of a composite key
    </details>
    """

    static func writeTranscript(_ id: String) {
        let f = LectureFiles(id: id)
        var t = 5.0
        var pieces: [Piece] = []
        for (n, chunk) in stride(from: 0, to: transcript.count, by: 3).enumerated() {
            let t0 = t
            var lines: [Line] = []
            for (i, s) in transcript[chunk..<min(chunk + 3, transcript.count)].enumerated() {
                lines.append(Line(id: "\(n)-\(i)", t: t, e: t + 9, text: s))
                t += 11 + Double(s.count % 7) * 4
            }
            pieces.append(Piece(n: n, t0: t0, dur: t - t0, lines: lines, done: true))
        }
        f.savePieces(pieces)
    }
}
