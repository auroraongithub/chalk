import Foundation
import Observation
import SwiftData
import UserNotifications

/// What the phone has sent for one class, and where its notes are. Kept next to the class's files.
struct SyncState: Codable {
    enum Phase: String, Codable { case none, waiting, writing, ready, updating, failed }

    var created = false
    var sent: [String: Int] = [:]  // piece -> hash of its lines
    var marks: [Double]?
    var ended = false
    var phase: Phase = .none
    var error: String?
    /// Notes edited on the phone and not yet saved on the computer.
    var dirty = false
    var pendingMaterials: [Material] = []
    var notified = false
    /// The whole recording went to the computer to label speakers; when (seconds since 1970).
    var recordingSent: Double?
    var speakersDone: Bool?

    struct Material: Codable, Hashable {
        var name: String
        var kind: String
        var text: String
        var t: Double?
    }
}

extension LectureFiles {
    var syncURL: URL { dir.appending(path: "sync.json") }
    var notesURL: URL { dir.appending(path: "notes.md") }

    func loadSync() -> SyncState {
        guard let d = try? Data(contentsOf: syncURL), let s = try? JSONDecoder().decode(SyncState.self, from: d) else { return SyncState() }
        return s
    }

    func saveSync(_ s: SyncState) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: syncURL, options: .atomic) }
    }

    var notes: String? {
        get { try? String(contentsOf: notesURL, encoding: .utf8) }
        nonmutating set {
            if let v = newValue { try? v.write(to: notesURL, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: notesURL) }
        }
    }
}

/// Sends transcripts to the notes computer as they're made, asks for notes after class, and brings them back.
@MainActor
@Observable
final class NotesSync {
    static let shared = NotesSync()
    var context: ModelContext?
    /// Bumped when a class's notes or state change, so open screens reload.
    var revision: [String: Int] = [:]
    private var busy: Set<String> = []
    private var again: Set<String> = []
    private var poller: Task<Void, Never>?

    func state(_ id: String) -> SyncState { LectureFiles(id: id).loadSync() }

    private func bump(_ id: String) { revision[id, default: 0] += 1 }

    /// Push whatever is new for a class. Safe to call often.
    func kick(_ id: String) {
        guard NotesLink.isLinked, !Demo.isOn, !LectureFiles.isGone(id), !id.hasPrefix("sample-") else { return }
        if busy.contains(id) { again.insert(id); return }
        busy.insert(id)
        Task {
            await push(id)
            busy.remove(id)
            if again.remove(id) != nil { kick(id) }
            startPolling()
        }
    }

    func kickAll() {
        guard NotesLink.isLinked, let ctx = context else { return }
        let all = (try? ctx.fetch(FetchDescriptor<Lecture>())) ?? []
        for l in all where l.state != .recording || RecordingSession.shared.lecture?.id == l.id {
            let s = state(l.id)
            if !s.ended || s.phase == .waiting || s.phase == .writing || s.phase == .updating || s.dirty || !s.pendingMaterials.isEmpty {
                kick(l.id)
            }
        }
    }

