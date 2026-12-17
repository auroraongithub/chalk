import SwiftData
import SwiftUI

/// A set of cards: everything, or one school year, subject, term or class.
struct CardScope: Hashable, Identifiable {
    /// "all", or a CardPlace group key ("y:…", "s:…", "t:…", "l:…").
    var key: String
    var title: String
    var id: String { key }

    func contains(_ place: CardPlace?) -> Bool {
        key == "all" || (place?.groups.contains(key) ?? false)
    }
}

enum ReviewRoute: Hashable {
    case cards(CardScope)
}

/// One round of practice. `cram` goes through every card in the set and leaves the schedule as it is.
struct PracticeRound: Identifiable {
    let id = UUID()
    var title: String
    var cards: [ReviewCard]
    var cram: Bool
}

/// The whole deck as the Review tab sees it: every card, where it sits, and which are due.
@MainActor
@Observable
final class Deck {
    static let shared = Deck()
    private(set) var cards: [ReviewCard] = []
    private(set) var places: [String: CardPlace] = [:]
    private(set) var due: Set<String> = []
    private(set) var tomorrow = 0
    private(set) var loaded = false

    func reload(_ lectures: [Lecture]) {
        let d = ReviewStore.deck(lectures)
        cards = d.cards
        places = d.places
        recount()
        loaded = true
    }

    func recount() {
        due = ReviewStore.shared.due(cards, places: places)
        tomorrow = ReviewStore.shared.dueTomorrow(cards, places: places)
    }

    func cards(in scope: CardScope) -> [ReviewCard] {
        cards.filter { scope.contains(places[$0.lectureID]) }
    }

    func dueCards(in scope: CardScope) -> [ReviewCard] {
        cards(in: scope).filter { due.contains($0.id) }
    }

    func isPaused(_ c: ReviewCard) -> Bool { ReviewStore.shared.isPaused(c, places[c.lectureID]) }
}

/// Flashcards from every class: what's due today, by school year, subject, term and class.
struct ReviewView: View {
    @Query(sort: \SchoolYear.created, order: .reverse) private var years: [SchoolYear]
    @Query(sort: \Lecture.started, order: .reverse) private var lectures: [Lecture]
    @State private var nav = Nav.shared
    @State private var deck = Deck.shared
    @State private var store = ReviewStore.shared
    @State private var sync = NotesSync.shared
    @State private var open: Set<String> = []
    /// Subjects and terms the user folded; everything else shows.
    @State private var closed: Set<String> = []
    @State private var round: PracticeRound?
    @State private var quiz: CardScope?
    @State private var dump: CardScope?

    var body: some View {
        NavigationStack(path: $nav.reviewPath) {
            List {
                header
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if deck.loaded && deck.cards.isEmpty {
                    ContentUnavailableView {
                        Label("No Flashcards", systemImage: "rectangle.on.rectangle")
                    } description: {
                        Text("Cards from your notes show up here.")
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(yearsWithCards) { y in
                    let key = "y:" + y.cardKey
                    Section(isExpanded: expanded(key, firstOpen: y.persistentModelID == yearsWithCards.first?.persistentModelID)) {
                        ForEach(subjects(y)) { s in
                            subjectRows(s)
                        }
                    } header: {
                        Text(y.name)
                            .contextMenu { menu(CardScope(key: key, title: y.name)) }
                    }
                }
            }
            .listStyle(.sidebar)
            .page()
            // room for the tab bar and record button over the end of the list
            .contentMargins(.bottom, 100, for: .scrollContent)
            .navigationTitle("Review")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Search", systemImage: "magnifyingglass") { nav.showSearch = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { nav.showSettings = true }
                }
            }
            .navigationDestination(for: ReviewRoute.self) { r in
                switch r {
                case .cards(let scope): CardsView(scope: scope) { round = $0 }
                }
            }
        }
        .sheet(item: $dump) { sc in
            let ls = quizLectures(sc)
            BrainDumpView(title: sc.title, subject: ls.first?.subject?.name ?? sc.title, lectures: ls)
        }
        .sheet(item: $quiz) { sc in
            let ls = quizLectures(sc)
            QuizView(title: sc.title, subject: ls.first?.subject?.name ?? sc.title, lectures: ls)
        }
        .sheet(item: $round, onDismiss: { deck.recount() }) { r in
            PracticeView(round: r)
        }
        .onAppear { reload(); demoRoute() }
        .onChange(of: nav.tab) { _, t in if t == .review { reload() } }
        .onChange(of: sync.revision) { reload() }
        .onChange(of: lectures.count) { reload() }
        .onChange(of: store.revision) { deck.recount() }
    }

    private func reload() { deck.reload(lectures) }

    // MARK: header

