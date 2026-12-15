import CoreML
import Foundation
import Observation
import WhisperKit

/// Which transcription model is used, downloading it, and loading it.
@MainActor
@Observable
final class ModelStore {
    static let shared = ModelStore()
    static let defaultModel = "openai_whisper-large-v3-v20240930_turbo"

    enum Phase: Equatable {
        case missing, downloading(Double), ready, failed(String)
    }

    var model: String {
        didSet { UserDefaults.standard.set(model, forKey: "model"); refresh() }
    }
    var phase: Phase = .missing
    var available: [String] = []

    private init() {
        model = UserDefaults.standard.string(forKey: "model") ?? Self.defaultModel
        refresh()
    }

    var base: URL {
        let u = URL.documentsDirectory.appending(path: "models", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func folder(for model: String) -> URL? {
        guard let p = UserDefaults.standard.string(forKey: "model-folder-" + model) else { return nil }
        // stored relative to Documents: the app container path changes between installs
        let u = URL.documentsDirectory.appending(path: p)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    var folder: URL? { folder(for: model) }

    func refresh() {
        if case .downloading = phase { return }
        phase = folder != nil ? .ready : .missing
    }

    var isReady: Bool { phase == .ready }

    func download() async {
        if case .downloading = phase { return }
        phase = .downloading(0)
        let name = model
        do {
            let url = try await WhisperKit.download(variant: name, downloadBase: base) { p in
                Task { @MainActor in
                    if case .downloading = ModelStore.shared.phase {
                        ModelStore.shared.phase = .downloading(p.fractionCompleted)
                    }
                }
            }
            let rel = url.path.replacingOccurrences(of: URL.documentsDirectory.path + "/", with: "")
            UserDefaults.standard.set(rel, forKey: "model-folder-" + name)
            phase = .ready
            Log.add("model downloaded: \(name)")
        } catch {
            phase = .failed(error.localizedDescription)
            Log.add("model download failed: \(error)")
        }
    }

    func loadAvailable() async {
        let all = (try? await WhisperKit.fetchAvailableModels()) ?? []
        // multilingual only: the lectures mix Tagalog and English
        available = all.filter { !$0.contains(".en") && !$0.contains("distil") }.sorted()
    }

    func deleteModel(_ name: String) {
        if let f = folder(for: name) { try? FileManager.default.removeItem(at: f) }
        UserDefaults.standard.removeObject(forKey: "model-folder-" + name)
        refresh()
    }

    var downloaded: [String] {
        UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix("model-folder-") }
            .map { String($0.dropFirst("model-folder-".count)) }
            .filter { folder(for: $0) != nil }
            .sorted()
    }
}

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
        if let tok = kit.tokenizer, !prompt.isEmpty {
            let ids = tok.encode(text: " " + prompt).filter { $0 < tok.specialTokens.specialTokenBegin }
            opts.promptTokens = Array(ids.suffix(200))
        }
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: opts)
        var out: [Segment] = []
        for r in results {
            for s in r.segments {
                if s.noSpeechProb > 0.7 && s.avgLogprob < -0.8 { continue }
                let text = Self.clean(s.text)
                if text.isEmpty || Self.junk(text) { continue }
                if out.last?.text == text { continue }
                out.append(Segment(start: Double(s.start), end: Double(s.end), text: text))
            }
        }
        return out
    }

    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t
    }

    static func junk(_ s: String) -> Bool {
        let l = s.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let bad = ["thank you", "thanks for watching", "you", "subscribe", "please subscribe", "music", ""]
        return bad.contains(l) || (s.hasPrefix("[") && s.hasSuffix("]")) || (s.hasPrefix("(") && s.hasSuffix(")"))
    }
}