    private func lecture(_ id: String) -> Lecture? {
        try? context?.fetch(FetchDescriptor<Lecture>(predicate: #Predicate { $0.id == id })).first
    }

    /// Loads, changes and saves a class's sync state in one go, so a slow push never writes back an old copy.
    private func update(_ id: String, _ f: (inout SyncState) -> Void) {
        let files = LectureFiles(id: id)
        var s = files.loadSync()
        f(&s)
        files.saveSync(s)
    }

    func push(_ id: String) async {
        guard let api = NotesAPI.current, let l = lecture(id) else { return }
        let files = LectureFiles(id: id)
        do {
            if !files.loadSync().created {
                var body: [String: Any] = ["id": id, "subject": l.subject?.name ?? "Class", "title": l.title,
                                           "started": l.started.timeIntervalSince1970]
                if let t = l.term?.name { body["term"] = t }
                _ = try await api.json("POST", "s", body: body)
                _ = try? await api.json("POST", "s/\(id)/meta", body: ["term": l.term?.name ?? "", "year": l.term?.subject?.year?.name ?? "",
                                                                       "terms": l.subject?.words ?? []])
                update(id) { $0.created = true }
            }
            // transcript pieces, including empty ones, so the computer knows how many to wait for
            for p in files.loadPieces() where p.done {
                let h = Self.hash(p.lines.map { "\($0.t)|\($0.text)" }.joined(separator: "\n"))
                if files.loadSync().sent[String(p.n)] == h { continue }
                let segs: [[String: Any]] = p.lines.map { ["start": $0.t - p.t0, "end": $0.e - p.t0, "text": $0.text] }
                _ = try await api.json("PUT", "s/\(id)/text/\(p.n)", body: ["t0": p.t0, "dur": p.dur, "segs": segs])
                update(id) { $0.sent[String(p.n)] = h }
            }
            let marks = l.marks
            if files.loadSync().marks != marks {
                _ = try await api.json("POST", "s/\(id)/marks", body: ["marks": marks])
                update(id) { $0.marks = marks }
            }
            if !files.loadSync().ended && l.state == .done {
                _ = try await api.json("POST", "s/\(id)/end", body: ["pieces": l.pieces])
                update(id) { $0.ended = true; $0.phase = .waiting }
                bump(id)
            }
            while let m = files.loadSync().pendingMaterials.first {
                var body: [String: Any] = ["name": m.name, "kind": m.kind, "text": m.text]
                if let t = m.t { body["t"] = t }
                let r = try await api.json("POST", "s/\(id)/material", body: body)
                update(id) { s in
                    if let i = s.pendingMaterials.firstIndex(of: m) { s.pendingMaterials.remove(at: i) }
                    if r["updating"] as? Bool == true { s.phase = .updating }
                }
                bump(id)
            }
            if files.loadSync().dirty, let md = files.notes {
                _ = try await api.raw("PUT", "s/\(id)/notes", body: Data(md.utf8), contentType: "text/markdown")
                // only clean if nothing was typed while it was sending
                update(id) { s in if files.notes == md { s.dirty = false } }
            }
            update(id) { s in if s.error != nil && s.phase != .failed { s.error = nil } }
        } catch {
            Log.add("sync \(id): \(error.localizedDescription)")
        }
    }

    /// A hash that stays the same between launches (FNV-1a).
    nonisolated static func hash(_ s: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return Int(truncatingIfNeeded: h)
    }

    // MARK: polling for notes

    func startPolling() {
        guard poller == nil else { return }
        poller = Task {
            while !Task.isCancelled {
                let waiting = waitingIDs()
                if waiting.isEmpty { break }
                for id in waiting { await poll(id) }
                try? await Task.sleep(for: .seconds(5))
            }
            poller = nil
        }
    }

    private func waitingIDs() -> [String] {
        guard let ctx = context else { return [] }
        let all = (try? ctx.fetch(FetchDescriptor<Lecture>())) ?? []
        return all.map(\.id).filter { id in
            let s = state(id)
            if [.waiting, .writing, .updating].contains(s.phase) { return true }
            // speakers are being labeled: check for up to two hours
            if let sent = s.recordingSent, s.speakersDone != true { return Date().timeIntervalSince1970 - sent < 7200 }
            return s.phase == .ready && s.recordingSent == nil && Speakers.enabled
        }
    }

    /// Checks one class on the computer; brings notes back when they're ready.
    func poll(_ id: String) async {
        guard let api = NotesAPI.current, !LectureFiles.isGone(id), !id.hasPrefix("sample-") else { return }
        let files = LectureFiles(id: id)
        guard let o = try? await api.json("GET", "s/\(id)?notes=1"), let m = o["meta"] as? [String: Any] else { return }
        var s = files.loadSync()
        let st = m["state"] as? String ?? ""
        let note = m["notes_state"] as? String ?? ""
        let before = s.phase
        switch st {
        case "ready":
            if let md = o["notes"] as? String, !md.isEmpty, !s.dirty, md != files.notes {
                files.notes = md
                MarkdownExport.shared.changed(id)
            }
            s.phase = .ready
            s.error = note.contains("failed") ? Self.friendly(note) : nil
        case "failed":
            s.phase = .failed
            s.error = Self.friendly(note)
        case "notes":
            s.phase = .writing
        case "updating":
            s.phase = .updating
        case "ending", "live":
            s.phase = s.ended ? .waiting : s.phase
        default: break
        }
        files.saveSync(s)
        if let sp = o["speakers"] as? [String: Any], s.speakersDone != true {
            Speakers.save(id, sp)
            update(id) { $0.speakersDone = true }
            bump(id)
        }
        if s.phase == .ready && s.recordingSent == nil { Task { await sendRecording(id) } }
        if before != s.phase || st == "ready" { bump(id) }
        if s.phase == .ready && before != .ready && !s.notified {
            s.notified = true
            files.saveSync(s)
            notifyReady(id)
        }
    }

    private var uploading: Set<String> = []

    /// The whole recording, so the computer can tell the professor from students. Wi-Fi only.
    func sendRecording(_ id: String) async {
        guard Speakers.enabled, let api = NotesAPI.current, !uploading.contains(id) else { return }
        let files = LectureFiles(id: id)
        guard let d = try? Data(contentsOf: files.audio, options: .mappedIfSafe) else { return }
        uploading.insert(id)
        defer { uploading.remove(id) }
        do {
            _ = try await api.raw("PUT", "s/\(id)/recording", body: d, contentType: "audio/mp4", timeout: 900, cellular: false)
            update(id) { $0.recordingSent = Date().timeIntervalSince1970 }
            Log.add("recording sent for speakers: \(d.count / 1_000_000) MB")
        } catch {
            Log.add("recording not sent yet: \(error.localizedDescription)")
        }
    }

    private static func friendly(_ s: String) -> String {
        if s.hasPrefix("edit") { return "Couldn't change the notes. Try again." }
        if s.hasPrefix("material") { return "Couldn't add the material to the notes. Try again." }
        return "Couldn't write the notes. Try again."
    }

    private func notifyReady(_ id: String) {
        guard let l = lecture(id) else { return }
        let c = UNMutableNotificationContent()
        c.title = "Notes ready"
        c.body = "\(l.subject?.name ?? "Class") · \(l.displayTitle)"
        c.sound = .default
        c.userInfo = ["lecture": id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "notes-\(id)", content: c, trigger: nil))
    }

    // MARK: actions from the class page

    /// A deleted class: drop its pending sends.
    func forget(_ id: String) {
        pending[id]?.cancel()
        pending[id] = nil
        again.remove(id)
        bump(id)
    }

    func saveEdited(_ id: String, _ md: String) {
        guard !LectureFiles.isGone(id) else { return }
        let files = LectureFiles(id: id)
        files.notes = md
        MarkdownExport.shared.changed(id)
        var s = files.loadSync()
        s.dirty = true
        files.saveSync(s)
        debounce(id)
    }

    private var pending: [String: Task<Void, Never>] = [:]

    private func debounce(_ id: String) {
        pending[id]?.cancel()
        pending[id] = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { kick(id) }
        }
    }

