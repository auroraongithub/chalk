import Foundation
import Observation
import SwiftData
import UIKit

/// Transcribes pieces in order for any class (live, or catching up afterwards): several at once when an online
/// service is doing it, one at a time on the iPhone.
/// A piece waits on disk as pieces/<n>.wav until it's done, so nothing is lost if the app is closed.
@MainActor
@Observable
final class TranscriptionService {
    static let shared = TranscriptionService()

    struct Job: Hashable {
        var lecture: String
        var n: Int
    }

    private(set) var queue: [Job] = []
    /// Pieces being transcribed right now.
    private(set) var active: Set<Job> = []
    var working: Job? { active.first }
    /// The on-device model runs one piece at a time.
    private var deviceBusy = false
    /// Online services take several pieces at once.
    private let onlineWidth = 4
    /// Bumped whenever a class's transcript changes; views reload on it.
    private(set) var revision: [String: Int] = [:]
    private(set) var lastSeconds: Double = 0
    private(set) var lastSpeed: Double = 0
    private(set) var error: String?
    var context: ModelContext?
    /// Demo/screenshot mode: never loads a model.
    var disabled = false

    private var running = false
    private var failures: [Job: Int] = [:]
    /// Classes deleted while their pieces were queued or being transcribed.
    private var gone: Set<String> = []
    /// "Groq" or "iPhone": where the last piece was transcribed.
    private(set) var lastEngine = ""

    /// Paused by the user: pieces wait on disk until transcribing is resumed (also after a restart).
    private(set) var paused = UserDefaults.standard.bool(forKey: "transcribe-paused")

    func setPaused(_ p: Bool) {
        paused = p
        UserDefaults.standard.set(p, forKey: "transcribe-paused")
        if !p { kick() }
    }

    /// A class was deleted: drop its waiting pieces and ignore the one being transcribed.
    func forget(_ lecture: String) {
        gone.insert(lecture)
        queue.removeAll { $0.lecture == lecture }
    }

    func enqueue(_ lecture: String, _ n: Int) {
        gone.remove(lecture)
        let j = Job(lecture: lecture, n: n)
        if !queue.contains(j) && !active.contains(j) { queue.append(j) }
        kick()
    }

    /// Picks up pieces left from an earlier run.
    func resume() {
        guard let context else { return }
        let all = (try? context.fetch(FetchDescriptor<Lecture>())) ?? []
        for l in all where l.state == .recording && RecordingSession.shared.lecture?.id != l.id {
            Recovery.recover(l)
        }
        for l in all where l.state != .done || l.piecesDone < l.pieces {
            let f = LectureFiles(id: l.id)
            for p in f.loadPieces() where !p.done && FileManager.default.fileExists(atPath: f.pieceURL(p.n).path) {
                enqueue(l.id, p.n)
            }
            if l.state == .transcribing && pending(l.id) == 0 { l.state = .done }
        }
        try? context.save()
    }

    /// Pieces waiting across all classes.
    var pendingAll: Int { queue.count + active.count }

    func pending(_ lecture: String) -> Int {
        queue.filter { $0.lecture == lecture }.count + active.filter { $0.lecture == lecture }.count
    }

    private var retryTask: Task<Void, Never>?

    /// Online transcription is timing out on a poor connection (not offline): the student is asked whether this
    /// iPhone should do it instead. Offline, the iPhone takes over by itself.
    var askSlow = false
    enum SlowChoice { case iPhone, wait }
    private var slowChoice: SlowChoice? { didSet { choiceAt = .now } }
    private var choiceAt = Date.distantPast
    private var slowFailures = 0

    func choose(_ c: SlowChoice) {
        slowChoice = c
        askSlow = false
        error = c == .wait ? "Waiting for a better connection." : nil
        if c == .wait { retryLater(at: .now.addingTimeInterval(30)) } else { kick() }
    }

