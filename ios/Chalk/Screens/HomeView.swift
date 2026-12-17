import SwiftData
import SwiftUI

enum Route: Hashable {
    case subject(String)
    case lecture(String)
}

struct HomeView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \SchoolYear.created, order: .reverse) private var years: [SchoolYear]
    @Query(sort: \Lecture.started, order: .reverse) private var lectures: [Lecture]
    @State private var nav = Nav.shared
    @State private var collapsed: Set<String> = []
    @State private var newYear = false
    @State private var moving: Lecture?
    @State private var yearName = ""

    var body: some View {
        NavigationStack(path: $nav.classesPath) {
            List {
                let week = lectures.filter { $0.started > .now.addingTimeInterval(-7 * 86400) && $0.state != .recording }.prefix(6)
                if !week.isEmpty {
                    Section(isExpanded: weekOpen) {
                        ForEach(Array(week)) { l in
                            NavigationLink(value: Route.lecture(l.id)) { LectureRow(lecture: l, showSubject: true) }
                                .listRowBackground(Color.clear)
                                .contextMenu {
                                    Button("Move to…", systemImage: "folder") { moving = l }
                                }
                        }
                    } header: {
                        Text("This Week")
                    }
                }
                ForEach(years) { year in
                    Section(isExpanded: expanded(year)) {
                        let subs = year.subjects.sorted { $0.lastUsed > $1.lastUsed }
                        ForEach(subs) { s in
                            NavigationLink(value: Route.subject(s.persistentModelID.storeID)) {
                                LabeledContent(s.name, value: "\(s.lectures.count)")
                            }
                            .contextMenu { moveMenu(s) }
                            .listRowBackground(Color.clear)
                        }
                        if subs.isEmpty {
                            Text("No subjects").foregroundStyle(.secondary)
                                .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(year.name)
                    }
                }
            }
            .listStyle(.sidebar)
            .page()
            // room for the tab bar and record button over the end of the list
            .contentMargins(.bottom, 100, for: .scrollContent)
            .navigationTitle("Classes")
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .subject(let id): SubjectView(storeID: id)
                case .lecture(let id): LectureView(id: id)
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Search", systemImage: "magnifyingglass") { nav.showSearch = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New school year", systemImage: "calendar.badge.plus") { newYear = true }
                        Button("Settings", systemImage: "gearshape") { nav.showSettings = true }
                    } label: {
                        Image(systemName: "gearshape")
                    } primaryAction: {
                        nav.showSettings = true
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(item: $moving) { l in
                MoveSheet(years: years, current: l.term) { term in
                    l.term = term
                    try? ctx.save()
                }
            }
            .alert("New school year", isPresented: $newYear) {
                TextField("Name", text: $yearName)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    let n = yearName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { ctx.insert(SchoolYear(name: n)); try? ctx.save() }
                    yearName = ""
                }
            }
            .onAppear(perform: demoRoute)
        }
    }

    private var weekOpen: Binding<Bool> {
        Binding(get: { !collapsed.contains("week") }, set: { if $0 { collapsed.remove("week") } else { collapsed.insert("week") } })
    }

    private func expanded(_ y: SchoolYear) -> Binding<Bool> {
        let key = y.persistentModelID.storeID
        let isFirst = years.first?.persistentModelID == y.persistentModelID
        return Binding(
            get: { isFirst ? !collapsed.contains(key) : collapsed.contains("open-" + key) },
            set: { open in
                if isFirst {
                    if open { collapsed.remove(key) } else { collapsed.insert(key) }
                } else {
                    if open { collapsed.insert("open-" + key) } else { collapsed.remove("open-" + key) }
                }
            })
    }

    @ViewBuilder
    private func moveMenu(_ s: Subject) -> some View {
        Menu("Move to", systemImage: "folder") {
            ForEach(years.filter { $0.persistentModelID != s.year?.persistentModelID }) { y in
                Button(y.name) { s.year = y; try? ctx.save() }
            }
        }
    }

    private func demoRoute() {
        guard Demo.isOn || Demo.e2e else { return }
        let db = years.flatMap(\.subjects).first { $0.name.hasPrefix("IT 212") }
        switch Demo.screen {
        case "start", "start-now": nav.showStart = true
        case "live": nav.showLive = true
        case "settings", "dev": nav.showSettings = true
        case "search": nav.showSearch = true
        case "subject", "subject-select", "schedule", "study", "study-guide", "study-hub": if let db { nav.classesPath = [.subject(db.persistentModelID.storeID)] }
        case "lecture", "lecture-edit", "speakers", "lecture-notes", "lecture-notes-edit", "lecture-change", "ask", "notes-image", "flashcards", "flashcards-answer", "quiz", "quiz-question", "quiz-answer", "quiz-done", "teach", "teach-summary", "dump", "dump-result", "recap", "materials", "my-notes": nav.classesPath = [.lecture("demo-main")]
        case "lecture-transcribing": nav.classesPath = [.lecture("demo-busy")]
        case "review", "practice", "practice-answer", "cards": nav.tab = .review
        default: break
        }
    }
}

