import SwiftUI

/// One quiz question from the notes server.
struct QuizItem: Identifiable, Hashable {
    enum Kind: String { case mc, tf, short }
    let id = UUID()
    var kind: Kind
    var q: String
    var options: [String] = []
    var right = 0            // mc: the right option
    var truth = false        // tf
    var model = ""           // short: the model answer
    var why = ""
    var lectureID: String?
    var at: Double?

    init?(_ o: [String: Any]) {
        guard let k = Kind(rawValue: o["kind"] as? String ?? ""), let q = o["q"] as? String, !q.isEmpty else { return nil }
        kind = k
        self.q = q
        why = o["why"] as? String ?? ""
        lectureID = o["class"] as? String
        at = (o["at"] as? NSNumber)?.doubleValue
        switch k {
        case .mc:
            options = o["options"] as? [String] ?? []
            right = (o["answer"] as? NSNumber)?.intValue ?? 0
            guard options.count >= 2, options.indices.contains(right) else { return nil }
        case .tf: truth = (o["answer"] as? NSNumber)?.boolValue ?? false
        case .short: model = o["answer"] as? String ?? ""
        }
    }

    init(kind: Kind, q: String, options: [String] = [], right: Int = 0, truth: Bool = false, model: String = "", why: String) {
        self.kind = kind; self.q = q; self.options = options; self.right = right; self.truth = truth; self.model = model; self.why = why
    }
}

/// A quiz over some classes: pick how many questions, answer one at a time, see what was missed.
struct QuizView: View {
    let title: String
    let subject: String
    /// The classes it covers, oldest first.
    let lectures: [Lecture]
    @Environment(\.dismiss) private var dismiss

    enum Phase { case setup, making, asking, done }
    @State private var phase: Phase = .setup
    @State private var count = 10
    @State private var focus = ""
    @State private var items: [QuizItem] = []
    @State private var i = 0
    @State private var picked: Int?          // mc option, or tf as 1 (true) / 0 (false)
    @State private var typed = ""
    @State private var verdict: String?      // short answers: right, partly, wrong
    @State private var note = ""
    @State private var grading = false
    @State private var results: [Bool] = []
    @State private var error: String?
    @State private var job: Task<Void, Never>?
    @FocusState private var typing: Bool