    private func set(_ id: String, _ phase: SyncState.Phase) {
        let files = LectureFiles(id: id)
        var s = files.loadSync()
        s.phase = phase
        s.error = nil
        files.saveSync(s)
        bump(id)
    }

    /// Change the notes by saying what to change.
    func edit(_ id: String, request: String) async throws {
        guard let api = NotesAPI.current else { throw NotesError.notLinked }
        await push(id)
        _ = try await api.json("POST", "s/\(id)/edit", body: ["request": request])
        set(id, .updating)
        startPolling()
    }

    /// Write the notes again from the transcript.
    func regenerate(_ id: String) async throws {
        guard let api = NotesAPI.current else { throw NotesError.notLinked }
        await push(id)
        _ = try await api.json("POST", "s/\(id)/redo")
        let files = LectureFiles(id: id)
        var s = files.loadSync()
        s.dirty = false
        s.ended = true
        s.notified = false
        files.saveSync(s)
        set(id, .waiting)
        startPolling()
    }

    func addMaterial(_ id: String, _ m: SyncState.Material) {
        let files = LectureFiles(id: id)
        var s = files.loadSync()
        s.pendingMaterials.append(m)
        files.saveSync(s)
        bump(id)
        kick(id)
    }

    func ask(_ id: String, _ q: String, history: [[String: String]]) async throws -> String {
        guard let api = NotesAPI.current else { throw NotesError.notLinked }
        await push(id)
        let r = try await api.json("POST", "s/\(id)/ask", body: ["q": q, "history": history], timeout: 180)
        return r["answer"] as? String ?? ""
    }

