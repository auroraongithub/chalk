import QuickLook
import SwiftUI

/// What the student added to a class, kept on the phone as they added it: photos, files, text. The notes server
/// gets the text read out of each one; the originals stay here.
enum MaterialStore {
    struct Item: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var kind: String          // photo, file, text
        var file: String?         // the original, in the class's materials folder
        var added: Date
        var t: Double?            // when in the class, for photos taken while recording
        var text: String
    }

    static func dir(_ lectureID: String) -> URL {
        let u = LectureFiles(id: lectureID).dir.appending(path: "materials", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func list(_ lectureID: String) -> [Item] {
        guard let d = try? Data(contentsOf: dir(lectureID).appending(path: "index.json")),
              let items = try? JSONDecoder().decode([Item].self, from: d) else { return [] }
        return items.sorted { $0.added > $1.added }
    }

    private static func write(_ lectureID: String, _ items: [Item]) {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: dir(lectureID).appending(path: "index.json")) }
    }

    /// Keeps one added thing. `data` is the original (a photo's JPEG, a file's bytes), `ext` its file extension.
    static func add(_ lectureID: String, name: String, kind: String, text: String, t: Double?, data: Data?, ext: String) {
        var items = list(lectureID)
        let id = Lecture.newID()
        var file: String?
        if let data {
            file = id + "." + ext
            try? data.write(to: dir(lectureID).appending(path: file!))
        }
        items.append(Item(id: id, name: name, kind: kind, file: file, added: .now, t: t, text: text))
        write(lectureID, items)
    }

    static func delete(_ lectureID: String, _ item: Item) {
        if let f = item.file { try? FileManager.default.removeItem(at: dir(lectureID).appending(path: f)) }
        write(lectureID, list(lectureID).filter { $0.id != item.id })
    }

    static func url(_ lectureID: String, _ item: Item) -> URL? {
        item.file.map { dir(lectureID).appending(path: $0) }
    }

    // MARK: my notes

    static func mineURL(_ lectureID: String) -> URL { LectureFiles(id: lectureID).dir.appending(path: "mine.md") }
    static func mine(_ lectureID: String) -> String { (try? String(contentsOf: mineURL(lectureID), encoding: .utf8)) ?? "" }
}

/// The class page's third tab: my own notes, and the materials I added.
struct MaterialsPane: View {
    let lecture: Lecture
    @Binding var status: String?
    @State private var items: [MaterialStore.Item] = []
    @State private var preview: URL?
    @State private var reading: MaterialStore.Item?
    @State private var mine = ""

    var body: some View {
        List {
            Section {
                NavigationLink { MyNotesView(lecture: lecture) } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("My Notes")
                            Text(mine.isEmpty ? "Write your own" : firstLine(mine))
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } icon: {
                        Image(systemName: "square.and.pencil")
                    }
                }
            }
            Section {
                ForEach(items) { it in
                    Button { open(it) } label: { row(it) }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                MaterialStore.delete(lecture.id, it)
                                withAnimation { items = MaterialStore.list(lecture.id) }
                            }
                        }
                }
                if items.isEmpty {
                    Text("Slides, handouts and photos of the board. The notes use them to fix spellings and fill gaps.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Added")
                    Spacer()
                    AddMaterialMenu(lectureID: lecture.id, status: $status, compact: true) {
                        withAnimation { items = MaterialStore.list(lecture.id) }
                    }
                    .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .page()
        .quickLookPreview($preview)
        .sheet(item: $reading) { it in
            NavigationStack {
                ScrollView { Text(it.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .navigationTitle(it.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { reading = nil } } }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        if Demo.isOn {
            mine = "Prof said 1NF + 2NF on Friday quiz!!\nphone numbers example = not atomic"
            items = [
                .init(id: "a", name: "Lecture 4 slides.pdf", kind: "file", added: .now.addingTimeInterval(-3600), text: "Normalization…"),
                .init(id: "b", name: "Photo", kind: "photo", added: .now.addingTimeInterval(-5400), t: 1830, text: "1NF 2NF 3NF"),
                .init(id: "c", name: "Text", kind: "text", added: .now.addingTimeInterval(-7200), text: "Quiz Friday: 1NF and 2NF only."),
            ]
            return
        }
        mine = MaterialStore.mine(lecture.id)
        items = MaterialStore.list(lecture.id)
    }

    private func firstLine(_ s: String) -> String {
        s.split(separator: "\n").first.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "#-* ")) } ?? ""
    }

    private func open(_ it: MaterialStore.Item) {
        if let u = MaterialStore.url(lecture.id, it) { preview = u } else { reading = it }
    }

    private func row(_ it: MaterialStore.Item) -> some View {
        HStack(spacing: 14) {
            thumb(it)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.name).lineLimit(1)
                Text(detail(it)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func thumb(_ it: MaterialStore.Item) -> some View {
        if it.kind == "photo", let u = MaterialStore.url(lecture.id, it), let img = UIImage(contentsOfFile: u.path) {
            Image(uiImage: img).resizable().scaledToFill().frame(width: 34, height: 34).clipShape(.rect(cornerRadius: 6))
        } else {
            Image(systemName: it.kind == "photo" ? "photo" : it.kind == "text" ? "text.alignleft" : "doc")
                .font(.title3.weight(.light))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
        }
    }

    private func detail(_ it: MaterialStore.Item) -> String {
        var s = it.added.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        if let t = it.t { s += " · at " + t.clock }
        return s
    }
}

/// My own notes for a class, in the same editor as chalk's. They stay mine; Merge sends a copy to the notes.
struct MyNotesView: View {
    let lecture: Lecture
    @State private var doc: EditorDocument?
    @State private var confirmMerge = false
    @State private var merged = false

    var body: some View {
        Group {
            if let doc { NotesEditor(doc: doc) } else { ProgressView() }
        }
        .navigationTitle("My Notes")
        .navigationSubtitle(lecture.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(merged ? "Merged" : "Merge", systemImage: merged ? "checkmark" : "arrow.triangle.merge") { confirmMerge = true }
                    .disabled(merged || (doc?.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) || !NotesLink.isLinked)
                    .confirmationDialog("Add what's in your notes to chalk's notes?", isPresented: $confirmMerge, titleVisibility: .visible) {
                        Button("Merge a Copy") { merge() }
                    } message: {
                        Text("Your notes stay as they are.")
                    }
            }
        }
        .onAppear {
            guard doc == nil else { return }
            let d = EditorDocument(markdown: Demo.isOn ? "Prof said 1NF + 2NF on Friday quiz!!\n\n- phone numbers example = not atomic" : MaterialStore.mine(lecture.id))
            d.baseDir = LectureFiles(id: lecture.id).dir
            d.onChange = { [id = lecture.id] md in
                try? md.write(to: MaterialStore.mineURL(id), atomically: true, encoding: .utf8)
            }
            doc = d
        }
    }

    private func merge() {
        guard let md = doc?.markdown else { return }
        NotesSync.shared.addMaterial(lecture.id, .init(name: "The student's own notes", kind: "mine", text: md, t: nil))
        withAnimation { merged = true }
    }
}
