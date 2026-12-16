import AVFoundation
import XCTest
@testable import Chalk

final class ChunkerTests: XCTestCase {
    private func tone(_ sec: Double, amp: Float) -> [Float] {
        (0..<Int(sec * Recorder.rate)).map { i in amp * sin(Float(i) / 16000 * 2 * .pi * 220) }
    }

    func testCutsAtQuietMomentAfterMinimum() {
        var c = Chunker(settings: .init(minPiece: 5, maxPiece: 10), n: 0, t: 0)
        var outs: [Chunker.Out] = []
        // 6 s of speech, then silence: the cut lands in the silence, not at the 10 s maximum
        for chunk in stride(from: 0, to: 6.0, by: 0.25) { _ = chunk; outs += c.add(tone(0.25, amp: 0.3)) }
        XCTAssertTrue(outs.isEmpty)
        for _ in 0..<8 { outs += c.add(tone(0.25, amp: 0)) }
        XCTAssertEqual(outs.count, 1)
        let len = Double(outs[0].samples.count) / Recorder.rate
        XCTAssertGreaterThanOrEqual(len, 6)
        XCTAssertLessThan(len, 8.5)
        XCTAssertEqual(outs[0].n, 0)
        XCTAssertEqual(outs[0].t0, 0)
    }

    func testNeverLongerThanMaximumAndNoGaps() {
        var c = Chunker(settings: .init(minPiece: 5, maxPiece: 10), n: 0, t: 0)
        var outs: [Chunker.Out] = []
        for _ in 0..<(4 * 35) { outs += c.add(tone(0.25, amp: 0.3)) }
        if let last = c.flush() { outs.append(last) }
        XCTAssertGreaterThanOrEqual(outs.count, 3)
        var t = 0.0
        var total = 0
        for (i, o) in outs.enumerated() {
            XCTAssertEqual(o.n, i)
            XCTAssertEqual(o.t0, t, accuracy: 0.001)
            let len = Double(o.samples.count) / Recorder.rate
            XCTAssertLessThanOrEqual(len, 10.25)
            t += len
            total += o.samples.count
        }
        XCTAssertEqual(total, Int(35 * Recorder.rate))
    }

    func testWavRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "t.wav")
        let s = tone(1, amp: 0.5)
        try Wav.write(s, to: url)
        let back = try XCTUnwrap(Wav.read(url))
        XCTAssertEqual(back.count, s.count)
        XCTAssertEqual(back[100], s[100], accuracy: 0.001)
    }
}

final class TranscriptTests: XCTestCase {
    func testReplaceAndDelete() {
        var p = [Piece(n: 0, t0: 0, dur: 30, lines: [Line(id: "0-0", t: 1, e: 4, text: "first normal form"),
                                                     Line(id: "0-1", t: 5, e: 8, text: "uhm")], done: true)]
        Transcript.replace(&p, lineID: "0-0", text: " First normal form (1NF) ")
        XCTAssertEqual(p[0].lines[0].text, "First normal form (1NF)")
        XCTAssertTrue(p[0].lines[0].edited)
        Transcript.replace(&p, lineID: "0-1", text: "  ")
        XCTAssertEqual(p[0].lines.count, 1)
    }

    func testNewWords() {
        XCTAssertEqual(Transcript.newWords(from: "si ser dela crus", to: "si Sir Dela Cruz"), ["Sir", "Cruz"])
        XCTAssertEqual(Transcript.newWords(from: "same", to: "same"), [])
    }

    func testClock() {
        XCTAssertEqual(75.0.clock, "1:15")
        XCTAssertEqual(3725.0.clock, "1:02:05")
    }

    func testJunkFilter() {
        XCTAssertTrue(WhisperEngine.junk("Thank you."))
        XCTAssertTrue(WhisperEngine.junk("[Music]"))
        XCTAssertFalse(WhisperEngine.junk("Thank you for the question, so ang sagot is"))
        XCTAssertTrue(WhisperEngine.junk("Subtitles by the Amara.org community"))
        XCTAssertTrue(WhisperEngine.junk("Salamat sa panonood!"))
        XCTAssertEqual(WhisperEngine.unloop("so the the the the the answer is yes okay"), "so the the answer is yes okay")
        XCTAssertEqual(WhisperEngine.unloop("ito na nga ito na nga ito na nga ito na nga"), "ito na nga ito na nga")
        XCTAssertEqual(WhisperEngine.unloop("ano ano yung tanong ninyo kanina"), "ano ano yung tanong ninyo kanina")
        XCTAssertEqual(WhisperEngine.clean("<|startoftranscript|> hello <|en|>"), "hello")
    }

    func testGroqResponse() throws {
        let json = """
        {"text":"x","segments":[
          {"start":0.0,"end":2.5,"text":" Okay good morning class.","no_speech_prob":0.01,"avg_logprob":-0.2},
          {"start":2.5,"end":4.0,"text":" Thank you.","no_speech_prob":0.1,"avg_logprob":-0.3},
          {"start":4.0,"end":6.0,"text":" hmm","no_speech_prob":0.9,"avg_logprob":-1.2},
          {"start":6.0,"end":9.0,"text":" Today naman, normalization.","no_speech_prob":0.02,"avg_logprob":-0.25}]}
        """
        let segs = try GroqEngine.parse(Data(json.utf8))
        XCTAssertEqual(segs.map(\.text), ["Okay good morning class.", "Today naman, normalization."])
        XCTAssertEqual(segs[1].start, 6.0)
    }

    func testJoinAddedRecording() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "join-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000.0,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000]
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        func write(_ url: URL, seconds: Int) throws {
            var f: AVAudioFile? = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(16000 * seconds))!
            buf.frameLength = buf.frameCapacity
            for i in 0..<Int(buf.frameLength) { buf.floatChannelData![0][i] = sin(Float(i) * 0.05) * 0.3 }
            try f?.write(from: buf)
            f = nil
        }
        let main = dir.appending(path: "audio.m4a"), more = dir.appending(path: "audio-more.m4a")
        try write(main, seconds: 3)
        try write(more, seconds: 2)
        AudioJoin.appendSync(more, to: main)
        XCTAssertEqual(AudioJoin.duration(main), 5, accuracy: 0.3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: more.path))
    }

    func testLoudOnlyWithSpeechLevelAudio() {
        XCTAssertFalse(WhisperEngine.loud([Float](repeating: 0.001, count: 16000 * 30)))
        var s = [Float](repeating: 0, count: 16000 * 30)
        for i in 100_000..<104_000 { s[i] = sin(Float(i) * 0.1) * 0.2 }
        XCTAssertTrue(WhisperEngine.loud(s))
    }
}
