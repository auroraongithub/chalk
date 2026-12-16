import AVFoundation
import Foundation

/// Joins a later recording onto the end of a class's audio, so playback stays one file.
enum AudioJoin {
    static func duration(_ url: URL) -> Double {
        guard let f = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(f.length) / f.processingFormat.sampleRate
    }

    /// Off the main thread; calls back on the main actor when audio.m4a holds both parts.
    static func append(_ more: URL, to main: URL, done: @escaping @MainActor () -> Void) {
        Task.detached(priority: .utility) {
            appendSync(more, to: main)
            await done()
        }
    }

    /// main + more -> main (re-encoded the same way as a recording). If main is missing, more just becomes main.
    static func appendSync(_ more: URL, to main: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: more.path) else { return }
        guard fm.fileExists(atPath: main.path), Recovery.playable(main) else {
            try? fm.removeItem(at: main)
            try? fm.moveItem(at: more, to: main)
            return
        }
        let tmp = main.deletingLastPathComponent().appending(path: "audio-joined.m4a")
        try? fm.removeItem(at: tmp)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Recorder.rate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
        ]
        do {
            var out: AVAudioFile? = try AVAudioFile(forWriting: tmp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            for src in [main, more] {
                guard let f = try? AVAudioFile(forReading: src, commonFormat: .pcmFormatFloat32, interleaved: false),
                      let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 16000 * 10) else { continue }
                while f.framePosition < f.length {
                    try f.read(into: buf)
                    if buf.frameLength == 0 { break }
                    try out?.write(from: buf)
                }
            }
            out = nil  // closes the file
            _ = try fm.replaceItemAt(main, withItemAt: tmp)
            try? fm.removeItem(at: more)
            Log.add("joined added recording onto \(main.lastPathComponent)")
        } catch {
            Log.add("join audio failed: \(error.localizedDescription)")
            try? fm.removeItem(at: tmp)
        }
    }
}
