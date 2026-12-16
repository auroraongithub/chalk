import ActivityKit
import AVFoundation
import Foundation

/// Puts things right after the app was closed mid-class (crash, force quit, the system needing memory).
@MainActor
enum Recovery {
    /// A class still marked as recording that isn't: count its pieces, repair its audio, let transcription finish.
    static func recover(_ l: Lecture) {
        let files = LectureFiles(id: l.id)
        let pieces = files.loadPieces()
        l.pieces = max(l.pieces, (pieces.map(\.n).max() ?? -1) + 1)
        l.duration = max(l.duration, pieces.map { $0.t0 + $0.dur }.max() ?? 0)
        if FileManager.default.fileExists(atPath: files.audioMore.path) {
            // died while continuing the class: finish the added part from its pieces if needed, then join it on
            if !playable(files.audioMore) {
                let from = AudioJoin.duration(files.audio)
                rebuildAudio(files, pieces: pieces.filter { $0.t0 >= from - 0.5 }, to: files.audioMore)
            }
            AudioJoin.appendSync(files.audioMore, to: files.audio)
        }
        if !playable(files.audio) {
            rebuildAudio(files, pieces: pieces)
        }
        if !Tuning.keepPieces, playable(files.audio) {
            for p in pieces where p.done { try? FileManager.default.removeItem(at: files.pieceURL(p.n)) }
        }
        l.state = pieces.contains { !$0.done } ? .transcribing : .done
        Log.add("recovered \(l.id): \(l.pieces) pieces, audio \(playable(files.audio) ? "ok" : "missing")")
    }

    static func playable(_ url: URL) -> Bool {
        guard let f = try? AVAudioFile(forReading: url) else { return false }
        return f.length > 0
    }

    /// The full recording is only finished at End; if the app died first, join the piece files instead.
    static func rebuildAudio(_ files: LectureFiles, pieces: [Piece], to target: URL? = nil) {
        let dest = target ?? files.audio
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Recorder.rate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
        ]
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.rate, channels: 1, interleaved: false)!
        try? FileManager.default.removeItem(at: dest)
        do {
            let out = try AVAudioFile(forWriting: dest, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            for p in pieces.sorted(by: { $0.n < $1.n }) {
                guard let s = Wav.read(files.pieceURL(p.n)), !s.isEmpty,
                      let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(s.count)) else { continue }
                buf.frameLength = AVAudioFrameCount(s.count)
                s.withUnsafeBufferPointer { src in buf.floatChannelData![0].update(from: src.baseAddress!, count: s.count) }
                try out.write(from: buf)
            }
        } catch {
            Log.add("rebuild audio failed: \(error.localizedDescription)")
        }
    }

    /// Live Activities left from a class that isn't being recorded.
    static func endStaleActivities() {
        guard !RecordingSession.shared.isRecording else { return }
        for a in Activity<LectureActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