    @ViewBuilder
    private var header: some View {
        let all = CardScope(key: "all", title: "All Cards")
        let due = deck.dueCards(in: all)
        HStack(alignment: .firstTextBaseline) {
            if due.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("All done").font(.largeTitle.bold())
                    if deck.tomorrow > 0 {
                        Text("\(deck.tomorrow) due tomorrow").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .opacity(deck.cards.isEmpty ? 0 : 1)
            } else {
                Text("\(due.count)").font(.system(size: 44, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("due").font(.title3).foregroundStyle(.secondary)
                Spacer()
                Button("Practice") { round = PracticeRound(title: "Due Today", cards: due, cram: false) }
                    .buttonStyle(.glassProminent)
                    .tint(Color(.label))
                    .foregroundStyle(Color(.systemBackground))
                    .controlSize(.large)
                    .fontWeight(.semibold)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    // MARK: tree

    private var yearsWithCards: [SchoolYear] {
        years.filter { y in deck.cards.contains { deck.places[$0.lectureID]?.year == y.cardKey } }
    }

    private func subjects(_ y: SchoolYear) -> [Subject] {
        y.subjects
            .filter { s in deck.places.values.contains { $0.subject == s.cardKey } }
            .sorted { $0.lastUsed > $1.lastUsed }
    }

    @ViewBuilder
    private func subjectRows(_ s: Subject) -> some View {
        let key = "s:" + s.cardKey
        let terms = s.sortedTerms.reversed().filter { t in deck.places.values.contains { $0.term == t.cardKey } }
        row(CardScope(key: key, title: s.name), depth: 0, hasKids: !terms.isEmpty)
        if !closed.contains(key) {
            ForEach(Array(terms)) { t in
                let tk = "t:" + t.cardKey
                let ls = t.sortedLectures.filter { deck.places[$0.id] != nil }
                row(CardScope(key: tk, title: t.name), depth: 1, hasKids: !ls.isEmpty, context: s.name)
                if !closed.contains(tk) {
                    ForEach(ls) { l in
                        row(CardScope(key: "l:" + l.id, title: l.title.isEmpty ? l.started.formatted(.dateTime.month(.abbreviated).day()) : l.displayTitle),
                            depth: 2, hasKids: false, context: s.name + " · " + t.name)
                    }
                }
            }
        }
    }

    /// A row: the disclosure arrow opens it, the rest practises what's due in it (or shows its cards when nothing is).
    private func row(_ scope: CardScope, depth: Int, hasKids: Bool, context: String = "") -> some View {
        let due = deck.dueCards(in: scope)
        let paused = store.isGroupPaused(scope.key)
        let title = context.isEmpty ? scope.title : context + " · " + scope.title
        return HStack(spacing: 0) {
            if hasKids {
                Button {
                    withAnimation(.smooth(duration: 0.25)) {
                        if closed.contains(scope.key) { closed.remove(scope.key) } else { closed.insert(scope.key) }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(closed.contains(scope.key) ? 0 : 90))
                        .frame(width: 24, height: 36)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(closed.contains(scope.key) ? "Expand" : "Collapse")
            } else {
                Color.clear.frame(width: 24)
            }
            Button {
                if due.isEmpty { nav.reviewPath.append(.cards(scope)) }
                else { round = PracticeRound(title: title, cards: due, cram: false) }
            } label: {
                HStack {
                    Text(scope.title)
                        .font(depth == 0 ? .body : .callout)
                        .foregroundStyle(paused || depth == 2 ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if paused {
                        Text("Paused").font(.subheadline).foregroundStyle(.secondary)
                    } else if !due.isEmpty {
                        Text("\(due.count)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(depth) * 18)
        .listRowBackground(Color.clear)
        .contextMenu { menu(CardScope(key: scope.key, title: title)) }
    }

    @ViewBuilder
    private func menu(_ scope: CardScope) -> some View {
        let due = deck.dueCards(in: scope)
        let all = deck.cards(in: scope).filter { !deck.isPaused($0) }
        Button("Practice Due", systemImage: "play") {
            round = PracticeRound(title: scope.title, cards: due, cram: false)
        }
        .disabled(due.isEmpty)
        Button("Practice All", systemImage: "square.stack") {
            round = PracticeRound(title: scope.title, cards: all.shuffled(), cram: true)
        }
        .disabled(all.isEmpty)
        Button("Show Cards", systemImage: "list.bullet") { nav.reviewPath.append(.cards(scope)) }
        Button("Quiz Me", systemImage: "checklist") { quiz = scope }
            .disabled(!NotesLink.isLinked || quizLectures(scope).isEmpty)
        Button("Brain Dump", systemImage: "brain") { dump = scope }
            .disabled(quizLectures(scope).isEmpty)
        if store.isGroupPaused(scope.key) {
            Button("Resume", systemImage: "play.circle") { store.setGroupPaused(scope.key, false) }
        } else if scope.key != "all" {
            Button("Pause", systemImage: "pause") { store.setGroupPaused(scope.key, true) }
        }
    }

    /// The finished classes in a set, oldest first (a quiz over "all" takes the latest 30).
    private func quizLectures(_ scope: CardScope) -> [Lecture] {
        let ls = lectures.filter { $0.state == .done && scope.contains(deck.places[$0.id]) }
        return Array(ls.prefix(30)).sorted { $0.started < $1.started }
    }

    private func expanded(_ key: String, firstOpen: Bool) -> Binding<Bool> {
        Binding(
            get: { firstOpen ? !open.contains("closed-" + key) : open.contains(key) },
            set: { on in
                if firstOpen {
                    if on { open.remove("closed-" + key) } else { open.insert("closed-" + key) }
                } else {
                    if on { open.insert(key) } else { open.remove(key) }
                }
            })
    }

    private func demoRoute() {
        guard Demo.isOn else { return }
        let db = years.flatMap(\.subjects).first { $0.name.hasPrefix("IT 212") }
        if let db {
            open.insert("s:" + db.cardKey)
            if let mid = db.sortedTerms.last { open.insert("t:" + mid.cardKey) }
        }
        switch Demo.screen {
        case "practice", "practice-answer":
            let due = deck.dueCards(in: CardScope(key: "all", title: ""))
            if !due.isEmpty { round = PracticeRound(title: "Due Today", cards: due, cram: false) }
        case "cards":
            if let db { nav.reviewPath = [.cards(CardScope(key: "s:" + db.cardKey, title: db.name))] }
        default: break
        }
    }
}

/// Cards one at a time: tap to see the answer, then Again or Got it.
struct PracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var queue: [ReviewCard]
    @State private var shown = false
    @State private var done = 0
    @State private var total: Int
    @State private var editing: ReviewCard?
    @State private var confirmDelete = false
    let round: PracticeRound

    init(round: PracticeRound) {
        self.round = round
        _queue = State(initialValue: round.cards)
        _total = State(initialValue: round.cards.count)
        _shown = State(initialValue: Demo.screen == "practice-answer")
    }

    var body: some View {
        NavigationStack {
            Group {
                if let card = queue.first {
                    VStack(spacing: 16) {
                        cardView(card)
                        Text("\(min(done + 1, total)) of \(total)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                        buttons(card)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                } else {
                    finished
                }
            }
            .navigationTitle(round.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                if let card = queue.first {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Edit", systemImage: "pencil") { editing = card }
                            Button("Don't Show Again", systemImage: "eye.slash") {
                                ReviewStore.shared.setPaused([card.id], true)
                                skip()
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("More")
                    }
                }
            }
            .confirmationDialog("Delete this card?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Card", role: .destructive) {
                    if let c = queue.first { ReviewStore.shared.delete([c]); skip() }
                }
            } message: {
                Text("It's also removed from the class's notes.")
            }
            .sheet(item: $editing) { c in
                CardEditor(card: c) { q, a in
                    if let i = queue.firstIndex(where: { $0.id == c.id }) {
                        queue[i].question = q
                        queue[i].answer = a
                        queue[i].id = ReviewCard.key(c.lectureID, q)
                    }
                }
            }
        }
    }

    private func cardView(_ c: ReviewCard) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.25)) { shown.toggle() }
        } label: {
            VStack(spacing: 22) {
                Text(FlashcardsView.styled(c.question))
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                if shown {
                    Divider().frame(width: 60)
                    Text(FlashcardsView.styled(c.answer))
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .foregroundStyle(.primary)
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 28))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(c.id)
        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
        .accessibilityHint(shown ? "Hides the answer" : "Shows the answer")
    }

    @ViewBuilder
    private func buttons(_ c: ReviewCard) -> some View {
        if shown {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button { grade(c, gotIt: false) } label: {
                        Text("Again").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.glass)
                    Button { grade(c, gotIt: true) } label: {
                        Text("Got it").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color(.label))
                    .foregroundStyle(Color(.systemBackground))
                }
            }
        } else {
            Button {
                withAnimation(.smooth(duration: 0.25)) { shown = true }
            } label: {
                Text("Show Answer").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.glass)
        }
    }

    private var finished: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark")
                .font(.system(size: 40, weight: .light))
            Text("Done").font(.title2.bold())
            Text(total == 1 ? "1 card" : "\(total) cards").foregroundStyle(.secondary)
            Button("Close") { dismiss() }
                .buttonStyle(.glass)
                .controlSize(.large)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Again puts the card back at the end of this round; Got it moves on. Cram rounds don't touch the schedule.
    private func grade(_ c: ReviewCard, gotIt: Bool) {
        if !round.cram { ReviewStore.shared.grade(c, gotIt: gotIt) }
        withAnimation(.smooth(duration: 0.3)) {
            queue.removeFirst()
            if gotIt { done += 1 } else { queue.append(c) }
            shown = false
        }
    }

    private func skip() {
        withAnimation(.smooth(duration: 0.3)) {
            if !queue.isEmpty { queue.removeFirst() }
            total = max(done, total - 1)
            shown = false
        }
    }
}

/// Edit a card's question and answer; the change goes into the class's notes.
struct CardEditor: View {
    let card: ReviewCard
    let saved: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var answer = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Question") { TextField("Question", text: $question, axis: .vertical) }
                Section("Answer") { TextField("Answer", text: $answer, axis: .vertical) }
            }
            .navigationTitle("Edit Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        let q = clean(question), a = clean(answer)
                        if ReviewStore.shared.edit(card, question: q, answer: a) { saved(q, a) }
                        dismiss()
                    }
                    .disabled(clean(question).isEmpty || clean(answer).isEmpty)
                }
            }
            .onAppear { question = card.question; answer = card.answer }
        }
        .presentationDetents([.medium])
    }

    /// One line each, and no "::" (it splits question from answer).
    private func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "::", with: ":").trimmingCharacters(in: .whitespaces)
    }
}