extension PersistentIdentifier {
    /// A stable string for navigation.
    var storeID: String {
        (try? JSONEncoder().encode(self)).map { $0.base64EncodedString() } ?? ""
    }

    init?(storeID: String) {
        guard let d = Data(base64Encoded: storeID),
              let id = try? JSONDecoder().decode(PersistentIdentifier.self, from: d) else { return nil }
        self = id
    }
}

struct RecordingRow: View {
    let lecture: Lecture

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack {
                Image(systemName: "record.circle").foregroundStyle(.red).symbolEffect(.pulse)
                Text(lecture.subject?.name ?? "Class").foregroundStyle(.primary)
                Spacer()
                Text(ctx.date.timeIntervalSince(lecture.started).clock)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct LectureRow: View {
    let lecture: Lecture
    var showSubject = false

    var body: some View {
        // a list can draw a row once more after its class was deleted: draw nothing then
        if lecture.isGone { EmptyView() } else { row }
    }

    private var row: some View {
        HStack(spacing: 14) {
            SessionWave(lecture: lecture)
            VStack(alignment: .leading, spacing: 2) {
                Text(showSubject ? (lecture.subject?.name ?? "Class") : lecture.displayTitle)
                    .lineLimit(1)
                switch lecture.state {
                case .recording:
                    Text("Recording").font(.subheadline).foregroundStyle(.red)
                case .transcribing:
                    Text("Transcribing \(lecture.piecesDone)/\(lecture.pieces)").font(.subheadline).foregroundStyle(.secondary)
                case .done:
                    if showSubject { Text(lecture.displayTitle).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 6)
            if !lecture.marks.isEmpty {
                Image(systemName: "flag.fill").font(.caption).foregroundStyle(.red)
                    .accessibilityLabel("Marked")
            }
            Text(lecture.duration.short).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

struct SearchResults: View {
    let query: String
    let lectures: [Lecture]
    let open: (String) -> Void

    private struct Hit: Identifiable {
        var id: String
        var lecture: Lecture
        var title: String
        var snippet: String?
    }

    private func find() -> (classes: [Hit], notes: [Hit], transcripts: [Hit], cards: [Hit]) {
        let q = query.lowercased()
        var classes: [Hit] = [], transcripts: [Hit] = [], notes: [Hit] = [], cards: [Hit] = []
        for l in lectures {
            if (l.subject?.name ?? "").lowercased().contains(q) || l.displayTitle.lowercased().contains(q) {
                classes.append(Hit(id: l.id, lecture: l, title: l.subject?.name ?? "Class", snippet: nil))
            }
            let files = LectureFiles(id: l.id)
            if let line = files.loadPieces().flatMap(\.lines).first(where: { $0.text.lowercased().contains(q) }) {
                transcripts.append(Hit(id: l.id + "t", lecture: l, title: l.subject?.name ?? "Class", snippet: line.text))
            }
            let md = files.notes ?? ""
            if let c = CardParse.cards(lectureID: l.id, md: md).first(where: { ($0.question + " " + $0.answer).lowercased().contains(q) }) {
                cards.append(Hit(id: l.id + "c", lecture: l, title: c.question, snippet: c.answer))
            }
            // the notes line that mentions it, without its markdown marks (cards are listed on their own)
            if let hit = md.split(separator: "\n").first(where: { $0.lowercased().contains(q) && !$0.contains("::") }) {
                notes.append(Hit(id: l.id + "n", lecture: l, title: l.subject?.name ?? "Class",
                                 snippet: String(hit).trimmingCharacters(in: CharacterSet(charactersIn: "#>-*:! \t"))))
            }
        }
        return (classes, notes, transcripts, cards)
    }

    var body: some View {
        let r = find()
        if r.classes.isEmpty && r.transcripts.isEmpty && r.notes.isEmpty && r.cards.isEmpty {
            ContentUnavailableView.search(text: query)
        }
        section("Classes", r.classes)
        section("Notes", r.notes)
        section("Transcripts", r.transcripts)
        section("Flashcards", r.cards)
    }

    @ViewBuilder
    private func section(_ name: String, _ hits: [Hit]) -> some View {
        if !hits.isEmpty {
            Section(name) {
                ForEach(hits) { h in
                    Button { open(h.lecture.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.title).lineLimit(2).foregroundStyle(.primary)
                                Text(h.lecture.displayTitle).font(.subheadline).foregroundStyle(.secondary)
                                if let s = h.snippet {
                                    Text(highlight(s)).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
        }
    }

    /// The searched words in the snippet, in the primary colour.
    private func highlight(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        var from = a.startIndex
        while let r = a[from...].range(of: query, options: .caseInsensitive) {
            a[r].foregroundColor = .primary
            a[r].font = .subheadline.weight(.semibold)
            from = r.upperBound
        }
        return a
    }
}
