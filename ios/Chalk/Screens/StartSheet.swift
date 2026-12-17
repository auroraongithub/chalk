import AVFoundation
import SwiftData
import SwiftUI

struct StartSheet: View {
    /// Opened from a subject's page: that subject is picked, even from an earlier school year.
    var preset: Subject? = nil
    var onStart: (Lecture) -> Void
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SchoolYear.created, order: .reverse) private var years: [SchoolYear]
    @State private var subjectID: PersistentIdentifier?
    @State private var termID: PersistentIdentifier?
    @State private var newSubject = ""
    @State private var newTerm = ""
    @State private var addingSubject = false
    @State private var addingTerm = false
    @State private var error: String?
    @State private var models = ModelStore.shared

    private var year: SchoolYear? { years.first }
    private var subjects: [Subject] {
        var all = (year?.subjects ?? []).sorted { $0.lastUsed > $1.lastUsed }
        if let preset, !all.contains(where: { $0.persistentModelID == preset.persistentModelID }) { all.insert(preset, at: 0) }
        return all
    }
    private var subject: Subject? { subjects.first { $0.persistentModelID == subjectID } }

    var body: some View {
        NavigationStack {
            Form {
                if let now = nowMatch {
                    Section("Now") {
                        row(now.0, detail: "\(now.1.startText) – \(now.1.endText)")
                    }
                }
                Section {
                    ForEach(subjects.filter { $0.persistentModelID != nowMatch?.0.persistentModelID }) { s in
                        row(s)
                    }
                    Button("New subject", systemImage: "plus") { addingSubject = true }
                } header: {
                    Text("Subject")
                } footer: {
                    if nowMatch == nil, let n = Timetable.next(subjects.map { ($0, $0.schedule) }) {
                        Text(Timetable.nextText(name: n.0.name, at: n.1))
                    }
                }
                if let subject {
                    Section("Term") {
                        Picker("Term", selection: $termID) {
                            ForEach(subject.sortedTerms) { t in
                                Text(t.name).tag(Optional(t.persistentModelID))
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        Button("New term", systemImage: "plus") { addingTerm = true }
                    }
                }
                if let subject, subject.schedule.isEmpty {
                    Section {
                        NavigationLink {
                            ScheduleView(subject: subject)
                        } label: {
                            Label("Add Schedule", systemImage: "calendar")
                        }
                    }
                }
                if !models.isReady {
                    Section {
                        Label("The transcription model isn't downloaded yet. Recording still works; the transcript is made once it's ready.",
                              systemImage: "arrow.down.circle")
                            .font(.footnote)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("New Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start", systemImage: "record.circle") { Task { await start() } }
                        .disabled(subject == nil)
                }
            }
            .alert("New subject", isPresented: $addingSubject) {
                TextField("Subject", text: $newSubject)
                Button("Cancel", role: .cancel) { newSubject = "" }
                Button("Add") { addSubject() }
            }
            .alert("New term", isPresented: $addingTerm) {
                TextField("Prelim, Midterm, Finals…", text: $newTerm)
                Button("Cancel", role: .cancel) { newTerm = "" }
                Button("Add") { addTerm() }
            }
            .onAppear {
                if subjectID == nil, let s = preset ?? nowMatch?.0 ?? subjects.first {
                    subjectID = s.persistentModelID
                    termID = s.latestTerm?.persistentModelID
                }
            }
        }
    }

    /// The subject whose class is on right now, from the schedules.
    private var nowMatch: (Subject, ClassTime)? { Timetable.now(subjects.map { ($0, $0.schedule) }) }

    private func row(_ s: Subject, detail: String? = nil) -> some View {
        Button {
            subjectID = s.persistentModelID
            termID = s.latestTerm?.persistentModelID
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).foregroundStyle(.primary)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                if s.persistentModelID == subjectID {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
    }

    private func addSubject() {
        let n = newSubject.trimmingCharacters(in: .whitespaces)
        newSubject = ""
        guard !n.isEmpty else { return }
        let y = year ?? {
            let y = SchoolYear(name: SchoolYear.currentName)
            ctx.insert(y)
            return y
        }()
        let s = Subject(name: n, year: y)
        ctx.insert(s)
        let t = Term(name: "Prelim", subject: s)
        ctx.insert(t)
        try? ctx.save()
        subjectID = s.persistentModelID
        termID = t.persistentModelID
    }

    private func addTerm() {
        let n = newTerm.trimmingCharacters(in: .whitespaces)
        newTerm = ""
        guard !n.isEmpty, let subject else { return }
        let t = Term(name: n, subject: subject)
        ctx.insert(t)
        try? ctx.save()
        termID = t.persistentModelID
    }

    private func start() async {
        guard let subject else { return }
        let term = subject.sortedTerms.first { $0.persistentModelID == termID } ?? subject.latestTerm ?? {
            let t = Term(name: "Prelim", subject: subject)
            ctx.insert(t)
            return t
        }()
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Chalk needs the microphone. Turn it on in Settings > Apps > Chalk."
            return
        }
        let l = Lecture(term: term)
        ctx.insert(l)
        try? ctx.save()
        do {
            try RecordingSession.shared.start(l)
            onStart(l)
        } catch {
            ctx.delete(l)
            try? ctx.save()
            self.error = "Couldn't start recording: \(error.localizedDescription)"
        }
    }
}

extension SchoolYear {
    /// "2026–2027": a school year starts in June.
    static var currentName: String {
        let c = Calendar.current.dateComponents([.year, .month], from: .now)
        let y = (c.month ?? 1) >= 6 ? (c.year ?? 2026) : (c.year ?? 2026) - 1
        return "\(y)–\(y + 1)"
    }
}