    private var item: QuizItem? { items.indices.contains(i) ? items[i] : nil }
    private var answered: Bool { picked != nil || verdict != nil }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .setup: setup
                case .making: making
                case .asking: if let item { question(item) }
                case .done: summary
                }
            }
            .navigationTitle(phase == .asking ? "\(i + 1) of \(items.count)" : "Quiz")
            .navigationSubtitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { job?.cancel(); dismiss() }
                }
            }
        }
        .onAppear(perform: demo)
    }

    // MARK: setup

    private var setup: some View {
        Form {
            Section {
                Picker("Questions", selection: $count) {
                    Text("5").tag(5)
                    Text("10").tag(10)
                    Text("20").tag(20)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Questions")
            }
            Section {
                TextField("Focus, like only normalization", text: $focus, axis: .vertical)
            }
            Section {
                ForEach(lectures) { l in
                    HStack(spacing: 14) {
                        SessionWave(lecture: l)
                        Text(l.displayTitle)
                    }
                }
            } header: {
                Text(lectures.count == 1 ? "From This Class" : "From \(lectures.count) Classes")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .page()
        .safeAreaInset(edge: .bottom) {
            Button { start() } label: {
                Text("Start").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .inkProminent()
            .padding(.horizontal, 20)
            .disabled(lectures.isEmpty || !NotesLink.isLinked)
        }
    }

    private var making: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Writing \(count) questions…").foregroundStyle(.secondary)
            Button("Stop", role: .cancel) { job?.cancel(); phase = .setup }
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start() {
        error = nil
        phase = .making
        job = Task {
            do {
                let r = try await NotesSync.shared.tool("quiz", ids: lectures.map(\.id), subject: subject,
                                                        ["count": count, "focus": focus])
                let qs = (r["questions"] as? [[String: Any]] ?? []).compactMap(QuizItem.init)
                guard !qs.isEmpty else { throw NotesError.message("Couldn't make questions from these classes.") }
                items = qs
                i = 0
                results = []
                reset()
                withAnimation(.smooth) { phase = .asking }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
                phase = .setup
            }
        }
    }

    // MARK: one question

    private func question(_ q: QuizItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProgressView(value: Double(i), total: Double(max(items.count, 1)))
                    .tint(Color(.label))
                Text(q.kind == .tf ? "True or false?" : q.kind == .short ? "In a sentence or two" : "Pick one")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(q.q)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                switch q.kind {
                case .mc:
                    VStack(spacing: 10) {
                        ForEach(Array(q.options.enumerated()), id: \.offset) { n, o in
                            option(o, n: n, right: n == q.right)
                        }
                    }
                case .tf:
                    HStack(spacing: 10) {
                        option("True", n: 1, right: q.truth)
                        option("False", n: 0, right: !q.truth)
                    }
                case .short:
                    shortAnswer(q)
                }
                if answered { explanation(q) }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .padding(20)
            .animation(.smooth, value: answered)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if answered {
                Button { next() } label: {
                    Text(i + 1 < items.count ? "Next" : "See Results").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .inkProminent()
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func option(_ text: String, n: Int, right: Bool) -> some View {
        let chosen = picked == n
        let shown = picked != nil
        let color: Color = shown && right ? .green : shown && chosen ? .red : .primary
        return Button {
            guard picked == nil else { return }
            picked = n
            results.append(right)
            Haptics.tap(right)
        } label: {
            HStack(spacing: 12) {
                Text(text).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if shown && (right || chosen) {
                    Image(systemName: right ? "checkmark" : "xmark").fontWeight(.semibold)
                }
            }
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemFill).opacity(shown && !right && !chosen ? 0.5 : 1), in: .rect(cornerRadius: 18))
            .overlay {
                if shown && (right || chosen) {
                    RoundedRectangle(cornerRadius: 18).strokeBorder(color, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!shown)
    }

    @ViewBuilder
    private func shortAnswer(_ q: QuizItem) -> some View {
        TextField("Your answer", text: $typed, axis: .vertical)
            .lineLimit(3...8)
            .focused($typing)
            .padding(14)
            .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 18))
            .disabled(verdict != nil || grading)
        if verdict == nil {
            HStack {
                Button("Don't Know") {
                    verdict = "wrong"
                    note = ""
                    results.append(false)
                }
                .buttonStyle(.glass)
                Spacer()
                if grading { ProgressView() }
                Button("Check") { check(q) }
                    .inkProminent()
                    .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || grading)
            }
        }
    }

    private func check(_ q: QuizItem) {
        typing = false
        grading = true
        error = nil
        Task {
            defer { grading = false }
            do {
                let ids = q.lectureID.map { [$0] } ?? lectures.map(\.id)
                let r = Demo.isOn ? ["verdict": "partly", "note": "Right idea; also say it removes partial dependencies."]
                    : try await NotesSync.shared.tool("grade", ids: ids, subject: subject, ["q": q.q, "model": q.model, "answer": typed])
                let v = r["verdict"] as? String ?? "partly"
                note = r["note"] as? String ?? ""
                verdict = v
                results.append(v == "right")
                Haptics.tap(v == "right")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func explanation(_ q: QuizItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let verdict {
                Label(verdict == "right" ? "Right" : verdict == "partly" ? "Partly right" : "Not quite",
                      systemImage: verdict == "right" ? "checkmark" : verdict == "partly" ? "circle.lefthalf.filled" : "xmark")
                    .font(.headline)
                    .foregroundStyle(verdict == "right" ? .green : verdict == "partly" ? .orange : .red)
                if !note.isEmpty { Text(note) }
                if !q.model.isEmpty { Text(q.model).foregroundStyle(.secondary) }
            } else if !q.why.isEmpty {
                Text(q.why)
            }
            if let place = place(q) {
                Text(place).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// "Dec 3 · 12:34", where the answer was said.
    private func place(_ q: QuizItem) -> String? {
        guard let id = q.lectureID, let l = lectures.first(where: { $0.id == id }) else { return nil }
        var s = l.displayTitle
        if let at = q.at { s += " · " + Duration.seconds(at).formatted(.time(pattern: at >= 3600 ? .hourMinuteSecond : .minuteSecond)) }
        return s
    }

    private func reset() {
        picked = nil
        typed = ""
        verdict = nil
        note = ""
        error = nil
    }

    private func next() {
        if i + 1 < items.count {
            withAnimation(.smooth) { i += 1; reset() }
        } else {
            withAnimation(.smooth) { phase = .done }
        }
    }

    // MARK: results

    private var summary: some View {
        let score = results.filter { $0 }.count
        let missed = items.indices.filter { $0 < results.count && !results[$0] }
        return List {
            Section {
                VStack(spacing: 6) {
                    Text("\(score) of \(items.count)")
                        .font(.system(size: 44, weight: .bold, design: .serif))
                    Text(score == items.count ? "All right" : "\(missed.count) to look at again")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }
            if !missed.isEmpty {
                Section("Missed") {
                    ForEach(missed, id: \.self) { n in
                        let q = items[n]
                        VStack(alignment: .leading, spacing: 4) {
                            Text(q.q).font(.body.weight(.medium))
                            Text(answerText(q)).foregroundStyle(.secondary)
                            if let p = place(q) { Text(p).font(.footnote).foregroundStyle(.tertiary) }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .page()
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button { phase = .setup } label: {
                    Text("New Quiz").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                Button { dismiss() } label: {
                    Text("Done").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .inkProminent()
            }
            .padding(.horizontal, 20)
        }
    }

    private func answerText(_ q: QuizItem) -> String {
        switch q.kind {
        case .mc: q.options[q.right]
        case .tf: q.truth ? "True" : "False"
        case .short: q.model
        }
    }

    // MARK: demo

    private func demo() {
        guard Demo.isOn, items.isEmpty, Demo.screen.hasPrefix("quiz") else { return }
        items = Demo.quiz
        switch Demo.screen {
        case "quiz-question": phase = .asking
        case "quiz-answer": phase = .asking; picked = 2; results = [false]
        case "quiz-done": phase = .done; results = [true, false, true, true, false]
        default: break
        }
    }
}

enum Haptics {
    static func tap(_ good: Bool) {
        UINotificationFeedbackGenerator().notificationOccurred(good ? .success : .error)
    }
}
