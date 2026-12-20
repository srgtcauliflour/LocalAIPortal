import Photos
import SwiftUI
import UIKit

struct GalleryItem: Identifiable, Hashable {
    let url: URL
    var id: String { url.lastPathComponent }
}

@MainActor
final class GalleryStore: ObservableObject {
    @Published private(set) var items: [GalleryItem] = []

    init() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: Storage.gallery, includingPropertiesForKeys: nil)) ?? []
        items = urls.filter { $0.pathExtension == "png" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map(GalleryItem.init)
    }

    func add(_ image: UIImage) async throws -> GalleryItem {
        let name = "\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID()).png"
        let url = Storage.gallery.appendingPathComponent(name)
        try await Task.detached(priority: .utility) {
            guard let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
            var folder = url.deletingLastPathComponent()
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        }.value
        let item = GalleryItem(url: url)
        items.insert(item, at: 0)
        return item
    }

    func delete(_ item: GalleryItem) throws {
        try FileManager.default.removeItem(at: item.url)
        items.removeAll { $0.id == item.id }
    }
}

struct GalleryView: View {
    let onEdit: (UIImage) -> Void
    @EnvironmentObject private var gallery: GalleryStore
    @State private var path: [GalleryItem] = []
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 4)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if gallery.items.isEmpty {
                    ContentUnavailableView(
                        "No saved images", systemImage: "photo.on.rectangle",
                        description: Text("Tap Save in Studio to keep a result on this iPhone."))
                        .padding(.top, 80)
                }
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(gallery.items) { item in
                        NavigationLink(value: item) {
                            Thumbnail(url: item.url)
                        }
                    }
                }
                .padding(4)
            }
            .navigationTitle("Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: GalleryItem.self) { item in
                GalleryDetail(item: item) { image in
                    onEdit(image)
                    dismiss()
                }
            }
        }
        .studioShield()
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var preview: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let preview { Image(uiImage: preview).resizable().scaledToFill() }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: url) {
                preview = await UIImage(contentsOfFile: url.path)?
                    .byPreparingThumbnail(ofSize: CGSize(width: 300, height: 300))
            }
    }
}

struct ExportPhoto: View {
    let image: UIImage
    @State private var saved = false
    @State private var saving = false
    @State private var failure = false

    var body: some View {
        Button {
            saving = true
            Task {
                defer { saving = false }
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.creationRequestForAsset(from: image)
                    }
                    saved = true
                } catch {
                    failure = true
                }
            }
        } label: {
            Label(saved ? "Exported" : "Save to Photos", systemImage: saved ? "checkmark" : "square.and.arrow.down")
        }
        .disabled(saving || saved)
        .alert("Couldn’t export to Photos", isPresented: $failure) {
            Button("OK", role: .cancel) {}
        } message: { Text("Check Photos access and available storage.") }
    }
}

private struct GalleryDetail: View {
    let item: GalleryItem
    let onEdit: (UIImage) -> Void
    @EnvironmentObject private var gallery: GalleryStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var failure = false

    var body: some View {
        VStack {
            if let image = UIImage(contentsOfFile: item.url.path) {
                Image(uiImage: image).resizable().scaledToFit()
                Spacer()
                Button("Edit in Studio") { onEdit(image) }.buttonStyle(.borderedProminent)
                HStack(spacing: 36) {
                    ExportPhoto(image: image)
                    ShareLink(item: item.url) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) { confirm = true } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .confirmationDialog("Delete this saved image?", isPresented: $confirm) {
                        Button("Delete from gallery", role: .destructive) {
                            do {
                                try gallery.delete(item)
                                dismiss()
                            } catch { failure = true }
                        }
                    }
                }
                .labelStyle(.iconOnly).font(.title2).padding()
                if failure { Text("Couldn’t delete the image.").foregroundStyle(.red) }
            } else {
                ContentUnavailableView("Image unavailable", systemImage: "photo")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
