import SwiftUI

struct LiveView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = RecordingSession.shared
    @State private var service = TranscriptionService.shared
    @State private var confirmEnd = false
    @State private var flash = false
    @State private var camera = false
    @State private var photos = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        clock.padding(.bottom, 10)
                        ForEach(session.lines) { line in
                            LiveLine(line: line, marked: isMarked(line))
                                .id(line.id)
                                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                        removal: .opacity))
                        }
                        status.id("bottom")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .animation(.smooth(duration: 0.45), value: session.lines.count)
                }
                .onChange(of: session.lines.count) {
                    withAnimation(.smooth) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .navigationTitle(session.lecture?.subject?.name ?? "Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "chevron.down") { dismiss() }
                }
                ToolbarItem(placement: .bottomBar) {
                    // shows the mic is hearing the room; not a button
                    LevelMeter(level: session.level)
                        .frame(width: 44, height: 22)
                        .accessibilityLabel("Microphone level")
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Photo", systemImage: "camera") { camera = true }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera) && !Demo.isOn)
                        .sensoryFeedback(.success, trigger: photos)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button {
                        session.mark()
                        flash.toggle()
                    } label: {
                        Label("Mark", systemImage: "flag.fill")
                    }
                    .tint(.orange)
                    .sensoryFeedback(.impact, trigger: flash)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("End", systemImage: "stop.fill", role: .destructive) { confirmEnd = true }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glassProminent)
                        .tint(.red)
                        // on the button, so the question comes out of End
                        .confirmationDialog("End recording?", isPresented: $confirmEnd, titleVisibility: .visible) {
                            Button("End Recording", role: .destructive) {
                                session.end()
                                dismiss()
                            }
                        }
                }
            }
            .fullScreenCover(isPresented: $camera) {
                CameraView { img in
                    camera = false
                    guard let img, let l = session.lecture else { return }
                    let t = Date().timeIntervalSince(session.started)
                    Task {
                        let text = await MaterialText.from(image: img)
                        if !text.isEmpty {
                            NotesSync.shared.addMaterial(l.id, .init(name: "Photo at \(t.clock)", kind: "photo", text: text, t: t))
                            photos += 1
                        }
                    }
                }
                .ignoresSafeArea()
            }
            .onChange(of: session.isRecording) { _, on in
                if !on { dismiss() }
            }
        }
    }

    /// The time since the class started, with a red dot while it records.
    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(alignment: .center, spacing: 12) {
                Circle()
                    .fill(.red)
                    .frame(width: 12, height: 12)
                    .opacity(session.interrupted ? 0.25 : 1)
                    .accessibilityHidden(true)
                Text(ctx.date.timeIntervalSince(session.started).clock)
                    .font(.system(size: 56, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .accessibilityLabel("Recording time")
    }

    @ViewBuilder
    private var status: some View {
        HStack(spacing: 8) {
            if session.interrupted {
                Image(systemName: "pause.circle")
                Text("Paused by a call")
            } else if service.working != nil || !service.queue.isEmpty {
                ProgressView().controlSize(.small)
                Text("Transcribing")
            } else if session.lines.isEmpty {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, isActive: true)
                Text("Listening")
            }
            if let e = service.error {
                Text(e).foregroundStyle(.red)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
    }

    private func isMarked(_ line: Line) -> Bool {
        (session.lecture?.marks ?? []).contains { $0 >= line.t - 3 && $0 <= line.e + 3 }
    }
}

struct LiveLine: View {
    let line: Line
    let marked: Bool
    @State private var shown = 0

    var body: some View {
        let words = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.t.clock)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 44, alignment: .leading)
            words.enumerated().reduce(Text("")) { acc, w in
                acc + Text(w.element + " ").foregroundStyle(w.offset < shown ? .primary : .tertiary)
            }
            .font(.title3)
            .fontDesign(.serif)
            .opacity(shown == 0 ? 0 : 1)
            if marked {
                Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        .task(id: line.id) {
            if Demo.isOn { shown = words.count; return }
            for i in 1...max(words.count, 1) {
                withAnimation(.easeOut(duration: 0.12)) { shown = i }
                try? await Task.sleep(for: .milliseconds(55))
            }
        }
    }
}

struct LevelMeter: View {
    var level: Float

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<5) { i in
                let on = Float(i) / 5 < level
                Capsule()
                    .fill(on ? Color.primary : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: [8, 14, 20, 14, 8][i])
            }
        }
        .animation(.easeOut(duration: 0.15), value: level)
        .accessibilityHidden(true)
    }
}
