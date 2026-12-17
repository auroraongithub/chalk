import SwiftData
import SwiftUI

/// Which tab is open and where each tab has navigated; shared so search, shortcuts and demo routes can move around.
@MainActor
@Observable
final class Nav {
    static let shared = Nav()
    enum Tab { case classes, review }
    var tab: Tab = .classes
    var classesPath: [Route] = []
    var reviewPath: [ReviewRoute] = []
    var showStart = false
    var showLive = false
    var showSettings = false
    var showSearch = false
    /// Picked in the + sheet when it opens (a class reminder, a subject's page); otherwise the timetable decides.
    var startSubject: Subject?

    /// The bottom bar hides once a tab has opened something (a class has its own bar at the bottom).
    var barVisible: Bool { tab == .classes ? classesPath.isEmpty : reviewPath.isEmpty }

    func record() {
        if RecordingSession.shared.isRecording { showLive = true } else { showStart = true }
    }

    func open(_ lectureID: String) {
        tab = .classes
        classesPath = [.lecture(lectureID)]
    }
}

/// Two tabs (Classes, Review) and a record button, with search and settings at the top of both.
struct MainView: View {
    @Query private var subjects: [Subject]
    @State private var dumpLecture: Lecture?
    @State private var nav = Nav.shared
    @State private var session = RecordingSession.shared
    @State private var router = AppRouter.shared

    var body: some View {
        ZStack {
            HomeView()
                .opacity(nav.tab == .classes ? 1 : 0)
                .allowsHitTesting(nav.tab == .classes)
                .accessibilityHidden(nav.tab != .classes)
            ReviewView()
                .opacity(nav.tab == .review ? 1 : 0)
                .allowsHitTesting(nav.tab == .review)
                .accessibilityHidden(nav.tab != .review)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // the recording bar stays on every page, so the live screen is always one tap away
            if nav.barVisible || session.isRecording {
                VStack(spacing: 10) {
                    if session.isRecording, let l = session.lecture {
                        RecordingBar(lecture: l) { nav.showLive = true }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if nav.barVisible {
                        BottomBar()
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, nav.barVisible ? 4 : 0)
            }
        }
        .animation(.smooth(duration: 0.3), value: nav.barVisible)
        .animation(.smooth(duration: 0.3), value: session.isRecording)
        .sheet(isPresented: $nav.showStart, onDismiss: { nav.startSubject = nil }) {
            StartSheet(preset: nav.startSubject) { _ in
                nav.showStart = false
                nav.showLive = true
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $nav.showSettings) { SettingsView() }
        .sheet(isPresented: $nav.showSearch) { SearchSheet() }
        .fullScreenCover(isPresented: $nav.showLive) { LiveView() }
        .onAppear {
            StartRequest.shared.handler = {
                nav.showSettings = false
                nav.showSearch = false
                if session.isRecording { nav.showLive = true } else { nav.classesPath = []; nav.tab = .classes; nav.showStart = true }
            }
            if StartRequest.shared.pending {
                StartRequest.shared.pending = false
                StartRequest.shared.handler?()
            }
        }
        .onChange(of: router.showLive) { _, on in
            if on { nav.showLive = true; router.showLive = false }
        }
        .onChange(of: router.startKey) { _, key in
            guard let key else { return }
            router.startKey = nil
            nav.startSubject = subjects.first { $0.cardKey == key }
            nav.classesPath = []
            nav.tab = .classes
            nav.record()
        }
        .onAppear { Reminders.refresh(subjects) }
        .onChange(of: router.dump) { _, id in
            guard let id else { return }
            router.dump = nil
            // after the live screen has gone
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                dumpLecture = subjects.flatMap(\.lectures).first { $0.id == id }
            }
        }
        .sheet(item: $dumpLecture) { l in
            BrainDumpView(title: l.displayTitle, subject: l.subject?.name ?? "", lectures: [l])
        }
        .onChange(of: router.open) { _, id in
            if let id { nav.open(id); router.open = nil }
        }
    }
}

/// The tabs on the left and the record button on the right, on glass.
struct BottomBar: View {
    @State private var nav = Nav.shared
    @Namespace private var ns

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(alignment: .center) {
                HStack(spacing: 0) {
                    tab(.classes, "Classes", "waveform")
                    tab(.review, "Review", "rectangle.on.rectangle")
                }
                .padding(4)
                .glassEffect(.regular.interactive(), in: .capsule)
                Spacer(minLength: 12)
                Button { nav.record() } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 62, height: 62)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(Color(.label)).interactive(), in: .circle)
                .accessibilityLabel("New recording")
            }
        }
    }

    private func tab(_ t: Nav.Tab, _ title: String, _ symbol: String) -> some View {
        let on = nav.tab == t
        return Button {
            withAnimation(.smooth(duration: 0.25)) { nav.tab = t }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 19, weight: .regular)).frame(height: 24)
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .frame(width: 100, height: 54)
            .background {
                if on { Capsule().fill(Color.primary.opacity(0.07)).matchedGeometryEffect(id: "tab", in: ns) }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// While a class records: its subject and the running time, just above the tabs. Tap to open the live screen.
struct RecordingBar: View {
    let lecture: Lecture
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 10) {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Text(lecture.subject?.name ?? "Class")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(ctx.date.timeIntervalSince(lecture.started).clock)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.red)
                }
                .padding(.horizontal, 18)
                .frame(height: 44)
                .contentShape(.capsule)
            }
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Recording \(lecture.subject?.name ?? "class"), open")
    }
}

/// Searches every class: titles, transcripts, notes and flashcards. Picking a result opens its class.
struct SearchSheet: View {
    @Query(sort: \Lecture.started, order: .reverse) private var lectures: [Lecture]
    @Environment(\.dismiss) private var dismiss
    @State private var query = Demo.screen == "search" ? "partial" : ""
    @State private var searching = true

    var body: some View {
        NavigationStack {
            List {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResults(query: query, lectures: lectures) { id in
                        dismiss()
                        Nav.shared.open(id)
                    }
                }
            }
            .listStyle(.sidebar)
            .page()
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searching, prompt: "Classes, transcripts, notes, flashcards")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}
