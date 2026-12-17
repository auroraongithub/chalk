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
    @State private var recap = RecapPlayer()
    @State private var speakers: Speakers.Saved?
    @State private var listening = false
    @State private var makingRecap = false
    @State private var pickStyle = false
    @State private var sendStatus: String?
    @State private var editing: Line?
    @State private var renaming = false
    @State private var title = ""
    @State private var confirmDelete = false
    @State private var service = TranscriptionService.shared
    @State private var sync = NotesSync.shared
    @State private var tab: ClassTab = .transcript
    @State private var doc: EditorDocument?
    @State private var asking = false
    @State private var quizzing = false
    @State private var dumping = false
    @State private var changing = false
    @State private var confirmRewrite = false
    @State private var confirmContinue = false
    @State private var moving = false
    @Query(sort: \SchoolYear.created, order: .reverse) private var years: [SchoolYear]
    @State private var materialStatus: String?
    @State private var notesError: String?
    @State private var loadedMD = ""

    enum ClassTab: String, CaseIterable {
        case notes = "Notes", transcript = "Transcript", materials = "Materials"
        var icon: String {
            switch self {
            case .notes: "doc.text"
            case .transcript: "text.quote"
            case .materials: "paperclip"
            }
        }
    }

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
        .onAppear {
            reload()
            loadNotes()
            NoteTimes.shared.seek = { [id] t in
                player.play(LectureFiles(id: id).audio, at: t)
            }
            if (doc != nil && !["lecture", "lecture-edit", "speakers"].contains(Demo.screen)) || Demo.screen == "ask" || Demo.screen.hasPrefix("teach") { tab = .notes }
            if Demo.screen == "ask" || Demo.screen.hasPrefix("teach") { asking = true }
            if Demo.screen.hasPrefix("quiz") { quizzing = true }
            if Demo.screen.hasPrefix("dump") { dumping = true }
            if Demo.screen.hasPrefix("materials") { tab = .materials }
            if Demo.screen == "recap" { recap.load(RecapScript.demo, for: id); listening = true }
            if Demo.screen == "lecture-change" { changing = true }
        }
        .onChange(of: service.revision[id]) { reload() }
        .onChange(of: sync.revision[id]) { loadNotes(); speakers = Speakers.load(id) }
        .alert(sendStatus ?? "", isPresented: Binding(get: { sendStatus != nil && sendStatus != "Sending…" },
                                                       set: { if !$0 { sendStatus = nil } })) {
            Button("OK") { sendStatus = nil }
        }
        .overlay(alignment: .top) {
            if sendStatus == "Sending…" {
                Label("Sending recording…", systemImage: "arrow.up.circle")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect()
                    .padding(.top, 8)
            }
        }
        .onDisappear {
            player.stop()
            recap.stop()
            NoteTimes.shared.seek = nil
        }
    }

    @ViewBuilder
    private func content(_ l: Lecture) -> some View {
        Group {
            switch tab {
            case .notes: NotesPane(lecture: l, doc: $doc)
            case .transcript: transcript(l)
            case .materials: MaterialsPane(lecture: l, status: $materialStatus)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let materialStatus {
                Text(materialStatus).font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
            }
        }
        .navigationTitle(l.displayTitle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(ClassTab.allCases, id: \.self) { t in
                        Image(systemName: t.icon).accessibilityLabel(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 138)
            }
            ToolbarItem(placement: .topBarTrailing) {
              // one glass shape, the two icons close together
              HStack(spacing: 0) {
                Button("Ask", systemImage: "bubble.left") { asking = true }
                    .disabled(!NotesLink.isLinked || l.state != .done)
                    .frame(width: 38)
                Menu {
                    if tab == .notes {
                        if let doc {
                            Button(doc.anyOpen ? "Fold All" : "Unfold All", systemImage: "list.bullet.indent") {
                                withAnimation(.smooth) { doc.setAllCollapsed(doc.anyOpen) }
                            }
                        }
                        Button("Quiz Me", systemImage: "checklist") { quizzing = true }
                            .disabled(!NotesLink.isLinked || l.state != .done)
                        Button("Brain Dump", systemImage: "brain") { dumping = true }
                        Button("Change Notes…", systemImage: "pencil.line") { changing = true }
                            .disabled(doc == nil || !NotesLink.isLinked)
                        Button("Write Notes Again", systemImage: "arrow.clockwise") { confirmRewrite = true }
                            .disabled(!NotesLink.isLinked || l.state != .done)
                        if let doc {
                            ShareLink(item: doc.markdown) { Label("Share Notes", systemImage: "square.and.arrow.up") }
                        }
                    } else {
                        ShareLink(item: plainText(l)) { Label("Share Transcript", systemImage: "square.and.arrow.up") }
                    }
                    if FileManager.default.fileExists(atPath: LectureFiles(id: l.id).audio.path) {
                        ShareLink(item: LectureFiles(id: l.id).audio) { Label("Share Recording", systemImage: "waveform") }
                    }
                    if NotesLink.isLinked {
                        AddMaterialMenu(lectureID: l.id, status: $materialStatus)
                    }
                    Divider()
                    Button("Rename", systemImage: "pencil") { title = l.title; renaming = true }
                    if Tuning.devMode {
                        Button("Transcribe Again", systemImage: "waveform") {
                            Task { await service.rerun(l); reload() }
                        }
                        Button("Send Recording to Notes Server", systemImage: "arrow.up.circle") {
                            sendStatus = "Sending…"
                            Task {
                                guard let api = NotesAPI.current else { sendStatus = "Not linked to a notes server."; return }
                                guard let d = try? Data(contentsOf: LectureFiles(id: l.id).audio) else { sendStatus = "No recording found."; return }
                                await NotesSync.shared.push(l.id)
                                do {
                                    _ = try await api.raw("PUT", "s/\(l.id)/recording", body: d, contentType: "audio/mp4", timeout: 900)
                                    sendStatus = "Sent (\(d.count / 1_000_000) MB)."
                                    Log.add("recording sent: \(d.count) bytes")
                                } catch {
                                    sendStatus = "Couldn't send: \(error.localizedDescription)"
                                    Log.add("recording send failed: \(error)")
                                }
                            }
                        }
                    }
                    Button("Move to…", systemImage: "folder") { moving = true }
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        .disabled(RecordingSession.shared.lecture?.id == l.id)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .frame(width: 38)
                // shown from the ⋯ button that asked for it
                .confirmationDialog("Write the notes again?", isPresented: $confirmRewrite, titleVisibility: .visible) {
                    Button("Write Again", role: .destructive) {
                        Task {
                            do { try await NotesSync.shared.regenerate(l.id); doc = nil } catch { notesError = error.localizedDescription }
                        }
                    }
                } message: {
                    Text("Your edits to these notes are replaced.")
                }
              }
            }
            if RecordingSession.shared.lecture?.id != l.id && listening {
                recapItems(l)
            }
            if RecordingSession.shared.lecture?.id != l.id && !listening {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    if player.isPlaying { player.pause() } else { player.play(LectureFiles(id: id).audio, at: player.time) }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                }
                .disabled(!FileManager.default.fileExists(atPath: LectureFiles(id: id).audio.path) || player.blocked)
            }
            ToolbarItem(placement: .bottomBar) {
                Scrubber(player: player, duration: max(l.duration, player.duration), file: LectureFiles(id: id).audio, lectureID: id)
            }
            // ended by mistake, or the app was closed: record more into this same class
            ToolbarItem(placement: .bottomBar) {
                Button("Continue Recording", systemImage: "record.circle") { confirmContinue = true }
                    .tint(.red)
                    .disabled(RecordingSession.shared.isRecording)
                    .confirmationDialog("Record more into this class?", isPresented: $confirmContinue, titleVisibility: .visible) {
                        Button("Continue Recording") { Task { await continueRecording(l) } }
                    }
            }
            ToolbarItem(placement: .bottomBar) {
                if makingRecap {
                    ProgressView().frame(width: 34)
                } else {
                    Button("Recap", systemImage: "headphones") { startRecap(l) }
                        .disabled(l.state != .done || RecordingSession.shared.isRecording)
                        .confirmationDialog("Recap", isPresented: $pickStyle, titleVisibility: .visible) {
                            ForEach(RecapScript.Style.allCases, id: \.self) { st in
                                Button(st == .conversation ? "Conversation: two voices" : "Explainer: one voice") { makeRecap(l, st) }
                            }
                        }
                }
            }
            }
        }
        .sheet(isPresented: $moving) {
            MoveSheet(years: years, current: l.term) { term in
                l.term = term
                try? ctx.save()
            }
        }
        .sheet(isPresented: $asking) {
            AskView(lectureID: l.id, title: "\(l.subject?.name ?? "") · \(l.displayTitle)")
        }
        .sheet(isPresented: $dumping) {
            BrainDumpView(title: l.displayTitle, subject: l.subject?.name ?? "", lectures: [l])
        }
        .sheet(isPresented: $quizzing) {
            QuizView(title: l.displayTitle, subject: l.subject?.name ?? "", lectures: [l])
        }
        .sheet(isPresented: $changing) {
            ChangeNotesSheet(lectureID: l.id).presentationDetents([.medium])
        }
        .alert("Notes", isPresented: Binding(get: { notesError != nil }, set: { if !$0 { notesError = nil } })) {
            Button("OK") {}
        } message: {
            Text(notesError ?? "")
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
                // leave the page first, so nothing on it reads the class after it's gone
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { ClassDelete.run(l, ctx: ctx) }
            }
        } message: {
            Text("The recording, transcript and notes are removed from this iPhone.")
        }
    }

    @ViewBuilder
    private func transcript(_ l: Lecture) -> some View {
        ScrollViewReader { proxy in
            List {
                if l.state != .done {
                    Section {
                        ProgressRow(lecture: l)
                    }
                }
                Section {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
                        let prof = Speakers.isProfessor(line, in: speakers)
                        let before = i > 0 ? Speakers.isProfessor(lines[i - 1], in: speakers) : nil
                        TranscriptRow(line: line, marked: isMarked(line, l), playing: player.isPlaying && player.current(in: line),
                                      professor: prof, label: prof != nil && (i == 0 || before != prof))
                            .contentShape(Rectangle())
                            .onTapGesture { player.play(LectureFiles(id: id).audio, at: line.t) }
                            .contextMenu {
                                Button("Edit", systemImage: "pencil") { editing = line }
                                Button(isMarked(line, l) ? "Unmark" : "Mark", systemImage: "flag") { toggleMark(line, l) }
                                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
                                if speakers != nil {
                                    Button(prof == true ? "Said by a Student" : "Said by the Professor",
                                           systemImage: prof == true ? "person.2" : "person") {
                                        Speakers.fix(id, line, professor: prof != true)
                                        speakers = Speakers.load(id)
                                    }
                                }
                                Divider()
                                Button("Delete", systemImage: "trash", role: .destructive) { remove(line) }
                            }
                            .swipeActions(edge: .leading) {
                                Button { toggleMark(line, l) } label: { Image(systemName: "flag.fill") }.tint(.orange)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { remove(line) } label: { Label("Delete", systemImage: "trash") }
                                Button { editing = line } label: { Label("Edit", systemImage: "pencil") }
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
    }

    private func reload() {
        pieces = LectureFiles(id: id).loadPieces()
        speakers = Demo.isOn && Demo.screen == "speakers" ? Demo.speakers(pieces.flatMap(\.lines)) : Speakers.load(id)
    }

    private func loadNotes() {
        let files = LectureFiles(id: id)
        guard let md = files.notes, !md.isEmpty else { doc = nil; return }
        if let doc, md == loadedMD || doc.markdown == md || files.loadSync().dirty { return }
        loadedMD = md
        let d = EditorDocument(markdown: md)
        d.baseDir = files.dir
        if Demo.isOn, Demo.screen == "lecture-notes" {
            // show the first topic open
            if let i = d.rows.firstIndex(where: { $0.foldable }) { d.rows[i].collapsed = false }
        }
        d.onChange = { [id] md in NotesSync.shared.saveEdited(id, md) }
        doc = d
        if Demo.screen.hasPrefix("flashcards"), let h = d.rows.first(where: { $0.text == "Flashcards" }) {
            d.practicing = d.flashcards(under: h.id)
        }
        if Demo.screen == "notes-image" { d.selectedImage = d.rows.first { $0.kind == .image }?.id }
        if Demo.screen == "lecture-notes-edit", let r = d.rows.first(where: { $0.kind == .text && !$0.text.isEmpty }) {
            d.requestFocus(r.id)
        }
    }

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
        NotesSync.shared.kick(l.id)
    }

    @ToolbarContentBuilder
    private func recapItems(_ l: Lecture) -> some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button(recap.isPlaying ? "Pause" : "Play", systemImage: recap.isPlaying ? "pause.fill" : "play.fill") {
                if recap.isPlaying { recap.pause() } else { recap.play() }
            }
        }
        ToolbarItem(placement: .bottomBar) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Recap · " + (recap.script?.style.title ?? "")).font(.caption.weight(.semibold))
                HStack(spacing: 8) {
                    ProgressView(value: recap.progress).tint(Color(.label))
                    Text("-" + recap.remaining.clock).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 150)
            .padding(.horizontal, 6)
            .accessibilityElement(children: .combine)
        }
        ToolbarItem(placement: .bottomBar) {
            Menu {
                Picker("Speed", selection: $recap.speed) {
                    ForEach([0.8, 1, 1.25, 1.5], id: \.self) { v in Text(v.formatted() + "×").tag(v) }
                }
                Section {
                    ForEach(RecapScript.Style.allCases, id: \.self) { st in
                        Button {
                            if let s = RecapScript.load(l.id, st) { recap.load(s, for: l.id); recap.play() } else { makeRecap(l, st) }
                        } label: {
                            if recap.script?.style == st { Label(st.title, systemImage: "checkmark") } else { Text(st.title) }
                        }
                    }
                }
                Button("Skip Back", systemImage: "backward") { recap.skip(-1) }
                Button("Make Again", systemImage: "arrow.clockwise") { makeRecap(l, recap.script?.style ?? .conversation) }
                    .disabled(!NotesLink.isLinked)
                if let s = recap.script {
                    ShareLink(item: s.lines.map(\.text).joined(separator: "\n\n")) { Label("Share Script", systemImage: "square.and.arrow.up") }
                }
            } label: {
                Text(recap.speed.formatted() + "×").font(.subheadline.weight(.semibold).monospacedDigit())
            }
        }
        ToolbarItem(placement: .bottomBar) {
            Button("Back to Recording", systemImage: "headphones") {
                recap.pause()
                withAnimation(.smooth) { listening = false }
            }
            .buttonStyle(.glassProminent)
            .tint(Color(.label))
        }
    }

    private func startRecap(_ l: Lecture) {
        if recap.script != nil && recap.lectureID == l.id {
        } else if let s = RecapScript.load(l.id, .conversation) ?? RecapScript.load(l.id, .explainer) {
            recap.load(s, for: l.id)
        } else {
            pickStyle = true
            return
        }
        player.pause()
        withAnimation(.smooth) { listening = true }
        recap.play()
    }

    private func makeRecap(_ l: Lecture, _ st: RecapScript.Style) {
        makingRecap = true
        recap.pause()
        Task {
            defer { makingRecap = false }
            do {
                let s = try await RecapScript.make(l, st)
                recap.load(s, for: l.id)
                player.pause()
                withAnimation(.smooth) { listening = true }
                recap.play()
            } catch {
                sendStatus = error.localizedDescription
            }
        }
    }

    private func continueRecording(_ l: Lecture) async {
        guard await AVAudioApplication.requestRecordPermission() else {
            notesError = "Chalk needs the microphone. Turn it on in Settings > Apps > Chalk."
            return
        }
        player.stop()
        do {
            try RecordingSession.shared.start(l, continuing: true)
            AppRouter.shared.showLive = true
        } catch {
            notesError = "Couldn't start recording: \(error.localizedDescription)"
        }
    }

    /// Takes a line out of the transcript (the audio stays). Undo isn't offered, so it's a deliberate swipe or menu tap.
    private func remove(_ line: Line) {
        withAnimation { save(line, text: "") }
    }

    private func save(_ line: Line, text: String) {
        let files = LectureFiles(id: id)
        var p = files.loadPieces()
        Transcript.replace(&p, lineID: line.id, text: text)
        files.savePieces(p)
        pieces = p
        NotesSync.shared.kick(id)
    }

    private func plainText(_ l: Lecture) -> String {
        "\(l.subject?.name ?? "Class") · \(l.displayTitle)\n\n" + lines.map { "[\($0.t.clock)] \($0.text)" }.joined(separator: "\n")
    }
}

