import SwiftUI

/// The Notes side of a class page.
struct NotesPane: View {
    let lecture: Lecture
    @Binding var doc: EditorDocument?
    @State private var sync = NotesSync.shared
    @State private var showLink = false
    @State private var linked = NotesLink.isLinked
    @State private var error: String?

    private var state: SyncState { _ = sync.revision[lecture.id]; return sync.state(lecture.id) }

    var body: some View {
        Group {
            if let doc {
                // read-only while the computer is rewriting them, so nothing typed gets lost
                NotesEditor(doc: doc, readOnly: [.updating, .waiting, .writing].contains(state.phase))
                    .safeAreaInset(edge: .top) { banner }
            } else if !linked {
                ContentUnavailableView {
                    Label("No Notes", systemImage: "doc.text")
                } description: {
                    Text("Notes are optional. Your transcripts work without them. To get study notes after class, link your notes computer.")
                } actions: {
                    Button("Set Up Notes") { showLink = true }.inkProminent()
                }
            } else if lecture.state != .done {
                ContentUnavailableView("No Notes Yet", systemImage: "doc.text",
                                       description: Text("Notes are written once the transcript is done."))
            } else {
                switch state.phase {
                case .waiting, .writing, .updating:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Writing Notes").font(.headline)
                        Text("You'll get a notification when they're ready.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed:
                    ContentUnavailableView {
                        Label("No Notes", systemImage: "doc.text")
                    } description: {
                        Text(state.error ?? "Couldn't write the notes.")
                    } actions: {
                        Button("Try Again") { regenerate() }.inkProminent()
                    }
                case .none, .ready:
                    ContentUnavailableView {
                        Label("No Notes", systemImage: "doc.text")
                    } description: {
                        Text("Notes haven't been written for this class.")
                    } actions: {
                        Button("Write Notes") { regenerate() }.inkProminent()
                    }
                }
            }
        }
        .sheet(isPresented: $showLink) {
            NavigationStack {
                LinkView { showLink = false; linked = NotesLink.isLinked; NotesSync.shared.kick(lecture.id) }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { showLink = false } }
                    }
            }
        }
        .alert("Notes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: {
            Text(error ?? "")
        }
    }

    @ViewBuilder private var banner: some View {
        let s = state
        if s.phase == .updating || s.phase == .waiting || s.phase == .writing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(s.phase == .updating ? "Updating notes…" : "Writing notes again…").font(.subheadline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
        } else if let e = s.error {
            Text(e).font(.subheadline).foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.bar)
        }
    }

    private func regenerate() {
        let s = state
        if !s.ended {
            NotesSync.shared.kick(lecture.id)
            return
        }
        Task {
            do { try await NotesSync.shared.regenerate(lecture.id) } catch { self.error = error.localizedDescription }
        }
    }
}

