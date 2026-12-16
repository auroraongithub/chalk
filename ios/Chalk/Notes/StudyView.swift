import SwiftUI

/// Study guides made from several classes of a subject, kept as Markdown files.
enum StudyStore {
    struct Guide: Codable, Identifiable, Hashable {
        var id: String
        var title: String
        var created: Date
    }

    static func dir(_ subject: String) -> URL {
        let key = String(NotesSync.hash(subject), radix: 36).replacingOccurrences(of: "-", with: "m")
        let u = URL.documentsDirectory.appending(path: "study/\(key)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func list(_ subject: String) -> [Guide] {
        guard let d = try? Data(contentsOf: dir(subject).appending(path: "index.json")),
              let g = try? JSONDecoder().decode([Guide].self, from: d) else { return [] }
        return g.sorted { $0.created > $1.created }
    }

    static func save(_ subject: String, _ g: Guide, md: String) {
        var all = list(subject).filter { $0.id != g.id }
        all.append(g)
        try? md.write(to: dir(subject).appending(path: g.id + ".md"), atomically: true, encoding: .utf8)
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: dir(subject).appending(path: "index.json")) }
    }

    static func read(_ subject: String, _ id: String) -> String {
        (try? String(contentsOf: dir(subject).appending(path: id + ".md"), encoding: .utf8)) ?? ""
    }

    static func delete(_ subject: String, _ id: String) {
        try? FileManager.default.removeItem(at: dir(subject).appending(path: id + ".md"))
        let all = list(subject).filter { $0.id != id }
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: dir(subject).appending(path: "index.json")) }
    }
}

/// Make a study guide for a subject: pick the classes (a term or all), optionally what to focus on.
struct StudySheet: View {
    let subject: Subject
    var preselected: [String] = []
    var onMade: (StudyStore.Guide) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scope = "all"
    @State private var focus = ""
    @State private var working = false
    @State private var error: String?
    @State private var job: Task<Void, Never>?

    private var lectures: [Lecture] {
        if !preselected.isEmpty { return subject.lectures.filter { preselected.contains($0.id) } }
        if scope == "all" { return subject.lectures }
        return subject.sortedTerms.first { $0.name == scope }?.lectures ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                if preselected.isEmpty {
                    Picker("Classes", selection: $scope) {
                        Text("All Terms").tag("all")
                        ForEach(subject.sortedTerms) { Text($0.name).tag($0.name) }
                    }
                }
                Section {
                    LabeledContent("Classes", value: "\(lectures.filter { $0.state == .done }.count)")
                } footer: {
                    Text("Uses the notes of each class, or its transcript if it has no notes.")
                }
                Section("Focus") {
                    TextField("Optional, e.g. only what's on the quiz", text: $focus, axis: .vertical)
                }
                if working {
                    Section {
                        HStack { ProgressView(); Text("Making study guide…").padding(.leading, 6) }
                    } footer: {
                        Text("This can take a minute.")
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Study")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { job?.cancel(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        Button("Stop", systemImage: "stop.fill") { job?.cancel() }
                            .tint(.red)
                    } else {
                        Button("Make", systemImage: "checkmark") { make() }
                            .disabled(lectures.filter { $0.state == .done }.isEmpty || !NotesLink.isLinked)
                    }
                }
            }
        }
    }

    private func make() {
        working = true
        error = nil
        let ids = lectures.filter { $0.state == .done }.sorted { $0.started < $1.started }.map(\.id)
        let title = preselected.isEmpty ? (scope == "all" ? "All Terms" : scope) : "\(ids.count) Classes"
        job = Task {
            do {
                let md = try await NotesSync.shared.study(ids: ids, subject: subject.name, focus: focus)
                let g = StudyStore.Guide(id: Lecture.newID(), title: focus.isEmpty ? title : "\(title): \(focus)", created: .now)
                StudyStore.save(subject.name, g, md: md)
                working = false
                dismiss()
                onMade(g)
            } catch is CancellationError {
                working = false
            } catch {
                working = false
                self.error = error.localizedDescription
            }
        }
    }
}

/// One study guide, in the notes editor.
struct StudyGuideView: View {
    let subject: String
    let guide: StudyStore.Guide
    @State private var doc: EditorDocument?

    var body: some View {
        Group {
            if let doc { NotesEditor(doc: doc) } else { ProgressView() }
        }
        .navigationTitle(guide.title)
        .navigationSubtitle(subject)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let doc {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(doc.anyOpen ? "Fold All" : "Unfold All", systemImage: "list.bullet.indent") {
                            withAnimation(.smooth) { doc.setAllCollapsed(doc.anyOpen) }
                        }
                        ShareLink(item: doc.markdown) { Label("Share", systemImage: "square.and.arrow.up") }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        }
        .onAppear {
            guard doc == nil else { return }
            let d = EditorDocument(markdown: Demo.isOn ? Demo.notes : StudyStore.read(subject, guide.id))
            d.baseDir = StudyStore.dir(subject)
            d.onChange = { [subject, guide] md in StudyStore.save(subject, guide, md: md) }
            doc = d
        }
    }
}
