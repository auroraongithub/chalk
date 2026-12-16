import SwiftUI
import VisionKit

/// Linking the iPhone to the computer that writes notes: scan the code it shows, or type it.
struct LinkView: View {
    var onDone: () -> Void
    var showSkip = false
    @State private var scanning = false
    @State private var typing = false
    @State private var address = ""
    @State private var code = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text").font(.system(size: 48)).foregroundStyle(.tint)
                    Text("Notes").font(.title.bold())
                    Text("Your notes computer turns each transcript into study notes. Show the link code on it and scan it here. You can skip this and do it later in Settings.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                Button("Scan Code", systemImage: "qrcode.viewfinder") { scanning = true }
                    .disabled(working || !DataScannerViewController.isSupported)
                Button("Enter Code", systemImage: "keyboard") { withAnimation { typing.toggle() } }
                    .disabled(working)
            }
            if typing {
                Section {
                    TextField("Computer address", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Code", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Button("Link") {
                        link(.init(urls: [NotesLink.normalize(address)], code: code))
                    }
                    .disabled(address.isEmpty || code.count < 8 || working)
                } footer: {
                    Text("Both are shown on the computer under the code.")
                }
            }
            if working {
                Section { HStack { ProgressView(); Text("Linking…").padding(.leading, 6) } }
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if showSkip {
                Button("Not Now", action: onDone)
                    .padding(.bottom, 8)
            }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                QRScanner { text in
                    scanning = false
                    if let p = NotesLink.parse(text) { link(p) } else { error = "That isn't a Chalk link code." }
                }
                .ignoresSafeArea()
                .navigationTitle("Scan Code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { scanning = false } }
                }
            }
        }
        .onOpenURL { url in
            if let p = NotesLink.parse(url.absoluteString) { link(p) }
        }
    }

    private func link(_ p: NotesLink.Pending) {
        working = true
        error = nil
        Task {
            do {
                try await NotesLink.link(p)
                working = false
                NotesSync.shared.kickAll()
                await GroqEngine.refreshKey()
                TranscriptionService.shared.kick()
                onDone()
            } catch {
                working = false
                self.error = error.localizedDescription
            }
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                          isHighlightingEnabled: true)
        v.delegate = context.coordinator
        return v
    }

    // startScanning fails before the scanner is on screen, which left the camera showing but never reading codes
    func updateUIViewController(_ v: DataScannerViewController, context: Context) {
        guard !v.isScanning, !context.coordinator.done else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if !v.isScanning { try? v.startScanning() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        var done = false

        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            check(s, items)
        }

        func dataScanner(_ s: DataScannerViewController, didUpdate items: [RecognizedItem], allItems: [RecognizedItem]) {
            check(s, items)
        }

        func dataScanner(_ s: DataScannerViewController, didTapOn item: RecognizedItem) {
            check(s, [item])
        }

        private func check(_ s: DataScannerViewController, _ items: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let b) = item, let v = b.payloadStringValue, v.hasPrefix("chalk://") {
                    done = true
                    s.stopScanning()
                    found(v)
                    return
                }
            }
        }
    }
}

/// The Notes section of Settings.
struct NotesSettingsSection: View {
    @Binding var linked: Bool
    @Binding var showLink: Bool
    @State private var confirmUnlink = false

    var body: some View {
        Section {
            if linked {
                LabeledContent {
                    Text(NotesLink.host)
                } label: {
                    Label("Notes Server", systemImage: "desktopcomputer")
                }
                Button(role: .destructive) { confirmUnlink = true } label: {
                    Label("Unlink", systemImage: "link")
                }
                .foregroundStyle(.red)
            } else {
                Button { showLink = true } label: { Label("Set Up Notes", systemImage: "doc.text") }
            }
        } header: {
            Text("Notes")
        } footer: {
            Text(linked ? "Writes notes after each class." : "Study notes from each transcript.")
        }
        .confirmationDialog("Unlink this computer?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { NotesLink.unlink(); linked = false }
        } message: {
            Text("Notes you already have stay on this iPhone.")
        }
    }
}
