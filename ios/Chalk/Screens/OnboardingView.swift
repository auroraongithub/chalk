import AVFoundation
import SwiftData
import SwiftUI

/// Onboarding is a list of steps; add a step (an account, a paywall, linking notes) by adding a case.
enum OnboardingStep: String, CaseIterable {
    case welcome, microphone, notifications, model, notes, firstSubject
}

struct OnboardingView: View {
    var onDone: () -> Void
    @State private var step: OnboardingStep = .welcome
    var steps: [OnboardingStep] = OnboardingStep.allCases

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .welcome: WelcomeStep(next: next)
                case .microphone: MicrophoneStep(next: next)
                case .notifications: NotificationsStep(next: next)
                case .model: ModelStep(next: next)
                case .notes: LinkView(onDone: next, showSkip: true)
                case .firstSubject: FirstSubjectStep(next: next)
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .page()
            .toolbar {
                if step != .welcome, let i = steps.firstIndex(of: step) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back", systemImage: "chevron.left") {
                            withAnimation(.smooth) { step = steps[i - 1] }
                        }
                    }
                }
            }
        }
        .onAppear {
            if let s = Demo.arg("-step"), let st = OnboardingStep(rawValue: s) { step = st }
        }
    }

    private func next() {
        guard let i = steps.firstIndex(of: step) else { return }
        if i + 1 < steps.count {
            withAnimation(.smooth) { step = steps[i + 1] }
        } else {
            onDone()
        }
    }
}

/// The shared layout of one step: symbol, title, a short line, content, buttons at the bottom.
struct StepLayout<Content: View, Buttons: View>: View {
    var symbol: String = ""
    /// Drawn in place of the symbol (the welcome step's waveform).
    var art: AnyView? = nil
    let title: String
    let text: String
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Group {
                if let art { art } else {
                    Image(systemName: symbol)
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(.primary)
                }
            }
            .padding(.bottom, 28)
            Text(title)
                .font(.system(.largeTitle, design: .serif, weight: .bold))
                .multilineTextAlignment(.center)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .padding(.horizontal, 32)
            content
                .padding(.top, 24)
                .padding(.horizontal, 24)
            Spacer()
            VStack(spacing: 12) { buttons }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
    }
}

struct PrimaryButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .inkProminent()
        .controlSize(.large)
        .disabled(disabled)
    }
}

struct WelcomeStep: View {
    let next: () -> Void

    var body: some View {
        StepLayout(art: AnyView(WaveformView(peaks: Waveform.sample("welcome").suffix(28).map { $0 }, spacing: 0.5)
                                    .frame(width: 180, height: 64)),
                   title: "Chalk",
                   text: "Record a class. Get the transcript and study notes.") {
            EmptyView()
        } buttons: {
            PrimaryButton(title: "Continue", action: next)
        }
    }
}

struct MicrophoneStep: View {
    let next: () -> Void
    @State private var denied = false

    var body: some View {
        StepLayout(symbol: "mic", title: "Microphone",
                   text: "Chalk records the whole class, even with your iPhone locked.") {
            VStack(spacing: 14) {
                Text("Check that you're allowed to record your classes before you do. Ask your professor if you're not sure.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text("For the clearest transcript, put your iPhone on the desk, not in a pocket or bag.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if denied {
                Text("Microphone access is off. You can turn it on in Settings > Apps > Chalk.")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        } buttons: {
            PrimaryButton(title: "Allow Microphone") {
                Task {
                    if Demo.isOn { next(); return }
                    let ok = await AVAudioApplication.requestRecordPermission()
                    if ok { next() } else { denied = true }
                }
            }
            if denied {
                Button("Continue", action: next)
            }
        }
    }
}

struct NotificationsStep: View {
    let next: () -> Void

    var body: some View {
        StepLayout(symbol: "bell", title: "Notifications",
                   text: "Get told when a transcript is ready, or when a class has gone quiet and might be over.") {
            EmptyView()
        } buttons: {
            PrimaryButton(title: "Allow Notifications") {
                Task {
                    if !Demo.isOn { _ = await Notify.requestPermission() }
                    next()
                }
            }
            Button("Not Now", action: next)
        }
    }
}

struct ModelStep: View {
    let next: () -> Void
    @State private var models = ModelStore.shared

    var body: some View {
        StepLayout(symbol: "iphone", title: "Offline Transcription",
                   text: "Online, classes are transcribed in the cloud. To transcribe without internet, download the speech model to this iPhone.") {
            VStack(spacing: 8) {
                switch shownPhase {
                case .downloading(let p):
                    ProgressView(value: p)
                    Text("\(Int(p * 100))%").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                case .ready:
                    Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed(let e):
                    Text(e).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                case .missing:
                    Text("About 1.5 GB. It may be less accurate when a class mixes languages.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        } buttons: {
            switch shownPhase {
            case .ready:
                PrimaryButton(title: "Continue", action: next)
            case .downloading:
                PrimaryButton(title: "Continue", action: next)
                Text("The download keeps going while Chalk is open.").font(.footnote).foregroundStyle(.secondary)
            default:
                PrimaryButton(title: "Download") { Task { await models.download() } }
                Button("Later", action: next)
            }
        }
    }

    private var shownPhase: ModelStore.Phase {
        if Demo.isOn, let p = Demo.arg("-progress"), let v = Double(p) { return .downloading(v) }
        return models.phase
    }
}

struct FirstSubjectStep: View {
    let next: () -> Void
    @Environment(\.modelContext) private var ctx
    @Query private var years: [SchoolYear]
    @State private var year = SchoolYear.currentName
    @State private var subject = ""
    @State private var term = "Prelim"
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "book").font(.system(size: 44, weight: .light))
                    Text("Your First Subject").font(.system(.title, design: .serif, weight: .bold))
                    Text("You can add more later.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section("School Year") {
                TextField("2026–2027", text: $year)
            }
            Section("Subject") {
                TextField("e.g. IT 212 Database Systems", text: $subject)
                    .focused($focused)
            }
            Section {
                TextField("Prelim", text: $term)
            } header: {
                Text("Term")
            } footer: {
                Text("Prelim, Midterm, Finals, or any name you use.")
            }
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: "Done", disabled: subject.trimmingCharacters(in: .whitespaces).isEmpty) { save() }
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
        }
        .onAppear {
            if Demo.isOn { subject = "IT 212 Database Systems" }
        }
    }

    private func save() {
        let yn = year.trimmingCharacters(in: .whitespaces).isEmpty ? SchoolYear.currentName : year
        let y = years.first { $0.name == yn } ?? {
            let y = SchoolYear(name: yn)
            ctx.insert(y)
            return y
        }()
        let s = Subject(name: subject.trimmingCharacters(in: .whitespaces), year: y)
        ctx.insert(s)
        ctx.insert(Term(name: term.trimmingCharacters(in: .whitespaces).isEmpty ? "Prelim" : term, subject: s))
        try? ctx.save()
        next()
    }
}
