import ActivityKit
import AVFoundation
import Foundation
import Observation
import SwiftData
import UserNotifications

/// The class being recorded right now: recorder, pieces, live lines, marks, Live Activity, silence handling.
@MainActor
@Observable
final class RecordingSession {
    static let shared = RecordingSession()

    private(set) var lecture: Lecture?
    private(set) var lines: [Line] = []
    private(set) var level: Float = 0
    private(set) var started: Date = .now
    private(set) var interrupted = false
    var context: ModelContext?

    private var recorder: Recorder?
    private var activity: Activity<LectureActivityAttributes>?
    private var lastVoice: Date = .now
    private var askedOver = false
    private var silenceTimer: Timer?
    private var levelAvg: Float = 0
    private var floor: Float = 0.003
    private var lastLevelUI: Date = .distantPast
    /// The last 16 loudness bars shown on the Lock Screen, one per 2 s, sent every few seconds.
    private var activityBars: [Double] = []
    private var barPeak: Float = 0
    private var lastBar: Date = .distantPast
    private var lastActivityUpdate: Date = .distantPast

    private(set) var demoMode = false
    /// Recording more of a class that was already ended (its audio goes to audio-more.m4a until End).
    private var continuing = false

    var isRecording: Bool { recorder != nil || demoMode }

    /// Screenshot mode: a class "recording" with lines arriving, no microphone.
    func demo(ctx: ModelContext, term: Term) {
        let l = Lecture(id: "demo-live", started: .now.addingTimeInterval(-1938), term: term)
        ctx.insert(l)
        l.marks = [1500]
        lecture = l
        started = l.started
        demoMode = true
        level = 0.45
        var t = 1700.0
        lines = Demo.transcript.prefix(7).enumerated().map { i, s in
            t += 30
            return Line(id: "d\(i)", t: t, e: t + 8, text: s)
        }
    }

    var elapsed: Double { lecture.map { Date().timeIntervalSince($0.started) } ?? 0 }

