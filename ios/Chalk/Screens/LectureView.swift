import AVFoundation
import SwiftData
import SwiftUI

struct LectureView: View {
    let id: String
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var found: [Lecture]
    @State private var pieces: [Piece] = []
    @State private var player = AudioPlayer()
    @State private var editing: Line?
    @State private var renaming = false
    @State private var title = ""
    @State private var confirmDelete = false
    @State private var service = TranscriptionService.shared

    init(id: String) {
        self.id = id
        _found = Query(filter: #Predicate<Lecture> { $0.id == id })
    }

    private var lecture: Lecture? { found.first }
    private var lines: [Line] { pieces.flatMap(\.lines) }

    var body: some View {
        Group {
            if let lecture {
                content(lecture)
            } else {
                ContentUnavailableView("Class deleted", systemImage: "trash")
            }
        }
        .onAppear { reload() }
        .onChange(of: service.revision[id]) { reload() }
        .onDisappear { player.stop() }
    }

    @ViewBuilder
    private func content(_ l: Lecture) -> some View {
        ScrollViewReader { proxy in
            List {
                if l.state != .done {
                    Section {
                        ProgressRow(lecture: l)
                    }
                }
                Section {
                    ForEach(lines) { line in
                        TranscriptRow(line: line, marked: isMarked(line, l), playing: player.isPlaying && player.current(in: line))
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(LectureFiles(id: id).audio, at: line.t) }
                            .contextMenu {
                                Button("Edit", systemImage: "pencil") { editing = line }
                                Button(isMarked(line, l) ? "Unmark" : "Mark", systemImage: "flag") { toggleMark(line, l) }
                                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
                            }
                            .swipeActions(edge: .leading) {
                                Button { toggleMark(line, l) } label: { Image(systemName: "flag.fill") }.tint(.orange)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { editing = line } label: { Image(systemName: "pencil") }
                            }
                            .id(line.id)
                    }
                    if lines.isEmpty && l.state == .done {
                        Text("No speech was found in this recording.").foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.plain)
            .onChange(of: player.playingLine(lines)) { _, lid in
                if let lid { withAnimation { proxy.scrollTo(lid, anchor: .center) } }
            }
        }
        .navigationTitle(l.displayTitle)
        .navigationSubtitle(l.subject?.name ?? "")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename", systemImage: "pencil") { title = l.title; renaming = true }
                    ShareLink(item: plainText(l)) { Label("Share Transcript", systemImage: "square.and.arrow.up") }
                    if Tuning.devMode {
                        Button("Transcribe Again", systemImage: "arrow.clockwise") {
                            Task { await service.rerun(l); reload() }
                        }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    if player.isPlaying { player.pause() } else { player.play(LectureFiles(id: id).audio, at: player.time) }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                }
                .disabled(!FileManager.default.fileExists(atPath: LectureFiles(id: id).audio.path))
            }
            ToolbarItem(placement: .bottomBar) {
                Scrubber(player: player, duration: max(l.duration, player.duration), file: LectureFiles(id: id).audio)
            }
        }
        .sheet(item: $editing) { line in
            EditLineSheet(line: line, subject: l.subject) { text, words in
                save(line, text: text)
                if let s = l.subject {
                    for w in words where !s.words.contains(where: { $0.caseInsensitiveCompare(w) == .orderedSame }) {
                        s.words.append(w)
                    }
                    try? ctx.save()
                }
            }
            .presentationDetents([.medium])
        }
        .alert("Rename", isPresented: $renaming) {
            TextField(l.displayTitle, text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { l.title = title.trimmingCharacters(in: .whitespaces); try? ctx.save() }
        }
        .confirmationDialog("Delete this class?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                player.stop()
                LectureFiles(id: l.id).delete()
                ctx.delete(l)
                try? ctx.save()
                dismiss()
            }
        } message: {
            Text("The recording and transcript are removed from this iPhone.")
        }
    }

    private func reload() { pieces = LectureFiles(id: id).loadPieces() }

    private func isMarked(_ line: Line, _ l: Lecture) -> Bool {
        l.marks.contains { $0 >= line.t - 3 && $0 <= line.e + 3 }
    }

    private func toggleMark(_ line: Line, _ l: Lecture) {
        if isMarked(line, l) {
            l.marks.removeAll { $0 >= line.t - 3 && $0 <= line.e + 3 }
        } else {
            l.marks.append(line.t)
        }
        try? ctx.save()
    }

