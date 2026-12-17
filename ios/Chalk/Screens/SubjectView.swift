import SwiftData
import SwiftUI

struct SubjectView: View {
    let storeID: String
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SchoolYear.created, order: .reverse) private var years: [SchoolYear]
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var addingTerm = false
    @State private var renaming = false
    @State private var name = ""
    @State private var moving = false
    /// Terms the user folded.
    @State private var closedTerms: Set<String> = []
    @State private var confirmDelete = false
    @State private var studying = false
    @State private var guides: [StudyStore.Guide] = []
    @State private var openGuide: StudyStore.Guide?
    @State private var showHub = false
    @State private var showSchedule = false
    @State private var starting = false
    @State private var session = RecordingSession.shared
    @State private var search = ""

    private var subject: Subject? {
        guard let id = PersistentIdentifier(storeID: storeID) else { return nil }
        return years.flatMap(\.subjects).first { $0.persistentModelID == id }
    }

    var body: some View {
        if let s = subject {
            List(selection: $selection) {
              if !search.isEmpty {
                SearchResults(query: search, lectures: s.lectures.sorted { $0.started > $1.started }) { Nav.shared.classesPath.append(.lecture($0)) }
              } else {
                ForEach(s.sortedTerms.reversed()) { term in
                    Section(isExpanded: termOpen(term)) {
                        ForEach(term.sortedLectures) { l in
                            NavigationLink(value: Route.lecture(l.id)) { LectureRow(lecture: l) }
                                .tag(l.id)
                                .contextMenu {
                                    Button("Move to…", systemImage: "folder") { selection = [l.id]; moving = true }
                                    if RecordingSession.shared.lecture?.id != l.id {
                                        Button("Delete", systemImage: "trash", role: .destructive) { selection = [l.id]; confirmDelete = true }
                                    }
                                }
                                .swipeActions {
                                    Button("Move", systemImage: "folder") { selection = [l.id]; moving = true }
                                    if RecordingSession.shared.lecture?.id != l.id {
                                        // no destructive role: that would take the row away before the question is answered
                                        Button("Delete", systemImage: "trash") {
                                            selection = [l.id]
                                            confirmDelete = true
                                        }
                                        .tint(.red)
                                    }
                                }
                        }
                        if term.sortedLectures.isEmpty {
                            Text("No classes").foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(term.name)
                    }
                }
                Section {
                    NavigationLink {
                        ScheduleView(subject: s)
                    } label: {
                        LabeledContent("Schedule", value: s.schedule.isEmpty ? "None" : Timetable.summary(s.schedule))
                    }
                    NavigationLink {
                        WordListView(subject: s)
                    } label: {
                        LabeledContent("Word List", value: "\(s.words.count)")
                    }
                }
              }
            }
            .environment(\.editMode, $editMode)
            .searchable(text: $search, prompt: "This subject")
            .searchToolbarBehavior(.minimize)
            .listStyle(.sidebar)
            .page()
            .navigationTitle(s.name)
            .toolbar {
                if editMode.isEditing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { editMode = .inactive; selection = [] }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Move", systemImage: "folder") { moving = true }.disabled(selection.isEmpty)
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button("Study", systemImage: "book") { studying = true }
                            .disabled(selection.isEmpty || !NotesLink.isLinked)
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                            .disabled(selection.isEmpty)
                    }
                } else {
                    DefaultToolbarItem(kind: .search, placement: .bottomBar)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        // same as Home's button: a new recording for this subject, or back to the one running
                        Button {
                            if session.isRecording { AppRouter.shared.showLive = true } else { starting = true }
                        } label: {
                            Image(systemName: session.isRecording ? "waveform" : "plus")
                        }
                        .buttonStyle(.glassProminent)
                        .tint(session.isRecording ? .red : Color(.label))
                        .foregroundStyle(session.isRecording ? Color.white : Color(.systemBackground))
                        .accessibilityLabel(session.isRecording ? "Recording" : "New recording")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                      // one glass shape, the two icons close together
                      HStack(spacing: 0) {
                        Button("Study", systemImage: "book.closed") { showHub = true }
                            .disabled(!NotesLink.isLinked || s.lectures.isEmpty)
                            .frame(width: 38)
                        Menu {
                            Button("Select", systemImage: "checkmark.circle") { editMode = .active }
                            Button("New Term", systemImage: "plus") { addingTerm = true }
                            Button("Rename", systemImage: "pencil") { name = s.name; renaming = true }
                            Menu("Move to", systemImage: "calendar") {
                                ForEach(years) { y in
                                    Button(y.name) { s.year = y; try? ctx.save() }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .frame(width: 38)
                      }
                    }
                }
            }
            .sheet(isPresented: $starting) {
                StartSheet(preset: s) { _ in
                    starting = false
                    AppRouter.shared.showLive = true
                }
                .presentationDetents([.medium, .large])
            }
            .alert("New term", isPresented: $addingTerm) {
                TextField("Prelim, Midterm, Finals…", text: $name)
                Button("Cancel", role: .cancel) { name = "" }
                Button("Add") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { ctx.insert(Term(name: n, subject: s)); try? ctx.save() }
                    name = ""
                }
            }
            .alert("Rename", isPresented: $renaming) {
                TextField("Subject", text: $name)
                Button("Cancel", role: .cancel) { name = "" }
                Button("Save") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { s.name = n; try? ctx.save() }
                    name = ""
                }
            }
            .sheet(isPresented: $moving) {
                MoveSheet(years: years) { term in
                    for l in s.lectures where selection.contains(l.id) { l.term = term }
                    try? ctx.save()
                    selection = []
                    editMode = .inactive
                }
            }
            .confirmationDialog(selection.count == 1 ? "Delete this class?" : "Delete \(selection.count) classes?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    for l in s.lectures where selection.contains(l.id) { ClassDelete.run(l, ctx: ctx) }
                    selection = []
                    editMode = .inactive
                }
                Button("Cancel", role: .cancel) { if !editMode.isEditing { selection = [] } }
            } message: {
                Text("The recording, transcript and notes are removed from this iPhone.")
            }
            .sheet(isPresented: $studying) {
                StudySheet(subject: s, preselected: editMode.isEditing ? Array(selection) : []) { g in
                    guides = StudyStore.list(s.name)
                    selection = []
                    editMode = .inactive
                    openGuide = g
                }
            }
            .navigationDestination(item: $openGuide) { g in StudyGuideView(subject: s.name, guide: g) }
            .navigationDestination(isPresented: $showHub) { StudyHubView(subject: s) }
            .navigationDestination(isPresented: $showSchedule) { ScheduleView(subject: s) }
            .onAppear {
                guides = StudyStore.list(s.name)
                if Demo.isOn && guides.isEmpty {
                    guides = [.init(id: "demo-guide", title: "Midterm", created: .now.addingTimeInterval(-86400))]
                }
                if Demo.screen == "study" { studying = true }
                if Demo.screen == "study-hub" { showHub = true }
                if Demo.screen == "schedule" { showSchedule = true }
                if Demo.screen == "study-guide" { openGuide = guides.first }
                if Demo.screen == "subject-select", let first = s.lectures.first {
                    editMode = .active
                    selection = [first.id]
                }
            }
        } else {
            ContentUnavailableView("Subject deleted", systemImage: "trash")
        }
    }

    private func termOpen(_ t: Term) -> Binding<Bool> {
        let key = t.cardKey
        return Binding(get: { !closedTerms.contains(key) },
                       set: { on in if on { closedTerms.remove(key) } else { closedTerms.insert(key) } })
    }
}

