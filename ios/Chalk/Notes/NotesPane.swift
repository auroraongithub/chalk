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
                    Button("Set Up Notes") { showLink = true }.buttonStyle(.glassProminent)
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
                        Label("No Notes", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(state.error ?? "Couldn't write the notes.")
                    } actions: {
                        Button("Try Again") { regenerate() }.buttonStyle(.glassProminent)
                    }
                case .none, .ready:
                    ContentUnavailableView {
                        Label("No Notes", systemImage: "doc.text")
                    } description: {
                        Text("Notes haven't been written for this class.")
                    } actions: {
                        Button("Write Notes") { regenerate() }.buttonStyle(.glassProminent)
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

/// Questions about one class, answered from its transcript and notes.
struct AskView: View {
    let lectureID: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var turns: [(q: String, a: String?)] = []
    @State private var question = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if turns.isEmpty {
                            Text("Ask anything about this class.")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }
                        ForEach(Array(turns.enumerated()), id: \.offset) { i, t in
                            Text(t.q)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.accentColor, in: .rect(cornerRadius: 18))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .trailing)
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
                    .padding()
                }
                .onChange(of: turns.count) { withAnimation { proxy.scrollTo(turns.count - 1, anchor: .bottom) } }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Ask about this class", text: $question, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    Button { send() } label: { Image(systemName: "arrow.up").font(.headline).frame(width: 30, height: 30) }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || turns.last?.a == nil && !turns.isEmpty)
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle("Ask")
            .navigationSubtitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
            .onAppear {
                if Demo.isOn {
                    turns = [("Ano yung difference ng 2NF at 3NF?",
                              "**2NF** removes *partial* dependencies: every non-key column depends on the whole key.\n\n**3NF** also removes *transitive* dependencies: non-key columns don't depend on other non-key columns. Sir said this will be on the prelim.")]
                } else { focused = true }
            }
        }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let history = turns.flatMap { t in t.a.map { [["r": "u", "t": t.q], ["r": "a", "t": $0]] } ?? [] }
        turns.append((q, nil))
        question = ""
        error = nil
        Task {
            do {
                let a = try await NotesSync.shared.ask(lectureID, q, history: history)
                turns[turns.count - 1].a = a
            } catch {
                turns.removeLast()
                question = q
                self.error = error.localizedDescription
            }
        }
    }
}
