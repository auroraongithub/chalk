import SwiftUI
import UserNotifications

/// Brain Dump: write (or dictate) everything you remember without looking, then see what you got, what was
/// vague and what you missed, with a card for each gap.
struct BrainDumpView: View {
    let title: String
    let subject: String
    /// The classes it covers, oldest first.
    let lectures: [Lecture]
    @Environment(\.dismiss) private var dismiss

    struct Point: Identifiable {
        let id = UUID()
        var point: String
        var status: String  // got, partly, missed
        var card: (String, String)?
        var lectureID: String?
    }

    @State private var topic = ""
    @State private var text = ""
    @State private var checking = false
    @State private var points: [Point]?
    @State private var added: Int?
    @State private var error: String?
    @State private var job: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var draftKey: String { "dump-draft-" + lectures.map(\.id).joined(separator: ",") }
    private var ready: Bool { !lectures.isEmpty && lectures.allSatisfy { $0.state == .done } }

    /// The notes' main headings, to dump about one topic instead of everything.
    private var topics: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for l in lectures {
            for line in (Demo.isOn ? Demo.notes : LectureFiles(id: l.id).notes ?? "").components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("## ") else { continue }
                var h = String(t.dropFirst(3))
                if let b = h.range(of: " {") { h = String(h[..<b.lowerBound]) }
                h = h.trimmingCharacters(in: .whitespaces)
                if !h.isEmpty, h.lowercased() != "flashcards", seen.insert(h).inserted { out.append(h) }
            }
        }
        return Array(out.prefix(30))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let points { result(points) } else { writing }
            }
            .navigationTitle("Brain Dump")
            .navigationSubtitle(topic.isEmpty ? title : topic)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { job?.cancel(); save(); dismiss() }
                }
                if points == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if checking {
                            ProgressView()
                        } else {
                            Button("Check", systemImage: "checkmark") { check() }
                                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || !ready || !NotesLink.isLinked)
                        }
                    }
                }
            }
        }
        .onAppear {
            if Demo.isOn { demo(); return }
            text = UserDefaults.standard.string(forKey: draftKey) ?? ""
            focused = true
        }
    }

    // MARK: writing

    private var writing: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !topics.isEmpty {
                Menu {
                    Picker("Topic", selection: $topic) {
                        Text("Everything").tag("")
                        ForEach(topics, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(topic.isEmpty ? "Everything" : topic).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            TextEditor(text: $text)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 15)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Everything you remember, in any order. Don't look at your notes.")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .onChange(of: text) { save() }
            if let error {
                Text(error).foregroundStyle(.red).padding(.horizontal, 20).padding(.bottom, 8)
            } else if !ready {
                Text("Checking works once the transcript is done.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 8)
            }
        }
        .background(Color(.systemBackground))
        .disabled(checking)
    }

    private func save() {
        guard !Demo.isOn else { return }
        UserDefaults.standard.set(text.isEmpty ? nil : text, forKey: draftKey)
    }

    private func check() {
        focused = false
        checking = true
        error = nil
        job = Task {
            defer { checking = false }
            do {
                let r = try await NotesSync.shared.tool("dump", ids: lectures.map(\.id), subject: subject, ["text": text, "topic": topic])
                let ps = (r["points"] as? [[String: Any]] ?? []).compactMap { o -> Point? in
                    guard let p = o["point"] as? String, let st = o["status"] as? String else { return nil }
                    return Point(point: p, status: st, card: Flashcard.split(o["card"] as? String ?? ""),
                                 lectureID: o["class"] as? String ?? lectures.last?.id)
                }
                withAnimation(.smooth) { points = ps }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: result

    private func result(_ ps: [Point]) -> some View {
        let got = ps.filter { $0.status == "got" }.count
        let cards = ps.filter { $0.status != "got" && $0.card != nil && $0.lectureID != nil }
        return List {
            Section {
                VStack(spacing: 6) {
                    Text("\(got) of \(ps.count)")
                        .font(.system(size: 44, weight: .bold, design: .serif))
                    Text("points remembered").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }
            group("Missed", "xmark", ps.filter { $0.status == "missed" })
            group("Vague", "circle.lefthalf.filled", ps.filter { $0.status == "partly" })
            group("Remembered", "checkmark", ps.filter { $0.status == "got" })
        }
        .listStyle(.insetGrouped)
        .page()
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button {
                    UserDefaults.standard.removeObject(forKey: draftKey)
                    text = ""
                    added = nil
                    withAnimation(.smooth) { points = nil }
                } label: {
                    Text("Again").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                if !cards.isEmpty {
                    Button { add(cards) } label: {
                        Text(added.map { "Added \($0) Cards" } ?? "Add \(cards.count) Cards")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .inkProminent()
                    .disabled(added != nil)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private func group(_ name: String, _ icon: String, _ ps: [Point]) -> some View {
        if !ps.isEmpty {
            Section(name) {
                ForEach(ps) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(p.point, systemImage: icon).labelStyle(Tight())
                        if let c = p.card, p.status != "got" {
                            Text(c.0 + " — " + c.1).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 28)
                        }
                    }
                }
            }
        }
    }

    private func add(_ ps: [Point]) {
        var n = 0
        for (lid, g) in Dictionary(grouping: ps, by: { $0.lectureID! }) {
            n += Demo.isOn ? g.count : ReviewStore.shared.add(g.compactMap(\.card), to: lid)
        }
        UserDefaults.standard.removeObject(forKey: draftKey)
        withAnimation { added = n }
    }

    private func demo() {
        text = "Normalization is so each fact is only stored once. 1NF means one value per cell, no repeating groups like the phone numbers column. 2NF is about the key, every column depends on the key. There's a quiz on Friday I think."
        if Demo.screen == "dump-result" {
            points = [
                Point(point: "Partial dependency: a column depending on part of a composite key", status: "missed",
                      card: ("What is a partial dependency?", "A non-key column that depends on only part of a composite key"), lectureID: "demo-main"),
                Point(point: "3NF removes transitive dependencies", status: "missed",
                      card: ("What does 3NF remove?", "Transitive dependencies"), lectureID: "demo-main"),
                Point(point: "2NF: every non-key column depends on the whole key", status: "partly",
                      card: ("What does 2NF require?", "Every non-key column depends on the whole key"), lectureID: "demo-main"),
                Point(point: "Why normalize: each fact stored once", status: "got"),
                Point(point: "1NF: one value per cell, no repeating groups", status: "got"),
                Point(point: "Quiz on 1NF and 2NF this Friday", status: "got"),
            ]
        }
    }
}

/// When to offer a brain dump: right after a class ends, and a reminder a few hours later. Both can be off.
enum BrainDump {
    static var afterClass: Bool { UserDefaults.standard.object(forKey: "dump-after") as? Bool ?? true }
    static var remind: Bool { UserDefaults.standard.object(forKey: "dump-remind") as? Bool ?? true }

    @MainActor
    static func classEnded(_ l: Lecture) {
        guard l.duration > 10 * 60 else { return }  // not for a quick test
        if afterClass { AppRouter.shared.dump = l.id }
        if remind {
            let c = UNMutableNotificationContent()
            c.title = "Brain dump: \(l.subject?.name ?? "class")"
            c.body = "What do you remember from today's class?"
            c.userInfo = ["dump": l.id]
            let t = UNTimeIntervalNotificationTrigger(timeInterval: 3 * 3600, repeats: false)
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "dump-" + l.id, content: c, trigger: t))
        }
    }
}
