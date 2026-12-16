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
    @State private var path: [Route] = []
    @State private var search = ""
    @State private var showStart = false
    @State private var showSettings = false
    @State private var showLive = false
    @State private var collapsed: Set<String> = []
    @State private var session = RecordingSession.shared
    @State private var router = AppRouter.shared
    @State private var newYear = false
    @State private var yearName = ""

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if search.isEmpty {
                    if session.isRecording, let l = session.lecture {
                        Section {
                            Button { showLive = true } label: { RecordingRow(lecture: l) }
                        }
                    }
                    let week = lectures.filter { $0.started > .now.addingTimeInterval(-7 * 86400) && $0.state != .recording }.prefix(6)
                    if !week.isEmpty {
                        Section(isExpanded: weekOpen) {
                            ForEach(Array(week)) { l in
                                NavigationLink(value: Route.lecture(l.id)) { LectureRow(lecture: l, showSubject: true) }
                                    .listRowBackground(Color.clear)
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
                } else {
                    SearchResults(query: search, lectures: lectures)
                }
            }
            .listStyle(.sidebar)
            .page()
            .navigationTitle("Chalk")
            // no app name on screen: the bar holds only settings, like other apps' home screens
            .toolbarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Classes, transcripts, notes")
            .searchToolbarBehavior(.minimize)
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .subject(let id): SubjectView(storeID: id)
                case .lecture(let id): LectureView(id: id)
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarTrailing) {
                  HStack(spacing: 0) {
                    NavigationLink { FlaggedView(lectures: lectures) } label: {
                        Image(systemName: "flag")
                    }
                    .accessibilityLabel("Flagged")
                    .frame(width: 38)
                    Menu {
                        Button("New school year", systemImage: "calendar.badge.plus") { newYear = true }
                        Button("Settings", systemImage: "gearshape") { showSettings = true }
                    } label: {
                        Image(systemName: "gearshape")
                    } primaryAction: {
                        showSettings = true
                    }
                    .accessibilityLabel("Settings")
                    .frame(width: 38)
                  }
                }
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button {
                        if session.isRecording { showLive = true } else { showStart = true }
                    } label: {
                        Image(systemName: session.isRecording ? "waveform" : "plus")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(session.isRecording ? .red : Color(.label))
                    .foregroundStyle(session.isRecording ? Color.white : Color(.systemBackground))
                    .accessibilityLabel(session.isRecording ? "Recording" : "New recording")
                }
            }
            .sheet(isPresented: $showStart) {
                StartSheet { lecture in
                    showStart = false
                    showLive = true
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(isPresented: $showLive) { LiveView() }
            .alert("New school year", isPresented: $newYear) {
                TextField("Name", text: $yearName)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    let n = yearName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { ctx.insert(SchoolYear(name: n)); try? ctx.save() }
                    yearName = ""
                }
            }
            .onChange(of: router.showLive) { _, on in
                if on { showLive = true; router.showLive = false }
            }
            .onChange(of: router.open) { _, id in
                if let id { path = [.lecture(id)]; router.open = nil }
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
        case "start": showStart = true
        case "live": showLive = true
        case "settings", "dev": showSettings = true
        case "subject", "subject-select", "study", "study-guide": if let db { path = [.subject(db.persistentModelID.storeID)] }
        case "lecture", "lecture-edit", "lecture-notes", "lecture-notes-edit", "lecture-change", "ask", "notes-image", "flashcards", "flashcards-answer": path = [.lecture("demo-main")]
        case "lecture-transcribing": path = [.lecture("demo-busy")]
        case "search": search = "partial"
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

/// Every moment flagged during class, newest class first, with what was being said then.
struct FlaggedView: View {
    let lectures: [Lecture]

    var body: some View {
        let flagged = lectures.filter { !$0.marks.isEmpty }
        List {
            ForEach(flagged) { l in
                let lines = LectureFiles(id: l.id).loadPieces().flatMap(\.lines)
                Section {
                    ForEach(l.marks.sorted(), id: \.self) { t in
                        NavigationLink(value: Route.lecture(l.id)) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(t.clock).font(.subheadline.monospacedDigit()).foregroundStyle(.red)
                                Text(lines.last { $0.t <= t + 1 }?.text ?? "Flagged")
                                    .lineLimit(2)
                            }
                        }
                    }
                } header: {
                    Text("\(l.subject?.name ?? "Class") · \(l.displayTitle)").textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .page()
        .overlay {
            if flagged.isEmpty {
                ContentUnavailableView("No Flags", systemImage: "flag",
                                       description: Text("Flag a moment while recording to find it here."))
            }
        }
        .navigationTitle("Flagged")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SearchResults: View {
    let query: String
    let lectures: [Lecture]

    var body: some View {
        let q = query.lowercased()
        let hits: [(Lecture, String?)] = lectures.compactMap { l in
            if (l.subject?.name ?? "").lowercased().contains(q) || l.displayTitle.lowercased().contains(q) {
                return (l, nil)
            }
            let files = LectureFiles(id: l.id)
            if let line = files.loadPieces().flatMap(\.lines).first(where: { $0.text.lowercased().contains(q) }) {
                return (l, line.text)
            }
            // then the notes: the line that mentions it, without its markdown marks
            let hit = (files.notes ?? "").split(separator: "\n").first { $0.lowercased().contains(q) }
            return hit.map { (l, String($0).trimmingCharacters(in: CharacterSet(charactersIn: "#>-*:! \t"))) }
        }
        if hits.isEmpty {
            ContentUnavailableView.search(text: query)
        }
        ForEach(hits, id: \.0.id) { l, snippet in
            NavigationLink(value: Route.lecture(l.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    LectureRow(lecture: l, showSubject: true)
                    if let snippet {
                        Text(snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
    }
}
