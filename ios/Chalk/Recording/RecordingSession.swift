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
    private var lastLevelUI: Date = .distantPast

    private(set) var demoMode = false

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

    func start(_ l: Lecture) throws {
        guard recorder == nil else { return }
        let files = LectureFiles(id: l.id)
        let rec = Recorder(settings: .init(minPiece: Tuning.minPiece, maxPiece: Tuning.maxPiece))
        rec.onPiece = { [weak self] n, t0, samples in
            // recorder queue: write the piece, then hand it over
            try? Wav.write(samples, to: files.pieceURL(n))
            Task { @MainActor in self?.newPiece(l.id, n: n, t0: t0, dur: Double(samples.count) / Recorder.rate) }
        }
        rec.onLevel = { [weak self] rms in
            Task { @MainActor in self?.gotLevel(rms) }
        }
        rec.onInterrupted = { [weak self] on in
            Task { @MainActor in self?.interrupted = on }
        }
        try rec.start(writingTo: files.audio)
        recorder = rec
        lecture = l
        lines = []
        started = l.started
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
        if let l = lecture, l.id == id {
            l.pieces = max(l.pieces, n + 1)
            l.duration = max(l.duration, t0 + dur)
            try? context?.save()
        }
        TranscriptionService.shared.enqueue(id, n)
    }

    func pieceDone(_ id: String, lines new: [Line]) {
        guard lecture?.id == id, !new.isEmpty else { return }
        lines.append(contentsOf: new)
        updateActivity()
    }

    private func gotLevel(_ rms: Float) {
        levelAvg = levelAvg * 0.9 + rms * 0.1
        if rms > 0.02 { lastVoice = .now; askedOver = false }
        if Date().timeIntervalSince(lastLevelUI) > 0.1 {
            level = min(1, rms * 8)
            lastLevelUI = .now
        }
    }

    func mark() {
        guard let l = lecture else { return }
        let t = Date().timeIntervalSince(l.started)
        l.marks.append((t * 10).rounded() / 10)
        try? context?.save()
        updateActivity()
    }

    private func checkSilence() {
        guard isRecording else { return }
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
        rec.stop()
        recorder = nil
        silenceTimer?.invalidate()
        silenceTimer = nil
        MarkCenter.shared.handler = nil
        if let trimTo { l.duration = min(l.duration, max(0, trimTo.timeIntervalSince(l.started))) }
        l.state = TranscriptionService.shared.pending(l.id) > 0 ? .transcribing : .done
        try? context?.save()
        endActivity()
        NotesSync.shared.kick(l.id)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["class-over"])
        Log.add("ended \(l.id), \(l.pieces) pieces")
        lecture = nil
        lines = []
    }

    // MARK: Live Activity

    private func startActivity(_ l: Lecture) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = LectureActivityAttributes(subject: l.subject?.name ?? "Class")
        let state = LectureActivityAttributes.ContentState(started: l.started, lastLine: "", marks: 0, paused: false)
        activity = try? Activity.request(attributes: attrs, content: .init(state: state, staleDate: nil))
    }

    private func updateActivity() {
        guard let activity, let l = lecture else { return }
        let state = LectureActivityAttributes.ContentState(started: l.started, lastLine: lines.last?.text ?? "",
                                                           marks: l.marks.count, paused: interrupted)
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
