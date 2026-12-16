import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Query private var lectures: [Lecture]
    @State private var models = ModelStore.shared
    @State private var taps = 0
    @State private var dev = Tuning.devMode
    @State private var confirmAudio = false
    @State private var path: [String] = []
    @State private var service = TranscriptionService.shared
    @State private var groqOn = GroqEngine.enabled
    private var hasGroq: Bool { GroqEngine.key != nil || CloudflareEngine.token != nil }
    @State private var showLink = false
    @State private var linked = NotesLink.isLinked
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    LabeledContent("Model", value: ModelNames.pretty(models.model))
                    ModelStatusRow()
                    if hasGroq {
                        Toggle("Transcribe Online", isOn: $groqOn)
                            .onChange(of: groqOn) { GroqEngine.enabled = groqOn; service.kick() }
                    }
                    if service.paused || service.pendingAll > 0 {
                        Button(service.paused ? "Resume Transcribing" : "Pause Transcribing",
                               systemImage: service.paused ? "play.fill" : "pause.fill") {
                            service.setPaused(!service.paused)
                        }
                    }
                } header: {
                    Text("Transcription")
                } footer: {
                    Text(hasGroq
                         ? "Online, audio is sent to Groq (or Cloudflare past Groq's free limit), which is much faster. Offline, transcripts are made on this iPhone."
                         : "Transcripts are made on this iPhone and work offline.")
                }

                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                NotesSettingsSection(linked: $linked, showLink: $showLink)

                Section("Storage") {
                    LabeledContent("Recordings", value: ByteCountFormatter.string(fromByteCount: audioBytes, countStyle: .file))
                    Button("Delete Recordings Older Than 30 Days", role: .destructive) { confirmAudio = true }
                }

                Section {
                    LabeledContent("Version", value: version)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: tapVersion)
                    if dev {
                        NavigationLink("Developer", value: "dev")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { _ in DevView() }
            // on the Form, not inside a section: a sheet on a list row closes itself when the list redraws
            .sheet(isPresented: $showLink) {
                NavigationStack {
                    LinkView { showLink = false; linked = NotesLink.isLinked }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { showLink = false } }
                        }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .confirmationDialog("Delete older recordings?", isPresented: $confirmAudio, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: deleteOldAudio)
            } message: {
                Text("Transcripts stay. You won't be able to play these classes back.")
            }
            .onAppear {
                if Demo.screen == "dev" { dev = true; path = ["dev"] }
            }
        }
    }

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }

    private var audioBytes: Int64 { lectures.reduce(0) { $0 + LectureFiles(id: $1.id).audioSize } }

    private func tapVersion() {
        taps += 1
        if taps >= 7 && !dev {
            dev = true
            Tuning.devMode = true
        }
    }

    private func deleteOldAudio() {
        let cutoff = Date.now.addingTimeInterval(-30 * 86400)
        for l in lectures where l.started < cutoff && l.state == .done {
            try? FileManager.default.removeItem(at: LectureFiles(id: l.id).audio)
        }
    }
}

enum ModelNames {
    static func pretty(_ m: String) -> String {
        var s = m.replacingOccurrences(of: "openai_whisper-", with: "")
        s = s.replacingOccurrences(of: "-v20240930", with: "")
        s = s.replacingOccurrences(of: "_", with: " ")
        return s.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            .replacingOccurrences(of: "Large-v3", with: "Large v3")
    }
}

struct ModelStatusRow: View {
    @State private var models = ModelStore.shared
    @State private var confirmDelete = false

