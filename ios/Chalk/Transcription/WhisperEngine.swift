import Foundation
import WhisperKit

struct Segment {
    var start: Double
    var end: Double
    var text: String
}

/// Runs WhisperKit. Compute stays on the CPU and Neural Engine: iOS refuses GPU work while the phone is locked.
actor WhisperEngine {
    static let shared = WhisperEngine()
    private var kit: WhisperKit?
    private var loaded: String?

    func load(model: String, folder: URL) async throws {
        if loaded == model, kit != nil { return }
        kit = nil
        let compute = ModelComputeOptions(melCompute: .cpuOnly, audioEncoderCompute: .cpuAndNeuralEngine,
                                          textDecoderCompute: .cpuAndNeuralEngine)
        let config = WhisperKitConfig(model: model, modelFolder: folder.path, computeOptions: compute,
                                      verbose: false, logLevel: .error, prewarm: false, load: true, download: false)
        kit = try await WhisperKit(config)
        loaded = model
    }

    func unload() {
        kit = nil
        loaded = nil
    }

    func transcribe(_ samples: [Float], prompt: String, language: String?) async throws -> [Segment] {
        guard let kit else { throw NSError(domain: "chalk", code: 2, userInfo: [NSLocalizedDescriptionKey: "Model not loaded"]) }
        var opts = DecodingOptions(task: .transcribe, language: language, temperature: 0, usePrefillPrompt: true,
                                   detectLanguage: language == nil, skipSpecialTokens: true,
                                   withoutTimestamps: false, wordTimestamps: false)
        // A prompt (subject words, the text before) makes WhisperKit return empty or untimed text on Taglish
        // (checked on CI with large-v3 turbo), so it's off unless turned on in Developer settings.
        if Self.usePrompt, let tok = kit.tokenizer, !prompt.isEmpty {
            let ids = tok.encode(text: " " + prompt).filter { $0 < tok.specialTokens.specialTokenBegin }
            opts.promptTokens = Array(ids.suffix(200))
        }
        var out = try await decode(kit, samples, opts)
        // WhisperKit now and then returns nothing for a piece that clearly has speech (seen once in 4 CI runs);
        // try once more, a little less strict, before calling it silent.
        if out.isEmpty && Self.loud(samples) {
            opts.temperature = 0.2
            out = try await decode(kit, samples, opts)
        }
        return out
    }

    private func decode(_ kit: WhisperKit, _ samples: [Float], _ opts: DecodingOptions) async throws -> [Segment] {
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: opts)
        var out: [Segment] = []
        for r in results {
            for s in r.segments {
                if s.noSpeechProb > 0.7 && s.avgLogprob < -0.8 { continue }
                let text = Self.unloop(Self.clean(s.text))
                if text.isEmpty || Self.junk(text) { continue }
                if out.last?.text == text { continue }
                out.append(Segment(start: Double(s.start), end: Double(s.end), text: text))
            }
        }
        return out
    }

    /// Speech-level audio somewhere in the piece (RMS over 0.01 in any half second).
    static func loud(_ samples: [Float], over level: Float = 0.01) -> Bool {
        let w = 8000
        var i = 0
        while i < samples.count {
            let part = samples[i..<min(i + w, samples.count)]
            let rms = (part.reduce(0) { $0 + $1 * $1 } / Float(max(part.count, 1))).squareRoot()
            if rms > level { return true }
            i += w
        }
        return false
    }

    static var usePrompt: Bool { UserDefaults.standard.bool(forKey: "use-prompt") }

    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t
    }

    /// Lines Whisper is known to make up over silence or noise (from its YouTube subtitle training).
    static func junk(_ s: String) -> Bool {
        let l = s.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let bad: Set<String> = ["thank you", "thank you so much", "thank you very much", "thanks", "thanks for watching",
                                "thank you for watching", "thanks for listening", "thank you for listening", "you", "bye",
                                "bye bye", "subscribe", "please subscribe", "like and subscribe", "music", "applause",
                                "salamat", "salamat po", "salamat sa panonood", "maraming salamat", "okay", ""]
        if bad.contains(l) { return true }
        let made = ["subtitles by", "subtitled by", "amara.org", "please like and subscribe", "don't forget to subscribe",
                    "see you in the next video", "thanks for watching", "thank you for watching", "transcribed by",
                    "captions by"]
        if made.contains(where: l.contains) { return true }
        return (s.hasPrefix("[") && s.hasSuffix("]")) || (s.hasPrefix("(") && s.hasSuffix(")")) || s.allSatisfy { "♪♫ .".contains($0) }
    }

    /// Whisper sometimes gets stuck saying the same few words over and over: a run of one to four words
    /// is kept at most twice in a row.
    static func unloop(_ s: String) -> String {
        var w = s.split(separator: " ").map(String.init)
        guard w.count >= 6 else { return s }
        let before = w.count
        for size in 1...4 {
            var out: [String] = []
            for word in w {
                out.append(word)
                let n = out.count
                if n >= size * 3 {
                    let a = out[(n - size)...].map { $0.lowercased() }
                    let b = out[(n - 2 * size)..<(n - size)].map { $0.lowercased() }
                    let c = out[(n - 3 * size)..<(n - 2 * size)].map { $0.lowercased() }
                    if a == b && b == c { out.removeLast(size) }
                }
            }
            w = out
        }
        return w.count == before ? s : w.joined(separator: " ")
    }
}