    private func save(_ line: Line, text: String) {
        let files = LectureFiles(id: id)
        var p = files.loadPieces()
        Transcript.replace(&p, lineID: line.id, text: text)
        files.savePieces(p)
        pieces = p
    }

    private func plainText(_ l: Lecture) -> String {
        "\(l.subject?.name ?? "Class") · \(l.displayTitle)\n\n" + lines.map { "[\($0.t.clock)] \($0.text)" }.joined(separator: "\n")
    }
}

struct TranscriptRow: View {
    let line: Line
    let marked: Bool
    let playing: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.t.clock)
                .font(.caption.monospacedDigit())
                .foregroundStyle(playing ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .frame(width: 44, alignment: .leading)
            Text(line.text)
                .foregroundStyle(playing ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            Spacer(minLength: 0)
            if marked {
                Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        .listRowBackground(marked ? Color.orange.opacity(0.1) : nil)
    }
}

struct ProgressRow: View {
    let lecture: Lecture
    @State private var models = ModelStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if lecture.state == .recording {
                Label("Recording", systemImage: "record.circle").foregroundStyle(.red)
            } else if !models.isReady {
                Label("Download the transcription model in Settings to make this transcript.", systemImage: "arrow.down.circle")
                    .font(.subheadline)
            } else {
                HStack {
                    Text("Transcribing")
                    Spacer()
                    Text("\(lecture.piecesDone) of \(lecture.pieces)").foregroundStyle(.secondary).monospacedDigit()
                }
                ProgressView(value: Double(lecture.piecesDone), total: Double(max(lecture.pieces, 1)))
            }
        }
    }
}

struct EditLineSheet: View {
    let line: Line
    let subject: Subject?
    var onSave: (String, [String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var add: Set<String> = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Line", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                }
                let words = Transcript.newWords(from: line.text, to: text)
                if !words.isEmpty, subject != nil {
                    Section {
                        ForEach(words, id: \.self) { w in
                            Toggle(w, isOn: Binding(get: { add.contains(w) },
                                                    set: { if $0 { add.insert(w) } else { add.remove(w) } }))
                        }
                    } header: {
                        Text("Add to word list")
                    } footer: {
                        Text("Spelled this way in future recordings of \(subject?.name ?? "this subject").")
                    }
                }
            }
            .navigationTitle(line.t.clock)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        onSave(text, Array(add))
                        dismiss()
                    }
                }
            }
            .onAppear {
                text = line.text
            }
        }
    }
}

@MainActor
@Observable
final class AudioPlayer {
    private var player: AVAudioPlayer?
    private var url: URL?
    private var timer: Timer?
    var time: Double = 0
    var isPlaying = false
    var duration: Double { player?.duration ?? 0 }

    func play(_ u: URL, at t: Double) {
        do {
            if url != u || player == nil {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                player = try AVAudioPlayer(contentsOf: u)
                url = u
            }
            player?.currentTime = max(0, t - 0.3)
            player?.play()
            isPlaying = true
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let p = self.player else { return }
                    self.time = p.currentTime
                    if !p.isPlaying { self.isPlaying = false }
                }
            }
        } catch {
            Log.add("play failed: \(error)")
        }
    }

    func seek(_ u: URL, to t: Double) {
        if player == nil, (try? AVAudioPlayer(contentsOf: u)) != nil {
            player = try? AVAudioPlayer(contentsOf: u)
            url = u
        }
        player?.currentTime = t
        time = t
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func stop() {
        player?.stop()
        timer?.invalidate()
        isPlaying = false
    }

    func current(in line: Line) -> Bool { time >= line.t - 0.3 && time < line.e }

    func playingLine(_ lines: [Line]) -> String? {
        guard isPlaying else { return nil }
        return lines.last { $0.t <= time + 0.3 }?.id
    }
}

struct Scrubber: View {
    let player: AudioPlayer
    let duration: Double
    let file: URL
    @State private var drag: Double?

    var body: some View {
        HStack(spacing: 8) {
            Text((drag ?? player.time).clock).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Slider(value: Binding(get: { drag ?? player.time }, set: { drag = $0 }), in: 0...max(duration, 1)) { editing in
                if !editing, let d = drag {
                    player.seek(file, to: d)
                    drag = nil
                }
            }
            .frame(minWidth: 140)
            Text(duration.clock).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
    }
}