    /// `continuing`: record more of an existing class (ended by accident, or the app was closed). New pieces and
    /// times carry on after the old ones, the audio is joined on at End, and the notes are written again.
    func start(_ l: Lecture, continuing more: Bool = false) throws {
        guard recorder == nil else { return }
        let files = LectureFiles(id: l.id)
        let old = files.loadPieces()
        let firstPiece = more ? max(l.pieces, (old.map(\.n).max() ?? -1) + 1) : 0
        let fromTime = more ? max(l.duration, old.map { $0.t0 + $0.dur }.max() ?? 0, AudioJoin.duration(files.audio)) : 0
        // with Groq each piece comes back in about a second, so shorter pieces put text on screen sooner
        // (Groq counts at least 10 s per request); custom lengths from Developer settings still win
        let custom = UserDefaults.standard.object(forKey: "minPiece") != nil
        let short = (GroqEngine.usable || CloudflareEngine.usable) && !custom
        let rec = Recorder(settings: .init(minPiece: short ? 10 : Tuning.minPiece, maxPiece: short ? 15 : Tuning.maxPiece),
                           startPiece: firstPiece, startTime: fromTime)
        rec.onPiece = { [weak self] n, t0, samples in
            // recorder queue: write the piece, then hand it over
            try? Wav.write(samples, to: files.pieceURL(n))
            Task { @MainActor in self?.newPiece(l.id, n: n, t0: t0, dur: Double(samples.count) / Recorder.rate) }
        }
        rec.onLevel = { [weak self] rms in
            Task { @MainActor in self?.gotLevel(rms) }
        }
        rec.onInterrupted = { [weak self] on in
            Task { @MainActor in
                guard let self, self.interrupted != on else { return }
                self.interrupted = on
                self.updateActivity()
            }
        }
        if more { try? FileManager.default.removeItem(at: files.audioMore) }
        try rec.start(writingTo: more ? files.audioMore : files.audio)
        recorder = rec
        lecture = l
        continuing = more
        lines = more ? Array(old.flatMap(\.lines).suffix(6)) : []
        // the timer carries on from where the class stopped
        started = more ? Date().addingTimeInterval(-fromTime) : l.started
        if more {
            // send the new pieces and ask for the notes again once this part ends
            var s = files.loadSync()
            s.ended = false
            s.notified = false
            if s.phase != .none { s.phase = .none }
            files.saveSync(s)
        }
        lastVoice = .now
        askedOver = false
        l.state = .recording
        try? context?.save()
        MarkCenter.shared.handler = { [weak self] in self?.mark() }
        startActivity(l)
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkSilence() }
        }
        Log.add("recording \(l.id)")
    }

    private func newPiece(_ id: String, n: Int, t0: Double, dur: Double) {
        let files = LectureFiles(id: id)
        var pieces = files.loadPieces()
        if !pieces.contains(where: { $0.n == n }) {
            pieces.append(Piece(n: n, t0: t0, dur: dur, lines: [], done: false))
            files.savePieces(pieces)
        }
        if let l = find(id) {
            l.pieces = max(l.pieces, n + 1)
            l.duration = max(l.duration, t0 + dur)
            try? context?.save()
        }
        TranscriptionService.shared.enqueue(id, n)
    }

    private func find(_ id: String) -> Lecture? {
        if let l = lecture, l.id == id { return l }
        return try? context?.fetch(FetchDescriptor<Lecture>(predicate: #Predicate { $0.id == id })).first
    }

    func pieceDone(_ id: String, lines new: [Line]) {
        guard lecture?.id == id, !new.isEmpty else { return }
        // pieces can finish out of order when several are transcribed at once
        lines.append(contentsOf: new)
        lines.sort { $0.t < $1.t }
        updateActivity()
    }

    private func gotLevel(_ rms: Float) {
        levelAvg = levelAvg * 0.9 + rms * 0.1
        // voice is measured against the room's own noise floor, so a phone far from the speaker still counts
        floor = max(0.0005, min(floor * 1.0005, max(rms, 0.0005)))
        if rms > max(0.004, floor * 3) { lastVoice = .now; askedOver = false }
        if Date().timeIntervalSince(lastLevelUI) > 0.1 {
            level = min(1, rms * 8)
            lastLevelUI = .now
        }
        barPeak = max(barPeak, rms)
        if Date().timeIntervalSince(lastBar) > 2 {
            activityBars.append(Double(min(1, barPeak * 8)))
            if activityBars.count > 16 { activityBars.removeFirst(activityBars.count - 16) }
            barPeak = 0
            lastBar = .now
            if Date().timeIntervalSince(lastActivityUpdate) > 6 { updateActivity() }
        }
    }

    func mark() {
        guard let l = lecture else { return }
        // audio time, so marks line up with the transcript even after a call paused the recording
        let t = recorder?.elapsed ?? Date().timeIntervalSince(l.started)
        l.marks.append((t * 10).rounded() / 10)
        try? context?.save()
        updateActivity()
    }

    private func checkSilence() {
        guard isRecording else { return }
        recorder?.ensureRunning()
        let quiet = Date().timeIntervalSince(lastVoice) / 60
        if quiet >= Tuning.silenceStopMinutes {
            Log.add("stopped after \(Int(quiet)) min of silence")
            end(trimTo: lastVoice)
        } else if quiet >= Tuning.silencePromptMinutes && !askedOver {
            askedOver = true
            Notify.classOver(lecture?.subject?.name ?? "Class")
        }
    }

    func end(trimTo: Date? = nil) {
        if demoMode { demoMode = false; lecture = nil; lines = []; return }
        guard let rec = recorder, let l = lecture else { return }
        // the last piece is handled here, before the class's state is worked out
        if let p = rec.stop() {
            let files = LectureFiles(id: l.id)
            try? Wav.write(p.samples, to: files.pieceURL(p.n))
            newPiece(l.id, n: p.n, t0: p.t0, dur: Double(p.samples.count) / Recorder.rate)
        }
        recorder = nil
        if continuing {
            continuing = false
            let files = LectureFiles(id: l.id)
            AudioJoin.append(files.audioMore, to: files.audio) {}
        }
        // the full recording is closed now, so transcribed pieces' audio can go
        if !Tuning.keepPieces {
            for p in LectureFiles(id: l.id).loadPieces() where p.done {
                try? FileManager.default.removeItem(at: LectureFiles(id: l.id).pieceURL(p.n))
            }
        }
        silenceTimer?.invalidate()
        silenceTimer = nil
        MarkCenter.shared.handler = nil
        if let trimTo { l.duration = min(l.duration, max(0, l.duration - Date().timeIntervalSince(trimTo))) }
        l.state = TranscriptionService.shared.pending(l.id) > 0 ? .transcribing : .done
        try? context?.save()
        endActivity()
        NotesSync.shared.kick(l.id)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["class-over"])
        Log.add("ended \(l.id), \(l.pieces) pieces")
        BrainDump.classEnded(l)
        lecture = nil
        lines = []
    }

    // MARK: Live Activity

    private func startActivity(_ l: Lecture) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { Log.add("live activity: turned off in Settings"); return }
        let attrs = LectureActivityAttributes(subject: l.subject?.name ?? "Class")
        let state = LectureActivityAttributes.ContentState(started: started, lastLine: "", marks: 0, paused: false, bars: [])
        do {
            activity = try Activity.request(attributes: attrs, content: .init(state: state, staleDate: nil))
            Log.add("live activity: started")
        } catch {
            Log.add("live activity: \(error)")
        }
    }

    private func updateActivity() {
        guard let activity, let l = lecture else { return }
        lastActivityUpdate = .now
        let state = LectureActivityAttributes.ContentState(started: started, lastLine: lines.last?.text ?? "",
                                                           marks: l.marks.count, paused: interrupted,
                                                           bars: activityBars)
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    private func endActivity() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}

enum Notify {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func setUp(delegate: UNUserNotificationCenterDelegate) {
        let stop = UNNotificationAction(identifier: "stop", title: "Stop recording", options: [.destructive])
        let cat = UNNotificationCategory(identifier: "class-over", actions: [stop], intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([cat])
        UNUserNotificationCenter.current().delegate = delegate
    }

    static func classOver(_ subject: String) {
        let c = UNMutableNotificationContent()
        c.title = "Class over?"
        c.body = "\(subject) has been quiet for a while."
        c.categoryIdentifier = "class-over"
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "class-over", content: c, trigger: nil))
    }

    @MainActor
    static func transcriptReady(_ l: Lecture) {
        let c = UNMutableNotificationContent()
        c.title = "Transcript ready"
        c.body = "\(l.subject?.name ?? "Class") · \(l.displayTitle)"
        c.userInfo = ["lecture": l.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ready-" + l.id, content: c, trigger: nil))
    }
}
