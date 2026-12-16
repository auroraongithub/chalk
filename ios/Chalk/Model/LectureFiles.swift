import SwiftData
import Foundation

/// One transcribed line.
struct Line: Codable, Identifiable, Hashable {
    var id: String
    var t: Double
    var e: Double
    var text: String
    var edited: Bool = false
}

/// One ~30 s piece of the recording and its lines.
struct Piece: Codable, Identifiable, Hashable {
    var n: Int
    var t0: Double
    var dur: Double
    var lines: [Line]
    var done: Bool
    var id: Int { n }
}

/// Files of one class: audio.m4a, pieces/<n>.wav (until transcribed), transcript.json.
struct LectureFiles {
    let id: String

    static var root: URL {
        let u = URL.documentsDirectory.appending(path: "classes", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var dir: URL {
        let u = Self.root.appending(path: id, directoryHint: .isDirectory)
        // a deleted class's folder isn't made again by work that was still running (late saves, syncs)
        if !Self.isGone(id) { try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        return u
    }

    private nonisolated(unsafe) static var gone: Set<String> = []
    private static let lock = NSLock()
    static func isGone(_ id: String) -> Bool { lock.withLock { gone.contains(id) } }

    var audio: URL { dir.appending(path: "audio.m4a") }
    /// A recording added to the class later ("Continue Recording"); joined onto audio.m4a at End.
    var audioMore: URL { dir.appending(path: "audio-more.m4a") }
    var transcriptURL: URL { dir.appending(path: "transcript.json") }
    var piecesDir: URL {
        let u = dir.appending(path: "pieces", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func pieceURL(_ n: Int) -> URL { piecesDir.appending(path: String(format: "%05d.wav", n)) }

    func loadPieces() -> [Piece] {
        guard let d = try? Data(contentsOf: transcriptURL),
              let p = try? JSONDecoder().decode([Piece].self, from: d) else { return [] }
        return p.sorted { $0.n < $1.n }
    }

    func savePieces(_ p: [Piece]) {
        if let d = try? JSONEncoder().encode(p.sorted { $0.n < $1.n }) {
            try? d.write(to: transcriptURL, options: .atomic)
        }
    }

    func delete() {
        Self.lock.withLock { _ = Self.gone.insert(id) }
        try? FileManager.default.removeItem(at: dir)
    }

    var audioSize: Int64 {
        (try? FileManager.default.attributesOfItem(atPath: audio.path)[.size] as? Int64) ?? 0
    }
}

/// Deletes a class everywhere: stops its transcription and syncing first, so nothing writes it back.
@MainActor
enum ClassDelete {
    static func run(_ l: Lecture, ctx: ModelContext) {
        let id = l.id
        guard RecordingSession.shared.lecture?.id != id else { return }
        TranscriptionService.shared.forget(id)
        NotesSync.shared.forget(id)
        ReviewStore.shared.forgetClass(id)
        LectureFiles(id: id).delete()
        // take it out of its term first, so lists built from the term drop it at once
        l.term = nil
        ctx.delete(l)
        try? ctx.save()
    }
}

extension Lecture {
    /// Deleted, or about to be: reading its fields now would crash.
    var isGone: Bool { isDeleted || modelContext == nil || LectureFiles.isGone(id) }
}
