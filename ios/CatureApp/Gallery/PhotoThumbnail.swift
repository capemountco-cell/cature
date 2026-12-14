import SwiftUI
import UIKit

/// Loads cached renders from disk without blocking the main thread.
enum RenderLoader {
    static func image(at url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { ImageCache.shared.image(at: url) }.value
    }
}

/// Aspect-filled thumbnail (square by default) of a photograph's current look.
struct PhotoThumbnail: View {
    let photo: PhotoRecord
    @EnvironmentObject private var darkroom: Darkroom
    @State private var image: UIImage?
    @State private var loadedPath: String?
    @State private var requestedRender = false

    /// Width / height of the tile (1 = square).
    var aspect: CGFloat = 1

    init(photo: PhotoRecord) { self.photo = photo }

    init(photo: PhotoRecord, aspect: CGFloat) {
        self.photo = photo
        self.aspect = aspect
    }

    var body: some View {
        let url = darkroom.thumbURL(photo)
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                ZStack {
                    Theme.surface
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                    if image == nil || darkroom.developing.contains(photo.id) {
                        ProgressView().tint(Theme.secondary).scaleEffect(0.8)
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: "\(url.path)#\(darkroom.renderTick)") { await load(url) }
            .accessibilityLabel("Photograph, \(photo.profileName)")
    }

    private func load(_ url: URL) async {
        if loadedPath == url.path, image != nil { return }
        if let loaded = await RenderLoader.image(at: url) {
            image = loaded
            loadedPath = url.path
        } else if !requestedRender, !darkroom.developing.contains(photo.id) {
            // The render is missing (cache cleared or look just changed): develop it once.
            requestedRender = true
            darkroom.refreshRenders(for: photo)
        }
    }
}