    /// A question across several classes of a subject.
    func ask(ids: [String], subject: String, _ q: String, history: [[String: String]]) async throws -> String {
        guard let api = NotesAPI.current else { throw NotesError.notLinked }
        for id in ids { await push(id) }
        let r = try await api.json("POST", "ask", body: ["ids": ids, "subject": subject, "q": q, "history": history], timeout: 240)
        return r["answer"] as? String ?? ""
    }

    func study(ids: [String], subject: String, focus: String) async throws -> String {
        guard let api = NotesAPI.current else { throw NotesError.notLinked }
        for id in ids { await push(id) }
        let r = try await api.json("POST", "study", body: ["ids": ids, "subject": subject, "focus": focus])
        guard let jid = r["id"] as? String else { throw NotesError.message("Couldn't start the study guide.") }
        while true {
            do { try await Task.sleep(for: .seconds(4)) } catch {
                // stopped from the phone: tell the server to drop the result
                _ = try? await api.json("DELETE", "study/\(jid)")
                throw error
            }
            let o = try await api.json("GET", "study/\(jid)")
            switch o["state"] as? String {
            case "ready": return o["md"] as? String ?? ""
            case "failed": throw NotesError.message("Couldn't make the study guide. Try again.")
            default: continue
            }
        }
    }

    /// A study tool on the notes server (quiz, grade, dump, teach, teach_end, recap). The slow ones run as a job
    /// that's polled until it's done; stopping the task stops waiting.
    func tool(_ kind: String, ids: [String], subject: String, _ extra: [String: Any] = [:]) async throws -> [String: Any] {
        guard let api = NotesAPI.current else { throw NotesError.notLinked }
        for id in ids { await push(id) }
        var body = extra
        body["ids"] = ids
        body["subject"] = subject
        let r = try await api.json("POST", "tool/\(kind)", body: body, timeout: 240)
        guard ["quiz", "dump", "recap"].contains(kind) else { return r }
        guard let jid = r["id"] as? String else { throw NotesError.message("Couldn't start it. Try again.") }
        while true {
            try await Task.sleep(for: .seconds(3))
            let o = try await api.json("GET", "job/\(jid)")
            switch o["state"] as? String {
            case "ready": return o["result"] as? [String: Any] ?? [:]
            case "failed": throw NotesError.message("That didn't work. Try again.")
            default: continue
            }
        }
    }
}

/// Who said each transcript line, from the notes computer: the professor (the voice that talks most) or
/// someone else. Kept next to the class's files; the student's own fixes win.
enum Speakers {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "speakers-on") as? Bool ?? true }

    struct Saved: Codable {
        var lines: [Double: Int] = [:]   // line start -> speaker
        var main: Int?
        var fixes: [String: Bool] = [:]  // line id -> is the professor
    }

    static func url(_ id: String) -> URL { LectureFiles(id: id).dir.appending(path: "speakers.json") }

    static func load(_ id: String) -> Saved? {
        guard let d = try? Data(contentsOf: url(id)) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: d)
    }

    static func write(_ id: String, _ s: Saved) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: url(id)) }
    }

    static func save(_ id: String, _ o: [String: Any]) {
        var s = load(id) ?? Saved()
        s.lines = [:]
        for pair in o["lines"] as? [[Any]] ?? [] {
            guard pair.count == 2, let t = (pair[0] as? NSNumber)?.doubleValue, let w = (pair[1] as? NSNumber)?.intValue else { continue }
            s.lines[(t * 100).rounded() / 100] = w
        }
        s.main = (o["main"] as? NSNumber)?.intValue
        write(id, s)
    }

    /// nil when unknown (too short to tell, or not labeled yet).
    static func isProfessor(_ line: Line, in s: Saved?) -> Bool? {
        guard let s else { return nil }
        if let f = s.fixes[line.id] { return f }
        guard let main = s.main, let w = s.lines[(line.t * 100).rounded() / 100] else { return nil }
        return w == main
    }

    static func fix(_ id: String, _ line: Line, professor: Bool) {
        var s = load(id) ?? Saved()
        s.fixes[line.id] = professor
        write(id, s)
    }
}
