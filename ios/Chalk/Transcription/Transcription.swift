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
            TranscriptionService.shared.resume()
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

