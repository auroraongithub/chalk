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

/// Make a study guide for a subject: tick the classes it covers, optionally say what to focus on.
struct StudySheet: View {
    let subject: Subject
    var preselected: [String] = []
    var onMade: (StudyStore.Guide) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []
    @State private var focus = ""
    @State private var working = false
    @State private var error: String?
    @State private var job: Task<Void, Never>?

    private var ready: [Lecture] { subject.lectures.filter { $0.state == .done } }
    private var chosen: [Lecture] { ready.filter { picked.contains($0.id) }.sorted { $0.started < $1.started } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Focus, like only what's on the quiz", text: $focus, axis: .vertical)
                }
                ForEach(subject.sortedTerms.reversed()) { term in
                    let ls = term.sortedLectures
                    let ids = Set(ls.filter { $0.state == .done }.map(\.id))
                    Section {
                        ForEach(ls) { l in row(l) }
                    } header: {
                        HStack {
                            Text(term.name)
                            Spacer()
                            if !ids.isEmpty {
                                Button(ids.isSubset(of: picked) ? "None" : "All") {
                                    if ids.isSubset(of: picked) { picked.subtract(ids) } else { picked.formUnion(ids) }
                                }
                                .font(.subheadline)
                                .textCase(nil)
                            }
                        }
                    }
                }
                if working {
                    Section {
                        HStack { ProgressView(); Text("Making the study guide…").padding(.leading, 6) }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .disabled(working)
            .navigationTitle(picked.isEmpty ? "Study" : "Study \(chosen.count) \(chosen.count == 1 ? "Class" : "Classes")")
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
                            .disabled(chosen.isEmpty || !NotesLink.isLinked)
                    }
                }
            }
            .onAppear {
                guard picked.isEmpty else { return }
                picked = Set(preselected.isEmpty ? ready.map(\.id) : preselected)
            }
        }
    }

    private func row(_ l: Lecture) -> some View {
        let on = picked.contains(l.id)
        let usable = l.state == .done
        return Button {
            if on { picked.remove(l.id) } else { picked.insert(l.id) }
        } label: {
            HStack(spacing: 14) {
                SessionWave(lecture: l)
                Text(l.displayTitle).foregroundStyle(.primary)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
            }
        }
        .disabled(!usable)
        .opacity(usable ? 1 : 0.4)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func make() {
        working = true
        error = nil
        let ids = chosen.map(\.id)
        // name it after the term when the picks are exactly one term's classes
        let termName = subject.sortedTerms.first { t in Set(t.lectures.filter { $0.state == .done }.map(\.id)) == Set(ids) }?.name
        let title = Set(ids) == Set(ready.map(\.id)) && subject.sortedTerms.count > 1 ? "All Terms" : (termName ?? "\(ids.count) Classes")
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

/// Everything for studying one subject: ask across its classes, and its study guides.
struct StudyHubView: View {
    let subject: Subject
    @State private var guides: [StudyStore.Guide] = []
    @State private var making = false
    @State private var asking = false
    @State private var quizzing = false
    @State private var dumping = false
    @State private var openGuide: StudyStore.Guide?

    private var ready: [Lecture] { subject.lectures.filter { $0.state == .done }.sorted { $0.started < $1.started } }

    var body: some View {
        List {
            Section {
                Button { asking = true } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ask About This Subject")
                            Text("\(ready.count) classes").font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "bubble.left")
                    }
                }
                .foregroundStyle(.primary)
                .disabled(ready.isEmpty)
            }
            Section {
                Button { quizzing = true } label: {
                    Label("Quiz Me", systemImage: "checklist")
                }
                .foregroundStyle(.primary)
                .disabled(ready.isEmpty || !NotesLink.isLinked)
                Button { dumping = true } label: {
                    Label("Brain Dump", systemImage: "brain")
                }
                .foregroundStyle(.primary)
                .disabled(ready.isEmpty)
            }
            Section("Study Guides") {
                ForEach(guides) { g in
                    NavigationLink { StudyGuideView(subject: subject.name, guide: g) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title)
                                Text(g.created, format: .dateTime.month().day()).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "doc.text")
                        }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            StudyStore.delete(subject.name, g.id)
                            guides = StudyStore.list(subject.name)
                        }
                    }
                }
                if guides.isEmpty {
                    Text("Pick classes or a whole term to make a reviewer with flashcards.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .page()
        .navigationTitle("Study")
        .navigationSubtitle(subject.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("New Study Guide", systemImage: "plus") { making = true }
                    .labelStyle(.titleAndIcon)
                    .inkProminent()
                    .disabled(ready.isEmpty)
            }
        }
        .sheet(isPresented: $making) {
            StudySheet(subject: subject) { g in
                guides = StudyStore.list(subject.name)
                openGuide = g
            }
        }
        .sheet(isPresented: $asking) {
            AskView(title: subject.name, subject: (subject.name, ready.map(\.id)))
        }
        .sheet(isPresented: $dumping) {
            BrainDumpView(title: subject.name, subject: subject.name, lectures: ready)
        }
        .sheet(isPresented: $quizzing) {
            QuizView(title: subject.name, subject: subject.name, lectures: ready)
        }
        .navigationDestination(item: $openGuide) { g in StudyGuideView(subject: subject.name, guide: g) }
        .onAppear {
            guides = StudyStore.list(subject.name)
            if Demo.isOn && guides.isEmpty {
                guides = [.init(id: "demo-guide", title: "Midterm", created: .now.addingTimeInterval(-86400)),
                          .init(id: "demo-guide2", title: "Prelim", created: .now.addingTimeInterval(-86400 * 30))]
            }
        }
    }
}