/// Pick where classes go: a subject (its latest term) or one of its terms.
struct MoveSheet: View {
    let years: [SchoolYear]
    var current: Term? = nil
    var onPick: (Term) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx

    var body: some View {
        NavigationStack {
            List {
                ForEach(years) { y in
                    Section(y.name) {
                        ForEach(y.subjects.sorted { $0.name < $1.name }) { s in
                            Button { pick(s.latestTerm ?? newTerm(s)) } label: {
                                HStack {
                                    Text(s.name).foregroundStyle(.primary)
                                    Spacer()
                                    if s.terms.count <= 1, current != nil, current?.subject?.persistentModelID == s.persistentModelID {
                                        Image(systemName: "checkmark").foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if s.terms.count > 1 {
                                ForEach(s.sortedTerms.reversed()) { t in
                                    Button { pick(t) } label: {
                                        HStack {
                                            Text(t.name).foregroundStyle(.secondary)
                                            Spacer()
                                            if current?.persistentModelID == t.persistentModelID {
                                                Image(systemName: "checkmark").foregroundStyle(.secondary)
                                            }
                                        }
                                        .padding(.leading, 18)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
            }
        }
    }

    private func pick(_ t: Term) {
        onPick(t)
        dismiss()
    }

    private func newTerm(_ s: Subject) -> Term {
        let t = Term(name: "Prelim", subject: s)
        ctx.insert(t)
        return t
    }
}

struct WordListView: View {
    @Bindable var subject: Subject
    @Environment(\.modelContext) private var ctx
    @State private var new = ""
    @State private var help = false

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a name or term", text: $new)
                        .onSubmit(add)
                    Button("Add", systemImage: "plus", action: add)
                        .labelStyle(.iconOnly)
                        .disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                ForEach(subject.words, id: \.self) { Text($0) }
                    .onDelete { subject.words.remove(atOffsets: $0); try? ctx.save() }
            }
        }
        .listStyle(.plain)
        .page()
        .navigationTitle("Word List")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("What's this?", systemImage: "questionmark.circle") { help = true }
                    .popover(isPresented: $help) {
                        Text("Names and terms from this subject, like your professor's name or technical words. Transcripts spell them the way you write them here.")
                            .font(.subheadline)
                            .frame(width: 260)
                            .padding()
                            .presentationCompactAdaptation(.popover)
                    }
            }
        }
    }

    private func add() {
        let w = new.trimmingCharacters(in: .whitespaces)
        new = ""
        guard !w.isEmpty, !subject.words.contains(w) else { return }
        subject.words.append(w)
        try? ctx.save()
    }
}