    private static func isSlow(_ e: Error) -> Bool {
        let codes: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed,
                                         .secureConnectionFailed, .cannotFindHost]
        return (e as? URLError).map { codes.contains($0.code) } ?? false
    }

    /// When online transcription is back, if every online service is at its limit right now.
    static var onlineAgain: Date? {
        let waits = [(GroqEngine.key != nil, GroqEngine.waitUntil), (CloudflareEngine.token != nil, CloudflareEngine.waitUntil)]
            .filter { $0.0 }.map(\.1)
        guard !waits.isEmpty, waits.allSatisfy({ ($0 ?? .distantPast) > .now }) else { return nil }
        return waits.compactMap { $0 }.min()
    }

    private func retryLater(at date: Date) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow + 2)))
            guard !Task.isCancelled else { return }
            self?.error = nil
            self?.kick()
        }
    }

    func kick() {
        guard !running, !disabled, !paused else { return }
        running = true
        Task { await loop() }
    }

    private func loop() async {
        // keep going for a while if the app goes to the background after End
        let bg = UIApplication.shared.beginBackgroundTask(withName: "transcribe")
        defer {
            running = false
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
        }
        while !queue.isEmpty && !paused {
            // the class being recorded goes first, then older pieces in order
            let live = RecordingSession.shared.lecture?.id
            queue.sort { a, b in
                if (a.lecture == live) != (b.lecture == live) { return a.lecture == live }
                return (a.lecture, a.n) < (b.lecture, b.n)
            }
            let width = GroqEngine.usable || CloudflareEngine.usable ? onlineWidth : 1
            var batch: [Job] = []
            while batch.count < width, !queue.isEmpty { batch.append(queue.removeFirst()) }
            active.formUnion(batch)
            let failed: [Job] = await withTaskGroup(of: (Job, Bool).self) { g in
                for job in batch { g.addTask { (job, await self.run(job)) } }
                var out: [Job] = []
                for await (job, ok) in g {
                    active.remove(job)
                    if !ok { out.append(job) }
                }
                return out
            }
            if !failed.isEmpty {
                // model missing or failed to load: keep the pieces for later
                queue.insert(contentsOf: failed.sorted { ($0.lecture, $0.n) < ($1.lecture, $1.n) }, at: 0)
                return
            }
        }
    }

    private func lecture(_ id: String) -> Lecture? {
        guard let context else { return nil }
        var d = FetchDescriptor<Lecture>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func run(_ job: Job) async -> Bool {
        let files = LectureFiles(id: job.lecture)
        let wav = files.pieceURL(job.n)
        if gone.contains(job.lecture) { return true }
        guard let samples = Wav.read(wav) else {
            mark(job, lines: [], files: files)
            return true
        }
        let pieceT0 = files.loadPieces().first { $0.n == job.n }?.t0 ?? 0
        // nothing but silence (a break, the phone in a bag): no need to send it anywhere
        // (a low bar: a professor far from the phone is quiet but still speech)
        if !WhisperEngine.loud(samples, over: 0.003) {
            Log.add("piece \(job.n) of \(job.lecture): silent, skipped")
            mark(job, lines: [], files: files)
            return true
        }
        // the subject's word list helps Groq spell names and terms the way the student writes them
        let words = lecture(job.lecture)?.subject?.words ?? []
        let hint = words.isEmpty ? nil : String(words.joined(separator: ", ").prefix(600))
        // online: Groq, then Cloudflare once Groq's limit is reached; anything wrong and the phone does it instead
        var slow = false
        // "Transcribe on iPhone" holds for ten minutes, then online is tried again
        if slowChoice == .iPhone && Date().timeIntervalSince(choiceAt) > 600 { slowChoice = nil; slowFailures = 0 }
        let online = slowChoice != .iPhone
        for (name, usable) in [("Groq", GroqEngine.usable), ("Cloudflare", CloudflareEngine.usable)] where usable && online {
            let begin = Date()
            do {
                var segs: [Segment]
                if name == "Groq" {
                    segs = try await GroqEngine.transcribe(wav: wav, language: Tuning.language, prompt: hint)
                    // a hint can make Whisper drop Taglish speech: if it came back empty, ask again without one
                    if segs.isEmpty && hint != nil {
                        segs = try await GroqEngine.transcribe(wav: wav, language: Tuning.language)
                    }
                } else {
                    segs = try await CloudflareEngine.transcribe(wav: wav, language: Tuning.language)
                }
                let secs = Date().timeIntervalSince(begin)
                lastSeconds = secs
                lastSpeed = (Double(samples.count) / Recorder.rate) / max(secs, 0.01)
                lastEngine = name
                let lines = segs.enumerated().map { i, s in
                    Line(id: "\(job.n)-\(i)", t: pieceT0 + s.start, e: pieceT0 + s.end, text: s.text)
                }
                Log.add("piece \(job.n) of \(job.lecture) (\(name)): \(lines.count) lines, \(String(format: "%.1f", secs))s")
                mark(job, lines: lines, files: files)
                error = nil
                slowFailures = 0
                if slowChoice == .wait { slowChoice = nil }
                return true
            } catch {
                Log.add("\(name) failed for piece \(job.n): \(error.localizedDescription)")
                if Self.isSlow(error) { slow = true }
            }
        }
        if slow {
            slowFailures += 1
            // a poor connection: ask once before handing it to the iPhone (only worth asking with the model there)
            if slowChoice == nil && slowFailures >= 2 && ModelStore.shared.isReady { askSlow = true }
            if slowChoice != .iPhone {
                error = ModelStore.shared.isReady ? "The connection is slow." : "Waiting for a better connection."
                retryLater(at: .now.addingTimeInterval(30))
                return false
            }
        }
        // the iPhone does one piece at a time; others wait their turn here
        while deviceBusy { try? await Task.sleep(for: .milliseconds(200)) }
        deviceBusy = true
        defer { deviceBusy = false }
        let store = ModelStore.shared
        guard let folder = store.folder else {
            if let w = Self.onlineAgain {
                // Groq's hourly limit: the pieces wait on the phone and carry on by themselves when it lifts
                error = "Online limit reached. Continues at \(w.formatted(date: .omitted, time: .shortened)), or download the model to continue now."
                retryLater(at: w)
            } else {
                error = "Transcription model not downloaded"
            }
            return false
        }
        do {
            try await WhisperEngine.shared.load(model: store.model, folder: folder)
        } catch {
            self.error = "Couldn't load the model: \(error.localizedDescription)"
            Log.add("load failed: \(error)")
            return false
        }
        let l = lecture(job.lecture)
        let pieces = files.loadPieces()
        let t0 = pieces.first { $0.n == job.n }?.t0 ?? 0
        let tail = pieces.filter { $0.n < job.n }.flatMap(\.lines).suffix(4).map(\.text).joined(separator: " ")
        var prompt = ""
        if !words.isEmpty { prompt += (l?.subject?.name ?? "") + ". " + words.joined(separator: ", ") + ". " }
        prompt += tail.isEmpty ? "Sige class, so ang topic natin today is" : String(tail.suffix(300))

        let begin = Date()
        do {
            let segs = try await WhisperEngine.shared.transcribe(samples, prompt: prompt, language: Tuning.language)
            let secs = Date().timeIntervalSince(begin)
            lastSeconds = secs
            lastSpeed = (Double(samples.count) / Recorder.rate) / max(secs, 0.01)
            lastEngine = "iPhone"
            let lines = segs.enumerated().map { i, s in
                Line(id: "\(job.n)-\(i)", t: t0 + s.start, e: t0 + s.end, text: s.text)
            }
            Log.add("piece \(job.n) of \(job.lecture): \(lines.count) lines, \(String(format: "%.1f", secs))s, \(String(format: "%.1fx", lastSpeed))")
            mark(job, lines: lines, files: files)
            error = nil
            return true
        } catch {
            Log.add("piece \(job.n) failed: \(error)")
            self.error = error.localizedDescription
            let tries = failures[job, default: 0] + 1
            failures[job] = tries
            if tries < 3 {
                queue.append(job)  // try again after the others
            } else {
                // give up for now, but keep the audio so Transcribe Again or a later launch can retry
                mark(job, lines: [], files: files, keepAudio: true)
            }
            return true
        }
    }

    private func mark(_ job: Job, lines: [Line], files: LectureFiles, keepAudio: Bool = false) {
        // deleted meanwhile: writing now would bring its folder back
        if gone.contains(job.lecture) || (context != nil && lecture(job.lecture) == nil) { return }
        var pieces = files.loadPieces()
        if let i = pieces.firstIndex(where: { $0.n == job.n }) {
            pieces[i].lines = lines
            pieces[i].done = true
        }
        files.savePieces(pieces)
        // while recording, the piece's audio stays until the full recording is safely closed at End
        let recording = lecture(job.lecture)?.state == .recording
        if !Tuning.keepPieces && !keepAudio && !recording { try? FileManager.default.removeItem(at: files.pieceURL(job.n)) }
        if let l = lecture(job.lecture) {
            l.piecesDone = pieces.filter(\.done).count
            // done when nothing of this class is waiting or still being transcribed alongside this piece
            let others = active.contains { $0 != job && $0.lecture == job.lecture }
            if l.state == .transcribing && !others && !queue.contains(where: { $0.lecture == job.lecture }) {
                l.state = .done
                if !NotesLink.isLinked { Notify.transcriptReady(l) }
            }
            try? context?.save()
        }
        revision[job.lecture, default: 0] += 1
        RecordingSession.shared.pieceDone(job.lecture, lines: lines)
        NotesSync.shared.kick(job.lecture)
    }

    /// Dev mode: transcribe a whole class again from its audio with the current settings.
    func rerun(_ l: Lecture) async {
        let files = LectureFiles(id: l.id)
        guard let samples = AudioDecode.samples16k(files.audio) else { return }
        var chunker = Chunker(settings: .init(minPiece: Tuning.minPiece, maxPiece: Tuning.maxPiece), n: 0, t: 0)
        var outs: [Chunker.Out] = []
        let step = 16000
        var i = 0
        while i < samples.count {
            outs += chunker.add(Array(samples[i..<min(i + step, samples.count)]))
            i += step
        }
        if let last = chunker.flush() { outs.append(last) }
        var pieces: [Piece] = []
        for o in outs {
            try? Wav.write(o.samples, to: files.pieceURL(o.n))
            pieces.append(Piece(n: o.n, t0: o.t0, dur: Double(o.samples.count) / Recorder.rate, lines: [], done: false))
        }
        files.savePieces(pieces)
        l.pieces = pieces.count
        l.piecesDone = 0
        l.state = .transcribing
        try? context?.save()
        revision[l.id, default: 0] += 1
        for p in pieces { enqueue(l.id, p.n) }
    }
}
