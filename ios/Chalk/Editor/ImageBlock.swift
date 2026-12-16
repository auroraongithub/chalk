import SwiftUI
import UIKit
import PhotosUI

/// Saves picked photos next to the notes, so the Markdown can point at them with a relative path.
enum ImageStore {
    private static let cache = NSCache<NSURL, UIImage>()

    /// Writes a JPEG (longest side at most 1600 px) into `base/images/` and returns its path, like `images/ab12cd34.jpg`.
    static func save(_ data: Data, in base: URL) -> String? {
        guard let img = UIImage(data: data) else { return nil }
        return save(img, in: base)
    }

    static func save(_ img: UIImage, in base: URL) -> String? {
        let dir = base.appending(path: "images", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scaled = downscale(img, to: 1600)
        guard let jpg = scaled.jpegData(compressionQuality: 0.8) else { return nil }
        let name = "images/\(UUID().uuidString.prefix(8).lowercased()).jpg"
        do { try jpg.write(to: base.appending(path: name)) } catch { return nil }
        return name
    }

    static func load(_ url: URL) -> UIImage? {
        if let c = cache.object(forKey: url as NSURL) { return c }
        guard let img = UIImage(contentsOfFile: url.path(percentEncoded: false)) else { return nil }
        cache.setObject(img, forKey: url as NSURL)
        return img
    }

    private static func downscale(_ img: UIImage, to side: CGFloat) -> UIImage {
        let s = img.size
        let k = min(1, side / max(s.width, s.height))
        guard k < 1 else { return img }
        let size = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// An image in the notes. Tap it to show the handle, then drag the handle to resize it (never wider than the screen).
struct ImageBlock: View {
    let row: Row
    let doc: EditorDocument
    let readOnly: Bool
    @State private var avail: CGFloat = 0
    @State private var live: CGFloat?
    @State private var start: CGFloat = 0

    private static let minWidth: CGFloat = 80

    private var selected: Bool { doc.selectedImage == row.id && !readOnly }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { avail = $0 }
            .padding(.vertical, 4)
    }

    private var width: CGFloat {
        guard avail > 0 else { return 0 }
        let w = live ?? row.width.map { CGFloat($0) } ?? avail
        return min(max(w, Self.minWidth), avail)
    }

    @ViewBuilder private var content: some View {
        let url = doc.imageURL(row.url)
        if let url, url.isFileURL, let img = ImageStore.load(url) {
            frame(Image(uiImage: img).resizable(), aspect: img.size.width / max(img.size.height, 1))
        } else if let url, !url.isFileURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    frame(image.resizable(), aspect: nil)
                } else {
                    missing
                }
            }
        } else {
            missing
        }
    }

    private var missing: some View {
        Label(row.text.isEmpty ? "Image" : row.text, systemImage: "photo").foregroundStyle(.secondary)
    }

    private func frame(_ image: Image, aspect: CGFloat?) -> some View {
        image
            .aspectRatio(aspect, contentMode: .fit)
            .frame(width: width)
            .clipShape(.rect(cornerRadius: 6))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .overlay(alignment: .trailing) {
                if selected { handle }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !readOnly else { return }
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                withAnimation(.smooth(duration: 0.2)) { doc.selectedImage = selected ? nil : row.id }
            }
            .accessibilityElement()
            .accessibilityLabel(row.text.isEmpty ? "Image" : row.text)
            .accessibilityAddTraits(.isImage)
            .accessibilityAdjustableAction { dir in
                guard !readOnly else { return }
                let step = avail / 10
                let w = min(max(width + (dir == .increment ? step : -step), Self.minWidth), avail)
                doc.setWidth(row.id, w >= avail - 1 ? nil : Double(w))
            }
    }

    /// The bar on the right edge, like resizing an image in Notion.
    private var handle: some View {
        Capsule()
            .fill(.white)
            .stroke(Color.accentColor, lineWidth: 1.5)
            .frame(width: 8, height: 40)
            .shadow(radius: 1)
            .frame(width: 32, height: 64)
            .contentShape(Rectangle())
            .offset(x: 16)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { g in
                        if live == nil { start = width }
                        live = min(max(start + g.translation.width, Self.minWidth), avail)
                    }
                    .onEnded { _ in
                        guard let w = live else { return }
                        doc.setWidth(row.id, w >= avail - 1 ? nil : Double(w.rounded()))
                        live = nil
                    }
            )
            .sensoryFeedback(.selection, trigger: live == avail)
            .accessibilityHidden(true)
    }
}

/// Picks one photo and puts it into the notes. Set `request` to the row it goes after (or `.some(nil)` for the end).
struct ImagePicker: ViewModifier {
    let doc: EditorDocument
    @Binding var request: UUID??
    @State private var presented = false
    @State private var at: UUID?
    @State private var item: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $presented, selection: $item, matching: .images)
            .onChange(of: request) { _, r in
                guard let r else { return }
                at = r
                request = nil
                presented = true
            }
            .onChange(of: item) { _, picked in
                guard let picked else { return }
                item = nil
                let at = at
                Task {
                    guard let data = try? await picked.loadTransferable(type: Data.self), let base = doc.baseDir,
                          let path = ImageStore.save(data, in: base) else { return }
                    withAnimation(.smooth) { doc.placeImage(path, at: at) }
                }
            }
    }
}