    var body: some View {
        switch models.phase {
        case .ready:
            HStack {
                Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                Button("Delete", role: .destructive) { confirmDelete = true }
                    .buttonStyle(.borderless)
                    .confirmationDialog("Delete the transcription model?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete Model", role: .destructive) {
                            Task { await WhisperEngine.shared.unload() }
                            models.deleteModel(models.model)
                        }
                    } message: {
                        Text("Frees about 1.5 GB. Recordings and transcripts stay. Without it, transcripts are only made online with Groq, or after you download it again.")
                    }
            }
        case .missing:
            Button("Download", systemImage: "arrow.down.circle") { Task { await models.download() } }
        case .downloading(let p):
            VStack(alignment: .leading) {
                Text("Downloading… \(Int(p * 100))%")
                ProgressView(value: p)
            }
        case .failed(let e):
            VStack(alignment: .leading, spacing: 6) {
                Text("Download failed").foregroundStyle(.red)
                Text(e).font(.footnote).foregroundStyle(.secondary)
                Button("Try Again") { Task { await models.download() } }
            }
        }
    }
}

struct DevView: View {
    @State private var models = ModelStore.shared
    @State private var service = TranscriptionService.shared
    @State private var minPiece = Tuning.minPiece
    @State private var maxPiece = Tuning.maxPiece
    @State private var language = Tuning.language ?? ""
    @State private var keep = Tuning.keepPieces
    @State private var prompt = Tuning.silencePromptMinutes
    @State private var stop = Tuning.silenceStopMinutes
    @State private var dev = Tuning.devMode

    var body: some View {
        Form {
            Section("Model") {
                Picker("Model", selection: $models.model) {
                    ForEach(Array(Set(models.available + [models.model] + models.downloaded)).sorted(), id: \.self) { m in
                        Text(ModelNames.pretty(m)).tag(m)
                    }
                }
                ModelStatusRow()
                ForEach(models.downloaded.filter { $0 != models.model }, id: \.self) { m in
                    LabeledContent(ModelNames.pretty(m)) {
                        Button("Delete", role: .destructive) { models.deleteModel(m) }
                    }
                }
            }
            Section("Pieces") {
                Stepper("Shortest \(Int(minPiece)) s", value: $minPiece, in: 5...60, step: 5)
                Stepper("Longest \(Int(maxPiece)) s", value: $maxPiece, in: 10...90, step: 5)
                Picker("Language", selection: $language) {
                    Text("Detect").tag("")
                    Text("Tagalog").tag("tl")
                    Text("English").tag("en")
                }
                Toggle("Keep piece audio", isOn: $keep)
                Toggle("Use word list in prompt", isOn: Binding(get: { WhisperEngine.usePrompt }, set: { UserDefaults.standard.set($0, forKey: "use-prompt") }))
            }
            Section("Silence") {
                Stepper("Ask after \(Int(prompt)) min", value: $prompt, in: 1...60)
                Stepper("Stop after \(Int(stop)) min", value: $stop, in: 2...120)
            }
            Section("Transcription") {
                LabeledContent("Queue", value: "\(service.queue.count + (service.working == nil ? 0 : 1))")
                LabeledContent("Last piece", value: String(format: "%.1f s", service.lastSeconds))
                LabeledContent("Speed", value: String(format: "%.1f× real time", service.lastSpeed))
                if let e = service.error { Text(e).foregroundStyle(.red) }
            }
            Section {
                NavigationLink("Log") { LogView() }
                Toggle("Developer mode", isOn: $dev)
            }
        }
        .navigationTitle("Developer")
        .task { await models.loadAvailable() }
        .onChange(of: minPiece) { Tuning.minPiece = minPiece }
        .onChange(of: maxPiece) { Tuning.maxPiece = maxPiece }
        .onChange(of: language) { Tuning.language = language.isEmpty ? nil : language }
        .onChange(of: keep) { Tuning.keepPieces = keep }
        .onChange(of: prompt) { Tuning.silencePromptMinutes = prompt }
        .onChange(of: stop) { Tuning.silenceStopMinutes = stop }
        .onChange(of: dev) { Tuning.devMode = dev }
    }
}

struct LogView: View {
    @State private var lines = Log.recent

    var body: some View {
        List(lines.reversed(), id: \.self) { Text($0).font(.caption.monospaced()) }
            .listStyle(.plain)
            .navigationTitle("Log")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ShareLink(item: lines.joined(separator: "\n"))
                        Button("Clear", role: .destructive) { Log.clear(); lines = [] }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
    }
}