/// Every card in a set. Select several to pause, resume or delete them together.
struct CardsView: View {
    let scope: CardScope
    let practice: (PracticeRound) -> Void
    @State private var deck = Deck.shared
    @State private var store = ReviewStore.shared
    @State private var selecting = Demo.screen == "cards"
    @State private var selected: Set<String> = []
    @State private var openCard: String?
    @State private var editing: ReviewCard?
    @State private var confirmDelete = false

    var body: some View {
        let cards = deck.cards(in: scope)
        List {
            if cards.isEmpty {
                Text("No cards").foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
            ForEach(cards) { c in
                let paused = deck.isPaused(c)
                Button {
                    if selecting {
                        if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                    } else {
                        withAnimation(.smooth(duration: 0.25)) { openCard = openCard == c.id ? nil : c.id }
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if selecting {
                            Image(systemName: selected.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected.contains(c.id) ? Color.accentColor : Color.secondary)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(FlashcardsView.styled(c.question))
                                .foregroundStyle(paused ? .secondary : .primary)
                            if openCard == c.id && !selecting {
                                Text(FlashcardsView.styled(c.answer))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .transition(.opacity)
                            }
                        }
                        Spacer(minLength: 6)
                        if paused { Text("Paused").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .contextMenu {
                    Button("Edit", systemImage: "pencil") { editing = c }
                    if store.state(c.id).paused {
                        Button("Show Again", systemImage: "eye") { store.setPaused([c.id], false) }
                    } else {
                        Button("Don't Show Again", systemImage: "eye.slash") { store.setPaused([c.id], true) }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { store.delete([c]); reloadSoon() }
                }
            }
        }
        .listStyle(.plain)
        .page()
        .navigationTitle(scope.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(selecting ? "Done" : "Select") {
                    withAnimation(.smooth(duration: 0.25)) { selecting.toggle(); selected = [] }
                }
                .fontWeight(selecting ? .semibold : .regular)
            }
            if selecting {
                ToolbarItem(placement: .bottomBar) {
                    Button("Pause") { store.setPaused(Array(selected), true); selected = [] }
                        .disabled(selected.isEmpty)
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Resume") { store.setPaused(Array(selected), false); selected = [] }
                        .disabled(selected.isEmpty)
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                        .tint(.red)
                        .disabled(selected.isEmpty)
                }
            } else if !cards.isEmpty {
                ToolbarItem(placement: .bottomBar) {
                    Button("Practice All") {
                        practice(PracticeRound(title: scope.title, cards: cards.filter { !deck.isPaused($0) }.shuffled(), cram: true))
                    }
                    .disabled(cards.allSatisfy { deck.isPaused($0) })
                }
            }
        }
        .confirmationDialog(selected.count == 1 ? "Delete this card?" : "Delete \(selected.count) cards?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(cards.filter { selected.contains($0.id) })
                selected = []
                reloadSoon()
            }
        } message: {
            Text("They're also removed from the notes.")
        }
        .sheet(item: $editing) { c in CardEditor(card: c) { _, _ in reloadSoon() } }
        .onAppear {
            if Demo.isOn && selecting, cards.count > 2 { selected = [cards[1].id, cards[2].id] }
        }
    }

    /// Notes are saved to disk; pick up the change.
    private func reloadSoon() {
        NotesSync.shared.revision["review", default: 0] += 1
    }
}
