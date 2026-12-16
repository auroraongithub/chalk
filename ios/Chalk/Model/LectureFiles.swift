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
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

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
        try? FileManager.default.removeItem(at: dir)
    }

    var audioSize: Int64 {
        (try? FileManager.default.attributesOfItem(atPath: audio.path)[.size] as? Int64) ?? 0
    }
}
