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

/// Touch-and-hold that reports `true` only while the finger stays down after the hold has been recognised.
struct HoldToReveal: ViewModifier {
    @GestureState private var held = false
    let onChange: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.3, maximumDistance: 12)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .updating($held) { value, state, _ in
                        if case .second(true, _) = value { state = true }
                    }
            )
            .onChange(of: held) { _, now in onChange(now) }
    }
}

extension View {
    func holdToReveal(_ onChange: @escaping (Bool) -> Void) -> some View { modifier(HoldToReveal(onChange: onChange)) }
}

/// Small frosted marker shown while the original look is on screen.
struct OriginalLookBadge: View {
    var loading = false
    var body: some View {
        HStack(spacing: 6) {
            if loading { ProgressView().tint(Theme.text).scaleEffect(0.7) }
            Text("Original").font(Theme.label(11, weight: .bold)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityHidden(true)
    }
}

/// A library tile. A tap opens (or selects) the photograph. Touch and hold calls `onHold` when given;
/// otherwise it shows the photograph as it was captured, without the film look, while the finger stays down.
struct LibraryTile<Content: View>: View {
    let photo: PhotoRecord
    var cornerRadius: CGFloat = 2
    var onHold: (() -> Void)? = nil
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @EnvironmentObject private var darkroom: Darkroom
    @State private var holding = false
    @State private var pinned = false          // VoiceOver / Switch Control toggle
    @State private var swallowTap = false
    @State private var original: UIImage?

    private var revealing: Bool { holding || pinned }

    var body: some View {
        Button {
            if swallowTap { swallowTap = false; return }
            action()
        } label: {
            content()
                .overlay {
                    if revealing, let original {
                        Image(uiImage: original).resizable().scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .bottom) {
                    if revealing { OriginalLookBadge(loading: original == nil).padding(8).transition(.opacity) }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .animation(.easeOut(duration: 0.15), value: revealing)
                .animation(.easeOut(duration: 0.15), value: original != nil)
        }
        .buttonStyle(.plain)
        .holdToReveal { now in
            if now, let onHold {
                swallowTap = true
                onHold()
                return
            }
            holding = now
            if now {
                swallowTap = true
                Haptics.tap()
            } else {
                // Lifting the finger after a hold must not also open the photograph.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { swallowTap = false }
            }
        }
        .task(id: "\(revealing)#\(darkroom.originalLookURL(photo, thumb: true).lastPathComponent)") {
            guard revealing else { return }
            original = await darkroom.originalLookImage(for: photo, thumb: true)
        }
        .accessibilityHint(onHold == nil ? "Touch and hold to see the photograph without its look." : "")
        .accessibilityAction(named: pinned ? "Show developed look" : "Show original look") { pinned.toggle() }
        .accessibilityValue(revealing ? "Showing original" : "")
    }
}
