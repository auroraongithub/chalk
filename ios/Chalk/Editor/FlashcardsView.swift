import SwiftUI

/// Practice a Flashcards section one card at a time: tap to show the answer, swipe or use the arrows to move.
struct FlashcardsView: View {
    @State var cards: [Flashcard]
    @Environment(\.dismiss) private var dismiss
    @State private var current = 0
    @State private var flipped: Set<Int> = []

    init(cards: [Flashcard], start: Int = 0, showAnswer: Bool = false) {
        _cards = State(initialValue: cards)
        _current = State(initialValue: start)
        _flipped = State(initialValue: showAnswer ? [start] : [])
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $current) {
                ForEach(cards.indices, id: \.self) { i in
                    card(i).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .navigationTitle("Flashcards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Shuffle", systemImage: "shuffle") {
                        withAnimation(.smooth) {
                            cards.shuffle()
                            flipped = []
                            current = 0
                        }
                    }
                    .disabled(cards.count < 2)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Previous", systemImage: "chevron.left") { go(-1) }
                        .disabled(current == 0)
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Text("\(current + 1) of \(cards.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Next", systemImage: "chevron.right") { go(1) }
                        .disabled(current >= cards.count - 1)
                }
            }
        }
    }

    private func card(_ i: Int) -> some View {
        let open = flipped.contains(i)
        return Button {
            withAnimation(.smooth(duration: 0.25)) {
                if open { flipped.remove(i) } else { flipped.insert(i) }
            }
        } label: {
            VStack(spacing: 16) {
                Text(open ? "Answer" : "Question")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(Self.styled(open ? cards[i].answer : cards[i].question))
                    .font(open ? .title3 : .title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)
                    .contentTransition(.opacity)
                if !open {
                    Text("Tap to show the answer").font(.footnote).foregroundStyle(.tertiary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .accessibilityHint(open ? "Shows the question" : "Shows the answer")
    }

    private func go(_ d: Int) {
        withAnimation(.smooth) { current = min(max(0, current + d), cards.count - 1) }
    }

    /// Bold and italics from the notes' Markdown.
    static func styled(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
