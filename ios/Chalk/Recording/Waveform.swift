import AVFoundation
import SwiftUI

/// The shape of a class's recording: how loud each stretch was, in a fixed number of bins.
/// Worked out once from audio.m4a and kept next to it (waveform.json), redone when the audio changes.
@MainActor
enum Waveform {
    static let bins = 120
    private static var memo: [String: Saved] = [:]

    private struct Saved: Codable { var size: Int; var peaks: [Float] }

    /// The peaks of a class, or nil while there's no finished audio to read.
    static func peaks(_ id: String) async -> [Float]? {
        let files = LectureFiles(id: id)
        let size = (try? FileManager.default.attributesOfItem(atPath: files.audio.path)[.size] as? Int) ?? 0
        if let m = memo[id], m.size == size { return m.peaks }
        if Demo.isOn, size == 0 {
            let p = sample(id)
            memo[id] = Saved(size: 0, peaks: p)
            return p
        }
        guard size > 0 else { return nil }
        let url = files.dir.appending(path: "waveform.json")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: d), s.size == size {
            memo[id] = s
            return s.peaks
        }
        let audio = files.audio
        guard let p = await Task.detached(priority: .utility, operation: { read(audio) }).value else { return nil }
        memo[id] = Saved(size: size, peaks: p)
        if let d = try? JSONEncoder().encode(Saved(size: size, peaks: p)) { try? d.write(to: url) }
        return p
    }

    /// Fewer bars for a small drawing: each keeps the loudest of the bins it covers.
    nonisolated static func resample(_ p: [Float], _ n: Int) -> [Float] {
        guard !p.isEmpty, n > 0 else { return [] }
        return (0..<n).map { i in
            let a = i * p.count / n, b = max(a + 1, (i + 1) * p.count / n)
            return p[a..<min(b, p.count)].max() ?? 0
        }
    }

    /// Reads the file once, in chunks, and keeps the loudness of each bin.
    nonisolated private static func read(_ url: URL) -> [Float]? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        let total = f.length, per = max(1, total / AVAudioFramePosition(bins))
        guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65_536) else { return nil }
        var sums = [Double](repeating: 0, count: bins), counts = [Int](repeating: 0, count: bins)
        var pos: AVAudioFramePosition = 0
        while pos < total {
            do { try f.read(into: buf) } catch { break }
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let ch = buf.floatChannelData?[0] else { break }
            // every 8th sample is plenty for a loudness shape
            var i = 0
            while i < n {
                let bin = min(bins - 1, Int((pos + AVAudioFramePosition(i)) / per))
                let v = Double(ch[i])
                sums[bin] += v * v
                counts[bin] += 1
                i += 8
            }
            pos += AVAudioFramePosition(n)
        }
        let rms = zip(sums, counts).map { $1 > 0 ? Float(($0 / Double($1)).squareRoot()) : 0 }
        return shape(rms)
    }

    /// Spreads the levels over 0.12...1 so quiet stretches and talk read apart.
    nonisolated private static func shape(_ v: [Float]) -> [Float] {
        let sorted = v.sorted()
        guard let hi = sorted.last, hi > 0 else { return v.map { _ in 0.12 } }
        let lo = sorted[sorted.count / 10]
        return v.map { x in 0.12 + 0.88 * max(0, min(1, (x - lo) / max(hi - lo, 0.0001))) }
    }

    /// A made-up but steady shape for the demo classes (they have no audio).
    nonisolated static func sample(_ id: String) -> [Float] {
        var x = id.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        func rnd() -> Float { x = (x &* 6364136223846793005 &+ 1442695040888963407); return Float(x >> 40) / Float(1 << 24) }
        var env: Float = 0.6
        return (0..<bins).map { _ in
            if rnd() < 0.12 { env = rnd() < 0.15 ? 0.15 : 0.45 + rnd() * 0.55 }
            return max(0.12, min(1, env * (0.5 + rnd() * 0.7)))
        }
    }
}

/// Bars drawn from peaks. With progress, the played part is solid and a red line marks the spot.
struct WaveformView: View {
    var peaks: [Float]
    var progress: Double?
    var spacing: CGFloat = 0.45

    var body: some View {
        Canvas { ctx, size in
            let n = peaks.count
            guard n > 0 else { return }
            let step = size.width / CGFloat(n)
            let w = max(1.5, step * (1 - spacing))
            for (i, p) in peaks.enumerated() {
                let h = max(w, CGFloat(p) * size.height)
                let r = CGRect(x: CGFloat(i) * step + (step - w) / 2, y: (size.height - h) / 2, width: w, height: h)
                let played = progress.map { (Double(i) + 0.5) / Double(n) <= $0 } ?? true
                ctx.opacity = played ? 1 : 0.22
                ctx.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(.primary))
            }
            if let progress {
                ctx.opacity = 1
                let x = min(size.width - 1, max(1, CGFloat(progress) * size.width))
                ctx.fill(Path(roundedRect: CGRect(x: x - 1, y: 0, width: 2, height: size.height), cornerRadius: 1), with: .color(.red))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The small shape of one class, for lists.
struct SessionWave: View {
    let lecture: Lecture
    var bars = 14
    @State private var peaks: [Float]?

    var body: some View {
        if lecture.isGone { EmptyView() } else { wave }
    }

    private var wave: some View {
        WaveformView(peaks: Waveform.resample(peaks ?? Array(repeating: 0.12, count: bars), bars), spacing: 0.5)
            .opacity(peaks == nil ? 0.35 : 1)
            .frame(width: 40, height: 24)
            .task(id: "\(lecture.id)-\(lecture.state == .done)") {
                if lecture.state == .recording { peaks = nil; return }
                peaks = await Waveform.peaks(lecture.id)
            }
    }
}
