import AVFoundation
import Foundation

/// One continuous microphone capture. Everything is converted to 16 kHz mono: written to a compressed .m4a
/// (the whole class) and handed to the chunker, which cuts ~30 s pieces at quiet moments.
final class Recorder {
    static let rate: Double = 16000

    struct Settings {
        var minPiece: Double = 25
        var maxPiece: Double = 35
        var quietRatio: Float = 0.35
    }

    var onPiece: ((_ n: Int, _ t0: Double, _ samples: [Float]) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onInterrupted: ((Bool) -> Void)?

    private var engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.rate, channels: 1,
                                          interleaved: false)!
    private let queue = DispatchQueue(label: "chalk.recorder")
    private var chunker: Chunker
    private(set) var running = false
    private var observers: [NSObjectProtocol] = []

    init(settings: Settings = Settings(), startPiece: Int = 0, startTime: Double = 0) {
        chunker = Chunker(settings: settings, n: startPiece, t: startTime)
    }

    var elapsed: Double { queue.sync { chunker.total } }

    func start(writingTo url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Recorder.rate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        try installTap()
        engine.prepare()
        try engine.start()
        running = true
        observe()
    }

    private func installTap() throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0 else { throw NSError(domain: "chalk", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone"]) }
        converter = AVAudioConverter(from: inFormat, to: outFormat)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buf, _ in
            self?.handle(buf)
        }
    }

    private func handle(_ buf: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buf.format.sampleRate
        let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard err == nil, out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        queue.async { [weak self] in
            guard let self else { return }
            try? self.file?.write(from: out)
            var sum: Float = 0
            for s in samples { sum += s * s }
            let rms = (sum / Float(max(samples.count, 1))).squareRoot()
            self.onLevel?(rms)
            for p in self.chunker.add(samples) {
                self.onPiece?(p.n, p.t0, p.samples)
            }
        }
    }

    /// Stops, closes the audio file, and returns the last piece for the caller to handle right away.
    func stop() -> Chunker.Out? {
        guard running else { return nil }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let last = queue.sync {
            let p = chunker.flush()
            file = nil
            return p
        }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return last
    }

    /// Restarts capture if it stopped (after an interruption, a route change or a media reset). Returns false if it can't.
    @discardableResult
    func ensureRunning() -> Bool {
        guard running else { return false }
        if engine.isRunning { return true }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try installTap()
            engine.prepare()
            try engine.start()
            onInterrupted?(false)
            Log.add("capture restarted")
            return true
        } catch {
            Log.add("capture restart failed: \(error.localizedDescription)")
            onInterrupted?(true)
            return false
        }
    }

    private func observe() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) {
            [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.onInterrupted?(true)
            } else {
                self.ensureRunning()
            }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) {
            [weak self] _ in
            // a headset was plugged in or the route changed: restart on the new input
            guard let self, self.running else { return }
            self.engine.stop()
            self.ensureRunning()
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) {
            [weak self] _ in
            // the audio system restarted: the old engine is gone, build a new one
            guard let self, self.running else { return }
            Log.add("media services reset")
            self.engine = AVAudioEngine()
            try? AVAudioSession.sharedInstance().setCategory(.record, mode: .default)
            self.ensureRunning()
        })
    }
}

/// Cuts the stream into pieces: at least `minPiece` seconds, at a quiet moment, never more than `maxPiece`.
struct Chunker {
    struct Out {
        var n: Int
        var t0: Double
        var samples: [Float]
    }

    let settings: Recorder.Settings
    var n: Int
    var t0: Double
    var buf: [Float] = []
    var total: Double
    private var avg: Float = 0
    private var recent: [Float] = []

    init(settings: Recorder.Settings, n: Int, t: Double) {
        self.settings = settings
        self.n = n
        self.t0 = t
        self.total = t
    }

    mutating func add(_ s: [Float]) -> [Out] {
        buf.append(contentsOf: s)
        total += Double(s.count) / Recorder.rate
        var sum: Float = 0
        for x in s { sum += x * x }
        let rms = (sum / Float(max(s.count, 1))).squareRoot()
        avg = avg == 0 ? rms : avg * 0.995 + rms * 0.005
        recent.append(rms)
        if recent.count > 3 { recent.removeFirst() }
        let len = Double(buf.count) / Recorder.rate
        let quiet = (recent.reduce(0, +) / Float(recent.count)) < max(0.003, avg * settings.quietRatio)
        if len >= settings.maxPiece || (len >= settings.minPiece && quiet) {
            return [cut()]
        }
        return []
    }

    mutating func flush() -> Out? {
        buf.count > Int(Recorder.rate * 0.5) ? cut() : nil
    }

    private mutating func cut() -> Out {
        let o = Out(n: n, t0: t0, samples: buf)
        t0 += Double(buf.count) / Recorder.rate
        n += 1
        buf = []
        return o
    }
}

enum Wav {
    /// 16-bit mono wav at 16 kHz.
    static func write(_ samples: [Float], to url: URL) throws {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = UInt32(samples.count * 2)
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes)
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(Recorder.rate)); u32(UInt32(Recorder.rate) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        var pcm = [Int16](repeating: 0, count: samples.count)
        for i in samples.indices { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767) }
        pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        try d.write(to: url, options: .atomic)
    }

    static func read(_ url: URL) -> [Float]? {
        guard let d = try? Data(contentsOf: url), d.count > 44 else { return nil }
        let n = (d.count - 44) / 2
        var out = [Float](repeating: 0, count: n)
        d.withUnsafeBytes { raw in
            let p = raw.baseAddress!.advanced(by: 44).assumingMemoryBound(to: Int16.self)
            for i in 0..<n { out[i] = Float(Int16(littleEndian: p[i])) / 32767 }
        }
        return out
    }
}
