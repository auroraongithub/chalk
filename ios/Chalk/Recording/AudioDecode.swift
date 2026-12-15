import AVFoundation

enum AudioDecode {
    /// Whole file as 16 kHz mono floats (for re-running a class).
    static func samples16k(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.rate, channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: file.processingFormat, to: out) else { return nil }
        var result: [Float] = []
        result.reserveCapacity(Int(Double(file.length) * Recorder.rate / file.processingFormat.sampleRate))
        let inCap: AVAudioFrameCount = 32768
        var done = false
        while !done {
            guard let ob = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: inCap) else { return nil }
            var err: NSError?
            let st = conv.convert(to: ob, error: &err) { _, status in
                guard let ib = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: inCap),
                      (try? file.read(into: ib)) != nil, ib.frameLength > 0 else {
                    status.pointee = .endOfStream
                    return nil
                }
                status.pointee = .haveData
                return ib
            }
            if let ch = ob.floatChannelData?[0], ob.frameLength > 0 {
                result.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(ob.frameLength)))
            }
            if st == .endOfStream || st == .error || err != nil || ob.frameLength == 0 { done = true }
        }
        return result
    }
}
