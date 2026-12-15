import Foundation

/// A small app log kept in memory and in a file, shown in dev mode.
enum Log {
    private static let lock = NSLock()
    private static var lines: [String] = []

    static var url: URL { URL.documentsDirectory.appending(path: "chalk.log") }

    static func add(_ s: String) {
        let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: false))) \(s)"
        lock.lock()
        lines.append(line)
        if lines.count > 2000 { lines.removeFirst(500) }
        lock.unlock()
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write((line + "\n").data(using: .utf8)!)
            try? h.close()
        } else {
            try? (line + "\n").data(using: .utf8)!.write(to: url)
        }
    }

    static var recent: [String] {
        lock.lock()
        defer { lock.unlock() }
        if lines.isEmpty, let s = try? String(contentsOf: url, encoding: .utf8) {
            lines = Array(s.split(separator: "\n").suffix(1000).map(String.init))
        }
        return lines
    }

    static func clear() {
        lock.lock()
        lines = []
        lock.unlock()
        try? FileManager.default.removeItem(at: url)
    }
}

/// Settings tuned in dev mode.
enum Tuning {
    static var minPiece: Double {
        get { UserDefaults.standard.object(forKey: "minPiece") as? Double ?? 25 }
        set { UserDefaults.standard.set(newValue, forKey: "minPiece") }
    }
    static var maxPiece: Double {
        get { UserDefaults.standard.object(forKey: "maxPiece") as? Double ?? 35 }
        set { UserDefaults.standard.set(newValue, forKey: "maxPiece") }
    }
    /// nil = detect per piece
    static var language: String? {
        get { UserDefaults.standard.string(forKey: "language") }
        set { UserDefaults.standard.set(newValue, forKey: "language") }
    }
    static var keepPieces: Bool {
        get { UserDefaults.standard.bool(forKey: "keepPieces") }
        set { UserDefaults.standard.set(newValue, forKey: "keepPieces") }
    }
    static var silencePromptMinutes: Double {
        get { UserDefaults.standard.object(forKey: "silencePrompt") as? Double ?? 5 }
        set { UserDefaults.standard.set(newValue, forKey: "silencePrompt") }
    }
    static var silenceStopMinutes: Double {
        get { UserDefaults.standard.object(forKey: "silenceStop") as? Double ?? 15 }
        set { UserDefaults.standard.set(newValue, forKey: "silenceStop") }
    }
    static var devMode: Bool {
        get { UserDefaults.standard.bool(forKey: "devMode") }
        set { UserDefaults.standard.set(newValue, forKey: "devMode") }
    }
}
