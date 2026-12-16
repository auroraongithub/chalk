import Foundation
import Observation
import SwiftData

/// Saves every class's notes as a Markdown file in a folder the student picks (an Obsidian vault, a Files folder):
/// <folder>/<school year>/<subject>/<date> <title>.md, with its pictures in <subject>/images.
/// Files are rewritten whenever the notes change, so the folder always has the latest.
@MainActor
@Observable
final class MarkdownExport {
    static let shared = MarkdownExport()
    var context: ModelContext?
    private(set) var folderName: String? = UserDefaults.standard.string(forKey: "export-folder-name")
    private(set) var lastError: String?
    private var pending: [String: Task<Void, Never>] = [:]

    var isOn: Bool { UserDefaults.standard.data(forKey: "export-folder") != nil }

    /// The folder from the picker; kept as a bookmark so it can be written to later.
    func choose(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let b = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            lastError = "Couldn't use that folder."
            return
        }
        UserDefaults.standard.set(b, forKey: "export-folder")
        UserDefaults.standard.set(url.lastPathComponent, forKey: "export-folder-name")
        folderName = url.lastPathComponent
        lastError = nil
        exportAll()
    }

    func stop() {
        UserDefaults.standard.removeObject(forKey: "export-folder")
        UserDefaults.standard.removeObject(forKey: "export-folder-name")
        folderName = nil
    }

    /// Notes of a class changed: write its file a moment later (edits come in bursts).
    func changed(_ id: String) {
        guard isOn, !id.hasPrefix("sample-") else { return }
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.write([id])
        }
    }

    func exportAll() {
        guard let context, let all = try? context.fetch(FetchDescriptor<Lecture>()) else { return }
        write(all.map(\.id))
    }

    private func folder() -> URL? {
        guard let b = UserDefaults.standard.data(forKey: "export-folder") else { return nil }
        var stale = false
        guard let u = try? URL(resolvingBookmarkData: b, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            lastError = "The export folder can't be found. Pick it again."
            return nil
        }
        if stale, let nb = try? u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(nb, forKey: "export-folder")
        }
        return u
    }

    private func write(_ ids: [String]) {
        guard let context, let root = folder() else { return }
        let ok = root.startAccessingSecurityScopedResource()
        defer { if ok { root.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        for id in ids {
            var d = FetchDescriptor<Lecture>(predicate: #Predicate { $0.id == id })
            d.fetchLimit = 1
            guard let l = try? context.fetch(d).first else { continue }
            let files = LectureFiles(id: id)
            guard let md = files.notes, !md.isEmpty else { continue }
            let year = Self.safe(l.subject?.year?.name ?? "Classes")
            let subject = Self.safe(l.subject?.name ?? "Other")
            let dir = root.appending(path: year, directoryHint: .isDirectory).appending(path: subject, directoryHint: .isDirectory)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                // pictures in the notes: copied beside them, so the same `images/...` links work in Obsidian
                let pics = files.dir.appending(path: "images", directoryHint: .isDirectory)
                if let names = try? fm.contentsOfDirectory(atPath: pics.path), !names.isEmpty {
                    let out = dir.appending(path: "images", directoryHint: .isDirectory)
                    try fm.createDirectory(at: out, withIntermediateDirectories: true)
                    for n in names where md.contains("images/" + n) && !fm.fileExists(atPath: out.appending(path: n).path) {
                        try? fm.copyItem(at: pics.appending(path: n), to: out.appending(path: n))
                    }
                }
                let day = l.started.formatted(.iso8601.year().month().day())
                let name = l.title.isEmpty ? day : "\(day) \(Self.safe(l.title))"
                let text = Self.header(l) + md
                // one file per class: an earlier file under an old title is replaced
                let mark = "chalk: \(id)"
                if let old = try? fm.contentsOfDirectory(atPath: dir.path) {
                    for f in old where f.hasSuffix(".md") && f != name + ".md" {
                        let u = dir.appending(path: f)
                        if let s = try? String(contentsOf: u, encoding: .utf8), s.prefix(400).contains(mark) {
                            try? fm.removeItem(at: u)
                        }
                    }
                }
                try text.write(to: dir.appending(path: name + ".md"), atomically: true, encoding: .utf8)
                lastError = nil
            } catch {
                lastError = "Couldn't save notes: \(error.localizedDescription)"
                Log.add("export failed for \(id): \(error)")
            }
        }
    }

    /// A small front matter block: Obsidian and most Markdown apps read it as properties.
    private static func header(_ l: Lecture) -> String {
        var h = "---\n"
        if let s = l.subject?.name { h += "subject: \"\(s)\"\n" }
        if let t = l.term?.name { h += "term: \"\(t)\"\n" }
        h += "date: \(l.started.formatted(.iso8601.year().month().day()))\n"
        if l.duration > 0 { h += "length: \(l.duration.clock)\n" }
        h += "chalk: \(l.id)\n---\n\n"
        return h
    }

    private static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]")
        return s.components(separatedBy: bad).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
    }
}
