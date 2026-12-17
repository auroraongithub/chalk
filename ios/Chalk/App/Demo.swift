import Foundation
import UIKit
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
        // a timetable: IT 212 Mon and Thu; on the "start-now" screen it's on right now
        if screen == "start-now" {
            let c = Calendar.current.dateComponents([.weekday, .hour, .minute], from: .now)
            let m = (c.hour ?? 9) * 60 + (c.minute ?? 0)
            db.schedule = [ClassTime(weekday: c.weekday ?? 2, start: max(m - 20, 0), end: min(m + 70, 23 * 60 + 59))]
        } else {
            db.schedule = [ClassTime(weekday: 2, start: 9 * 60 + 30, end: 11 * 60), ClassTime(weekday: 5, start: 13 * 60, end: 14 * 60 + 30)]
            phys.schedule = [ClassTime(weekday: 3, start: 13 * 60, end: 14 * 60 + 30)]
        }
        db.remind = true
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
            if tag != "main", !e2e, let bank = cardBank[term.subject?.name ?? ""] {
                let n = Int(ago) % 3 + 2
                let picked = (0..<n).map { bank[(Int(ago) + $0) % bank.count] }
                LectureFiles(id: l.id).notes = "Summary of the class.\n\n<details>\n<summary>Flashcards</summary>\n" +
                    picked.map { "\t- " + $0 }.joined(separator: "\n") + "\n</details>\n"
            }
            if tag == "main" {
                l.marks = [161]
                writeTranscript(l.id)
                let f = LectureFiles(id: l.id)
                if e2e {
                    l.pieces = f.loadPieces().count
                    l.piecesDone = l.pieces
                    continue
                }
                f.notes = screen == "notes-image" ? notesWithImage(f.dir) : notes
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

    /// The demo notes with a highlighted line and a small drawn ER diagram, for the image screenshot.
    static func notesWithImage(_ dir: URL) -> String {
        let size = CGSize(width: 800, height: 460)
        let img = UIGraphicsImageRenderer(size: size).image { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            let font = UIFont.systemFont(ofSize: 34, weight: .semibold)
            let small = UIFont.systemFont(ofSize: 26)
            func box(_ r: CGRect, _ title: String, _ cols: [String]) {
                let p = UIBezierPath(roundedRect: r, cornerRadius: 14)
                UIColor.systemBlue.withAlphaComponent(0.08).setFill(); p.fill()
                UIColor.systemBlue.setStroke(); p.lineWidth = 4; p.stroke()
                (title as NSString).draw(at: CGPoint(x: r.minX + 24, y: r.minY + 18), withAttributes: [.font: font])
                for (i, col) in cols.enumerated() {
                    (col as NSString).draw(at: CGPoint(x: r.minX + 24, y: r.minY + 78 + CGFloat(i) * 40),
                                           withAttributes: [.font: small, .foregroundColor: UIColor.darkGray])
                }
            }
            box(CGRect(x: 40, y: 80, width: 300, height: 220), "Student", ["student_id", "student_name"])
            box(CGRect(x: 460, y: 80, width: 300, height: 260), "Enrollment", ["student_id", "course_code", "grade"])
            let line = UIBezierPath()
            line.move(to: CGPoint(x: 340, y: 190)); line.addLine(to: CGPoint(x: 460, y: 190))
            UIColor.darkGray.setStroke(); line.lineWidth = 4; line.stroke()
        }
        let path = ImageStore.save(img, in: dir) ?? "images/missing.jpg"
        return notes.replacingOccurrences(of: "</callout>\n", with: """
        </callout>

        Watch for partial dependencies: they break 2NF. {color="yellow_bg"}

        ![ER diagram|250](\(path))

        """, options: [], range: notes.range(of: "</callout>\n"))
    }

    static let cardBank: [String: [String]] = [
        "IT 212 Database Systems": [
            "What is an ER diagram? :: A drawing of entities, their attributes and how they relate",
            "What does a crow's foot show? :: The many side of a relationship",
            "What is a primary key? :: A column (or columns) that identifies each row",
            "What is a foreign key? :: A column that points to a primary key in another table",
            "What is a composite key? :: A key made of two or more columns",
            "What is cardinality? :: How many of one entity relate to another",
        ],
        "Philosophy of the Human Person": [
            "What is embodiment? :: Being a person through a body, not just having one",
            "Who wrote Being and Time? :: Martin Heidegger",
            "What is transcendence? :: Going beyond one's limits and situation",
            "What does Dasein mean? :: Being-there: the human way of existing",
        ],
        "Physics 2": [
            "What is Coulomb's law? :: The force between charges is kq1q2/r²",
            "What is an electric field? :: Force per unit charge around a charge",
            "What is the unit of charge? :: The coulomb",
        ],
    ]

    static let notes = """
    Normalization organizes tables so each fact is stored once. Today covered **1NF** and **2NF**; 3NF is next meeting.

    <callout icon="📌" color="red">
    	**Key points**
    	- Quiz next Friday on ER diagrams up to 2NF [12:40]
    	- Know how to spot a partial dependency [31:05]
    </callout>

    $$
    \\text{pairs} = \\frac{n(n-1)}{2}
    $$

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
    	- What does 2NF add to 1NF? :: No partial dependencies: every non-key column depends on the whole key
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

    static let quiz: [QuizItem] = [
        QuizItem(kind: .mc, q: "What does first normal form (1NF) require?",
                 options: ["Every table has a foreign key", "Each cell holds one value, no repeating groups",
                           "No partial dependencies", "Every column depends on the key"],
                 right: 1, why: "1NF is about atomic values: one value per cell and no repeating groups. The professor used the phone numbers column as the example."),
        QuizItem(kind: .tf, q: "A table in 2NF can still have partial dependencies.", truth: false,
                 why: "2NF removes partial dependencies: every non-key column depends on the whole key."),
        QuizItem(kind: .short, q: "Why do we normalize a database?", model: "So each fact is stored once, which avoids update, insert and delete anomalies.",
                 why: "Less redundancy means fewer anomalies."),
        QuizItem(kind: .mc, q: "Which one is a transitive dependency?",
                 options: ["StudentID → Name", "StudentID → DeptID → DeptName", "OrderID, ItemID → Qty", "Name → Name"],
                 right: 1, why: "DeptName depends on StudentID only through DeptID."),
        QuizItem(kind: .tf, q: "The professor said 1NF and 2NF are on Friday's quiz.", truth: true, why: "Said near the end of class."),
    ]

    static let teachSummary = TeachSummary(
        well: ["Why normalize: each fact stored once", "1NF: one value per cell"],
        unclear: [.init(point: "What a partial dependency is", card: ("What is a partial dependency?", "A non-key column that depends on only part of a composite key"), lectureID: "demo-main"),
                  .init(point: "How 3NF differs from 2NF", card: ("How is 3NF different from 2NF?", "3NF also removes transitive dependencies"), lectureID: "demo-main")])

    /// Every fifth line or so a student, for the "speakers" screenshot.
    static func speakers(_ lines: [Line]) -> Speakers.Saved {
        var s = Speakers.Saved(main: 0)
        for (i, l) in lines.enumerated() { s.lines[(l.t * 100).rounded() / 100] = [3, 4, 9].contains(i % 10) ? 1 : 0 }
        return s
    }
}