/// "Change Notes": say what to change, and the notes are rewritten.
struct ChangeNotesSheet: View {
    let lectureID: String
    @Environment(\.dismiss) private var dismiss
    @State private var request = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Add more examples to the 2NF part", text: $request, axis: .vertical)
                        .lineLimit(3...8)
                } footer: {
                    Text("The notes are rewritten with your change. Your other edits are kept.")
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Change Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button("Change", systemImage: "checkmark") { go() }
                            .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func go() {
        working = true
        Task {
            do {
                try await NotesSync.shared.edit(lectureID, request: request)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

/// One conversation about a class, kept on the phone (chats.json next to the recording).
struct AskChat: Codable, Identifiable, Hashable {
    struct Turn: Codable, Hashable { var q: String; var a: String? }
    var id = UUID().uuidString
    var title = ""
    var created = Date.now
    var turns: [Turn] = []
    /// Teach It Back: the student explains, a classmate asks. The first turn is the classmate's, with no question.
    var teach: Bool? = nil

    var isTeach: Bool { teach == true }
    var name: String { title.isEmpty ? (isTeach ? "Teach It Back" : turns.first?.q ?? "New Chat") : title }

    static func load(_ url: URL) -> [AskChat] {
        guard let d = try? Data(contentsOf: url), let c = try? JSONDecoder().decode([AskChat].self, from: d) else { return [] }
        return c.sorted { $0.created > $1.created }
    }
    static func save(_ url: URL, _ chats: [AskChat]) {
        let kept = chats.filter { !$0.turns.isEmpty }
        if let d = try? JSONEncoder().encode(kept) { try? d.write(to: url) }
    }
}

/// Questions about one class (or several classes of a subject), answered from transcripts and notes.
/// Several chats each.
struct AskView: View {
    /// One class.
    var lectureID: String = ""
    let title: String
    /// A whole subject instead: these classes, chats kept with the subject.
    var subject: (name: String, ids: [String])? = nil

    private var chatsURL: URL {
        if let subject { return StudyStore.dir(subject.name).appending(path: "chats.json") }
        return LectureFiles(id: lectureID).dir.appending(path: "chats.json")
    }
    private var what: String { subject == nil ? "class" : "subject" }
    @Environment(\.dismiss) private var dismiss
    @State private var chats: [AskChat] = []
    @State private var current = AskChat()
    @State private var question = ""
    @State private var error: String?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var ending = false
    @State private var summary: TeachSummary?
    @FocusState private var focused: Bool

    private var ids: [String] { subject?.ids ?? [lectureID] }

    private var waiting: Bool { current.turns.last.map { $0.a == nil } ?? false }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(current.turns.enumerated()), id: \.offset) { i, t in
                            if !t.q.isEmpty {
                                Text(t.q)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 18))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            if let a = t.a {
                                Text(Self.markdown(a))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear.frame(height: 1).id(i)
                        }
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if current.turns.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left")
                                .font(.system(size: 36, weight: .light))
                                .foregroundStyle(.secondary)
                            Text("Ask anything about this \(what)")
                                .font(.title3.weight(.semibold))
                            Text(title).font(.subheadline).foregroundStyle(.secondary)
                            Button("Teach It Back", systemImage: "person.2") { startTeach() }
                                .buttonStyle(.glass)
                                .padding(.top, 14)
                                .allowsHitTesting(true)
                        }
                        .multilineTextAlignment(.center)
                        .frame(width: 300)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .onChange(of: current.turns.count) { withAnimation { proxy.scrollTo(current.turns.count - 1, anchor: .bottom) } }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(current.isTeach ? "Explain it in your own words" : "Ask about this \(what)", text: $question, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    Button { send() } label: { Image(systemName: "arrow.up").font(.headline).frame(width: 30, height: 30) }
                        .inkProminent()
                        .buttonBorderShape(.circle)
                        .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || waiting)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle(current.turns.isEmpty ? "" : current.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("New Chat", systemImage: "square.and.pencil") { newChat() }
                            .disabled(current.turns.isEmpty)
                        Button("Teach It Back", systemImage: "person.2") { startTeach() }
                            .disabled(current.isTeach && current.turns.count <= 1)
                        if !chats.isEmpty {
                            Section("Chats") {
                                ForEach(chats) { c in
                                    Button { open(c) } label: {
                                        if c.id == current.id { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                                    }
                                }
                            }
                        }
                        if !current.turns.isEmpty {
                            Section {
                                Button("Rename", systemImage: "pencil") { newName = current.name; renaming = true }
                                Button("Delete Chat", systemImage: "trash", role: .destructive) { confirmDelete = true }
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                    .accessibilityLabel("Chats")
                    .confirmationDialog("Delete this chat?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete Chat", role: .destructive) { deleteCurrent() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if current.isTeach && current.turns.count > 1 {
                        if ending { ProgressView() } else { Button("End") { endTeach() }.fontWeight(.semibold) }
                    } else {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
            }
            .sheet(item: $summary) { sm in
                TeachSummaryView(summary: sm) { dismiss() }
            }
            .alert("Rename Chat", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    current.title = newName.trimmingCharacters(in: .whitespaces)
                    store()
                }
            }
            .onAppear {
                if Demo.isOn && Demo.screen.hasPrefix("teach") {
                    current = AskChat(turns: [
                        .init(q: "", a: "Okay, I missed this class. What's normalization even for?"),
                        .init(q: "It's so the data isn't repeated everywhere, like one fact in one place.",
                              a: "Got it. So what goes wrong if the same fact is in two places?"),
                        .init(q: "If you update one and forget the other they don't match", a: nil),
                    ], teach: true)
                    if Demo.screen == "teach-summary" { summary = Demo.teachSummary }
                    return
                }
                if Demo.isOn {
                    current.turns = [.init(q: "What's the difference between 2NF and 3NF?",
                                           a: "**2NF** removes *partial* dependencies: every non-key column depends on the whole key.\n\n**3NF** also removes *transitive* dependencies: non-key columns don't depend on other non-key columns. The professor said this will be on the prelim.")]
                    chats = [current]
                } else {
                    chats = AskChat.load(chatsURL)
                    focused = true
                }
            }
        }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private func newChat() {
        store()
        current = AskChat()
        error = nil
        focused = true
    }

    private func open(_ c: AskChat) {
        store()
        current = c
        error = nil
    }

    private func deleteCurrent() {
        chats.removeAll { $0.id == current.id }
        AskChat.save(chatsURL, chats)
        current = AskChat()
    }

    /// Put the open chat in the list (newest first) and write the list.
    private func store() {
        guard !current.turns.isEmpty, !Demo.isOn else { return }
        chats.removeAll { $0.id == current.id }
        chats.insert(current, at: 0)
        AskChat.save(chatsURL, chats)
    }

    private var teachHistory: [[String: String]] {
        current.turns.flatMap { t -> [[String: String]] in
            (t.q.isEmpty ? [] : [["r": "u", "t": t.q]]) + (t.a.map { [["r": "a", "t": $0]] } ?? [])
        }
    }

    private func startTeach() {
        store()
        current = AskChat(teach: true)
        current.turns = [.init(q: "", a: nil)]
        error = nil
        let chatID = current.id
        Task {
            do {
                let r = try await NotesSync.shared.tool("teach", ids: ids, subject: subject?.name ?? "", ["history": []])
                guard current.id == chatID else { return }
                current.turns[0].a = r["reply"] as? String ?? "Teach me this class. Where does it start?"
                focused = true
            } catch {
                guard current.id == chatID else { return }
                current = AskChat()
                self.error = error.localizedDescription
            }
        }
    }

    private func endTeach() {
        ending = true
        error = nil
        Task {
            defer { ending = false }
            do {
                let r = try await NotesSync.shared.tool("teach_end", ids: ids, subject: subject?.name ?? "", ["history": teachHistory])
                store()
                summary = TeachSummary(r, fallback: subject == nil ? lectureID : subject?.ids.last)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if current.isTeach { sendTeach(q); return }
        let history = current.turns.flatMap { t in t.a.map { [["r": "u", "t": t.q], ["r": "a", "t": $0]] } ?? [] }
        current.turns.append(.init(q: q, a: nil))
        question = ""
        error = nil
        let chatID = current.id
        Task {
            do {
                let a: String
                if let subject {
                    a = try await NotesSync.shared.ask(ids: subject.ids, subject: subject.name, q, history: history)
                } else {
                    a = try await NotesSync.shared.ask(lectureID, q, history: history)
                }
                guard current.id == chatID else { return }
                current.turns[current.turns.count - 1].a = a
                store()
            } catch {
                guard current.id == chatID else { return }
                current.turns.removeLast()
                question = q
                self.error = error.localizedDescription
            }
        }
    }

    private func sendTeach(_ q: String) {
        current.turns.append(.init(q: q, a: nil))
        question = ""
        error = nil
        let history = teachHistory
        let chatID = current.id
        Task {
            do {
                let r = try await NotesSync.shared.tool("teach", ids: ids, subject: subject?.name ?? "", ["history": history])
                guard current.id == chatID else { return }
                current.turns[current.turns.count - 1].a = r["reply"] as? String ?? ""
                store()
            } catch {
                guard current.id == chatID else { return }
                current.turns.removeLast()
                question = q
                self.error = error.localizedDescription
            }
        }
    }
}

/// What a Teach It Back session showed: explained well, still unclear (each with a card to add).
struct TeachSummary: Identifiable {
    struct Gap: Identifiable { let id = UUID(); var point: String; var card: (String, String)?; var lectureID: String? }
    let id = UUID()
    var well: [String]
    var unclear: [Gap]

    init(well: [String], unclear: [Gap]) { self.well = well; self.unclear = unclear }

    init(_ o: [String: Any], fallback: String?) {
        well = o["well"] as? [String] ?? []
        unclear = (o["unclear"] as? [[String: Any]] ?? []).compactMap { u in
            guard let p = u["point"] as? String else { return nil }
            return Gap(point: p, card: Flashcard.split(u["card"] as? String ?? ""), lectureID: u["class"] as? String ?? fallback)
        }
    }
}

struct TeachSummaryView: View {
    let summary: TeachSummary
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var added: Int?

    private var cards: [TeachSummary.Gap] { summary.unclear.filter { $0.card != nil && $0.lectureID != nil } }

    var body: some View {
        NavigationStack {
            List {
                if !summary.well.isEmpty {
                    Section("Explained Well") {
                        ForEach(summary.well, id: \.self) { w in
                            Label(w, systemImage: "checkmark").labelStyle(Tight())
                        }
                    }
                }
                if !summary.unclear.isEmpty {
                    Section("Still Unclear") {
                        ForEach(summary.unclear) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(g.point, systemImage: "questionmark").labelStyle(Tight())
                                if let c = g.card {
                                    Text(c.0 + " — " + c.1).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 28)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .page()
            .navigationTitle("Teach It Back")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss(); onDone() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !cards.isEmpty {
                    Button { add() } label: {
                        Text(added.map { "Added \($0) Flashcards" } ?? "Add \(cards.count) Flashcards")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .inkProminent()
                    .disabled(added != nil)
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func add() {
        var n = 0
        for (lid, gs) in Dictionary(grouping: cards, by: { $0.lectureID! }) {
            n += Demo.isOn ? gs.count : ReviewStore.shared.add(gs.compactMap(\.card), to: lid)
        }
        withAnimation { added = n }
    }
}

/// A list label with the icon close to the text, in the text's colour.
struct Tight: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 18)
            configuration.title
        }
    }
}