struct TranscriptRow: View {
    let line: Line
    let marked: Bool
    let playing: Bool
    /// nil: not known; false: a student (shown grey).
    var professor: Bool? = nil
    /// Name the speaker above this line (where the speaker changes).
    var label = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if label, let professor {
                Text(professor ? "Professor" : "Student")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 54)
                    .padding(.top, 6)
            }
            row
        }
        .listRowBackground(marked ? Color.orange.opacity(0.1) : playing ? Color.primary.opacity(0.06) : nil)
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.t.clock)
                .font(.caption.monospacedDigit())
                .foregroundStyle(playing ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 44, alignment: .leading)
            Text(line.text)
                .fontWeight(playing ? .medium : .regular)
                .foregroundStyle(professor == false ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            Spacer(minLength: 0)
            if marked {
                Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

struct ProgressRow: View {
    let lecture: Lecture
    @State private var models = ModelStore.shared
    @State private var service = TranscriptionService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if lecture.state == .recording {
                Button { Nav.shared.showLive = true } label: {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        HStack {
                            Label("Recording", systemImage: "record.circle")
                            Spacer()
                            if RecordingSession.shared.lecture?.id == lecture.id {
                                Text(ctx.date.timeIntervalSince(lecture.started).clock).monospacedDigit()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.red)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .disabled(RecordingSession.shared.lecture?.id != lecture.id)
                .accessibilityHint("Opens the recording")
            } else if !models.isReady && !GroqEngine.usable && !CloudflareEngine.usable {
                if let w = TranscriptionService.onlineAgain {
                    Label("The free online limit was reached. This continues by itself at \(w.formatted(date: .omitted, time: .shortened)), or download the model in Settings to continue now.", systemImage: "clock")
                        .font(.subheadline)
                } else {
                    Label("Download the transcription model in Settings to make this transcript.", systemImage: "arrow.down.circle")
                        .font(.subheadline)
                }
            } else {
                HStack {
                    Text(service.paused ? "Transcribing Paused" : "Transcribing")
                    Spacer()
                    Text("\(lecture.piecesDone) of \(lecture.pieces)").foregroundStyle(.secondary).monospacedDigit()
                    // pausing keeps every piece on the iPhone; Resume picks up where it stopped
                    Button(service.paused ? "Resume" : "Pause", systemImage: service.paused ? "play.fill" : "pause.fill") {
                        service.setPaused(!service.paused)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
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

    /// Playing switches the audio session to playback, which would stop a class being recorded.
    var blocked: Bool { RecordingSession.shared.isRecording }

    func play(_ u: URL, at t: Double) {
        guard !blocked else { return }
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
    let lectureID: String
    @State private var drag: Double?
    @State private var peaks: [Float] = []

    var body: some View {
        let t = drag ?? player.time
        HStack(spacing: 10) {
            GeometryReader { geo in
                WaveformView(peaks: Waveform.resample(peaks, 56), progress: t / max(duration, 1))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in drag = max(0, min(1, g.location.x / geo.size.width)) * duration }
                        .onEnded { _ in
                            if let d = drag { player.seek(file, to: d) }
                            drag = nil
                        })
            }
            .frame(minWidth: 170, maxHeight: 26)
            Text(t.clock).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(t.clock) of \(duration.clock)")
        .accessibilityAdjustableAction { dir in
            let step = max(15, duration / 40)
            player.seek(file, to: max(0, min(duration, player.time + (dir == .increment ? step : -step))))
        }
        .task(id: lectureID) { peaks = await Waveform.peaks(lectureID) ?? [] }
    }
}
