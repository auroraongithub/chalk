import AVFoundation
import MediaPlayer
import SwiftUI

/// A spoken recap of a class: a script written on the notes server (a two-voice conversation, or one narrator
/// explaining it), read aloud by the iPhone's own voices. Cloud voices can replace the reading later.
struct RecapScript: Codable, Hashable {
    struct Line: Codable, Hashable { var voice: String; var text: String }
    enum Style: String, Codable, CaseIterable { case conversation, explainer
        var title: String { self == .conversation ? "Conversation" : "Explainer" }
        var icon: String { self == .conversation ? "person.2" : "person.wave.2" }
    }
    var title: String
    var style: Style
    var lines: [Line]

    var words: Int { lines.reduce(0) { $0 + $1.text.split(separator: " ").count } }

    static func url(_ lectureID: String, _ style: Style) -> URL {
        LectureFiles(id: lectureID).dir.appending(path: "recap-\(style.rawValue).json")
    }

    static func load(_ lectureID: String, _ style: Style) -> RecapScript? {
        guard let d = try? Data(contentsOf: url(lectureID, style)) else { return nil }
        return try? JSONDecoder().decode(RecapScript.self, from: d)
    }

    func save(_ lectureID: String) {
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url(lectureID, style)) }
    }

    static func make(_ l: Lecture, _ style: Style) async throws -> RecapScript {
        let r = try await NotesSync.shared.tool("recap", ids: [l.id], subject: l.subject?.name ?? "", ["style": style.rawValue])
        let lines = (r["lines"] as? [[String: Any]] ?? []).compactMap { o -> Line? in
            guard let t = o["text"] as? String, !t.isEmpty else { return nil }
            return Line(voice: o["voice"] as? String == "B" ? "B" : "A", text: t)
        }
        guard !lines.isEmpty else { throw NotesError.message("Couldn't write the recap. Try again.") }
        let s = RecapScript(title: r["title"] as? String ?? l.displayTitle, style: style, lines: lines)
        s.save(l.id)
        return s
    }

    static let demo = RecapScript(title: "Normalization", style: .conversation, lines: [
        .init(voice: "A", text: "Today's class was about normalization, which is really about one idea: store each fact once."),
        .init(voice: "B", text: "Why does that matter so much?"),
        .init(voice: "A", text: "Because when the same fact sits in two places, you update one and forget the other."),
    ])
}

/// Reads a recap aloud, line by line, with two voices for a conversation. Shows on the lock screen.
@MainActor
@Observable
final class RecapPlayer: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var script: RecapScript?
    private(set) var lectureID: String?
    private(set) var index = 0
    private(set) var isPlaying = false
    var speed: Double = 1 { didSet { if isPlaying { restartLine() } } }

    private let synth = AVSpeechSynthesizer()
    private var voiceA: AVSpeechSynthesisVoice?
    private var voiceB: AVSpeechSynthesisVoice?

    override init() {
        super.init()
        synth.delegate = self
        pickVoices()
    }

    var progress: Double { script.map { Double(index) / Double(max($0.lines.count, 1)) } ?? 0 }

    /// Minutes left at about 150 words a minute.
    var remaining: Double {
        guard let s = script else { return 0 }
        let left = s.lines.dropFirst(index).reduce(0) { $0 + $1.text.split(separator: " ").count }
        return Double(left) / 150 * 60 / speed
    }

    func load(_ s: RecapScript, for lectureID: String) {
        stop()
        script = s
        self.lectureID = lectureID
        index = 0
    }

    func play() {
        guard let s = script, !RecordingSession.shared.isRecording else { return }
        if index >= s.lines.count { index = 0 }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = true
        if synth.isPaused { synth.continueSpeaking() } else { speak() }
        nowPlaying()
    }

    func pause() {
        synth.pauseSpeaking(at: .word)
        isPlaying = false
        nowPlaying()
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        isPlaying = false
    }

    func skip(_ by: Int) {
        guard let s = script else { return }
        index = max(0, min(s.lines.count - 1, index + by))
        restartLine()
    }

    private func restartLine() {
        synth.stopSpeaking(at: .immediate)
        if isPlaying { speak() }
    }

    private func speak() {
        guard let s = script, s.lines.indices.contains(index) else { isPlaying = false; return }
        let line = s.lines[index]
        let u = AVSpeechUtterance(string: line.text)
        u.voice = line.voice == "B" ? (voiceB ?? voiceA) : voiceA
        u.rate = Float(Double(AVSpeechUtteranceDefaultSpeechRate) * (0.95 + (speed - 1) * 0.6))
        u.postUtteranceDelay = s.style == .conversation ? 0.25 : 0.1
        synth.speak(u)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.isPlaying, let s = self.script else { return }
            self.index += 1
            if self.index < s.lines.count { self.speak() } else { self.isPlaying = false; self.index = 0 }
            self.nowPlaying()
        }
    }

    /// The best English voices on the iPhone: enhanced or premium ones when downloaded, two different ones.
    private func pickVoices() {
        let en = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                return (a.language == "en-US" ? 0 : 1) < (b.language == "en-US" ? 0 : 1)
            }
        voiceA = en.first ?? AVSpeechSynthesisVoice(language: "en-US")
        voiceB = en.first { $0.gender != voiceA?.gender && $0.gender != .unspecified } ?? en.dropFirst().first
    }

    private var commandsSet = false

    private func nowPlaying() {
        guard let s = script else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Recap: " + s.title,
            MPMediaItemPropertyArtist: s.style.title,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        guard !commandsSet else { return }
        commandsSet = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.play() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.skip(1) }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.skip(-1) }; return .success }
    }
}
