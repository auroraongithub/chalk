import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Reads the text out of slides, photos of the board, PDFs and text files.
enum MaterialText {
    static func from(image: UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        return await withCheckedContinuation { cont in
            let req = VNRecognizeTextRequest { r, _ in
                let lines = (r.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                cont.resume(returning: lines.joined(separator: "\n"))
            }
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.automaticallyDetectsLanguage = true
            let h = VNImageRequestHandler(cgImage: cg, orientation: image.cgOrientation)
            DispatchQueue.global(qos: .userInitiated).async {
                do { try h.perform([req]) } catch { cont.resume(returning: "") }
            }
        }
    }

    static func from(file url: URL) async -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true, let doc = PDFDocument(url: url) {
            var pages: [String] = []
            for i in 0..<doc.pageCount {
                if let t = doc.page(at: i)?.string, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pages.append("[Page \(i + 1)]\n" + t)
                } else if let page = doc.page(at: i) {
                    // a scanned page: read it like a photo
                    let img = page.thumbnail(of: CGSize(width: 1600, height: 2200), for: .mediaBox)
                    let t = await from(image: img)
                    if !t.isEmpty { pages.append("[Page \(i + 1)]\n" + t) }
                }
            }
            return pages.joined(separator: "\n\n")
        }
        if type?.conforms(to: .image) == true, let d = try? Data(contentsOf: url), let img = UIImage(data: d) {
            return await from(image: img)
        }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

extension UIImage {
    var cgOrientation: CGImagePropertyOrientation {
        switch imageOrientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}

/// The ways to add material to a class: photos, the camera, files, or typed text.
struct AddMaterialMenu: View {
    let lectureID: String
    var at: Double?
    @Binding var status: String?
    /// Just a + (the Materials tab's header), instead of "Add Material".
    var compact = false
    var onAdded: () -> Void = {}
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickPhotos = false
    @State private var camera = false
    @State private var files = false
    @State private var typing = false
    @State private var text = ""

    var body: some View {
        Menu {
            Button("Take Photo", systemImage: "camera") { camera = true }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button("Photo Library", systemImage: "photo.on.rectangle") { pickPhotos = true }
            Button("Files", systemImage: "folder") { files = true }
            Button("Text", systemImage: "text.alignleft") { typing = true }
        } label: {
            if compact {
                Image(systemName: "plus").font(.body.weight(.medium)).accessibilityLabel("Add Material")
            } else {
                Label("Add Material", systemImage: "paperclip")
            }
        }
        .photosPicker(isPresented: $pickPhotos, selection: $photos, maxSelectionCount: 20, matching: .images)
        .onChange(of: photos) {
            let items = photos
            photos = []
            guard !items.isEmpty else { return }
            Task {
                status = "Reading \(items.count == 1 ? "photo" : "\(items.count) photos")…"
                var parts: [String] = []
                for (i, it) in items.enumerated() {
                    if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                        let t = await MaterialText.from(image: img)
                        keep("Photo", "photo", t, img.jpegData(compressionQuality: 0.8), "jpg")
                        if !t.isEmpty { parts.append(items.count > 1 ? "[Photo \(i + 1)]\n" + t : t) }
                    }
                }
                add(parts.joined(separator: "\n\n"), name: items.count == 1 ? "Photo" : "\(items.count) photos", kind: "photo")
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraView { img in
                camera = false
                guard let img else { return }
                Task {
                    status = "Reading photo…"
                    let t = await MaterialText.from(image: img)
                    keep("Photo", "photo", t, img.jpegData(compressionQuality: 0.8), "jpg")
                    add(t, name: "Photo", kind: "photo")
                }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf, .image, .plainText, .text], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r, !urls.isEmpty else { return }
            Task {
                status = "Reading \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files")…"
                var parts: [String] = []
                for u in urls {
                    let t = await MaterialText.from(file: u)
                    let access = u.startAccessingSecurityScopedResource()
                    keep(u.lastPathComponent, "file", t, try? Data(contentsOf: u), u.pathExtension.isEmpty ? "dat" : u.pathExtension)
                    if access { u.stopAccessingSecurityScopedResource() }
                    if !t.isEmpty { parts.append(urls.count > 1 ? "[\(u.lastPathComponent)]\n" + t : t) }
                }
                add(parts.joined(separator: "\n\n"), name: urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files", kind: "file")
            }
        }
        .sheet(isPresented: $typing) {
            NavigationStack {
                Form {
                    TextField("Paste or type", text: $text, axis: .vertical).lineLimit(8...30)
                }
                .navigationTitle("Add Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { typing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add", systemImage: "checkmark") {
                            typing = false
                            keep("Text", "text", text, nil, "")
                            add(text, name: "Text", kind: "text")
                            text = ""
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    /// The original stays on the phone (the Materials tab), whether or not text was found in it.
    private func keep(_ name: String, _ kind: String, _ text: String, _ data: Data?, _ ext: String) {
        MaterialStore.add(lectureID, name: name, kind: kind, text: text, t: at, data: data, ext: ext)
        onAdded()
    }

    private func add(_ t: String, name: String, kind: String) {
        let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            status = "No text found."
            clear()
            return
        }
        NotesSync.shared.addMaterial(lectureID, .init(name: name, kind: kind, text: clean, t: at))
        status = "Added. The notes will include it."
        clear()
    }

    private func clear() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            status = nil
        }
    }
}

struct CameraView: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ p: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }

        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}
