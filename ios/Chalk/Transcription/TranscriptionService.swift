import Foundation
import Observation
import SwiftData
import UIKit

/// Transcribes pieces one at a time, in order, for any class (live, or catching up afterwards).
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
    private(set) var working: Job?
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

    func enqueue(_ lecture: String, _ n: Int) {
        let j = Job(lecture: lecture, n: n)
        if !queue.contains(j) && working != j { queue.append(j) }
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

    func pending(_ lecture: String) -> Int {
        queue.filter { $0.lecture == lecture }.count + (working?.lecture == lecture ? 1 : 0)
    }

    func kick() {
        guard !running, !disabled else { return }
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
        while !queue.isEmpty {
            // the class being recorded goes first, then older pieces in order
            let live = RecordingSession.shared.lecture?.id
            queue.sort { a, b in
                if (a.lecture == live) != (b.lecture == live) { return a.lecture == live }
                return (a.lecture, a.n) < (b.lecture, b.n)
            }
            let job = queue.removeFirst()
            working = job
            let ok = await run(job)
            working = nil
            if !ok {
                // model missing or failed to load: keep the piece for later
                queue.insert(job, at: 0)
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
        guard let samples = Wav.read(wav) else {
            mark(job, lines: [], files: files)
            return true
        }
        let store = ModelStore.shared
        guard let folder = store.folder else {
            error = "Transcription model not downloaded"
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
        let words = (l?.subject?.words ?? []).joined(separator: ", ")
        var prompt = ""
        if !words.isEmpty { prompt += (l?.subject?.name ?? "") + ". " + words + ". " }
        prompt += tail.isEmpty ? "Sige class, so ang topic natin today is" : String(tail.suffix(300))

        let begin = Date()
        do {
            let segs = try await WhisperEngine.shared.transcribe(samples, prompt: prompt, language: Tuning.language)
            let secs = Date().timeIntervalSince(begin)
            lastSeconds = secs
            lastSpeed = (Double(samples.count) / Recorder.rate) / max(secs, 0.01)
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
            // this job is still `working`, so look only at what's left in the queue
            if l.state == .transcribing && !queue.contains(where: { $0.lecture == job.lecture }) {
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
