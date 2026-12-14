import SwiftUI
import UIKit
import CatureCore

/// One photograph, full screen: zoom, favourite, edit, export, details.
/// Swipe left or right (or use the VoiceOver actions) to move through `siblings`.
struct PhotoDetailScreen: View {
    private let siblings: [PhotoRecord]
    @State private var current: PhotoRecord
    @State private var slideEdge: Edge = .trailing
    private var photo: PhotoRecord { current }
    @EnvironmentObject private var darkroom: Darkroom
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var loadedPath: String?
    @State private var requestedRender = false
    @State private var showInfo = false
    @State private var showEditor = false
    @State private var exportSelection: PhotoSelection?
    @State private var confirmDelete = false
    @State private var confirmRevert = false
    @State private var removed = false
    @State private var holding = false
    @State private var pinnedOriginal = false
    @State private var original: UIImage?
    @State private var originalFor: UUID?

    /// True while the photograph is shown as captured, without its look.
    private var revealing: Bool { holding || pinnedOriginal }

    /// `siblings` is the ordered list the photograph was opened from; leave it empty for a single photograph.
    init(photo: PhotoRecord, among siblings: [PhotoRecord] = []) {
        self.siblings = siblings
        _current = State(initialValue: photo)
    }

    private var position: Int? { siblings.firstIndex { $0.id == current.id } }

    /// Moves to the neighbouring photograph. `step` is +1 for the next one, -1 for the previous.
    private func move(_ step: Int) {
        guard let index = position else { return }
        let target = index + step
        guard siblings.indices.contains(target) else { Haptics.warning(); return }
        slideEdge = step > 0 ? .trailing : .leading
        Haptics.tick()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            image = nil
            loadedPath = nil
            requestedRender = false
            original = nil
            originalFor = nil
            pinnedOriginal = false
            current = siblings[target]
        }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if !removed { live }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var live: some View {
        let url = darkroom.previewURL(photo)
        return VStack(spacing: 0) {
            ZoomableImage(image: revealing && originalFor == photo.id ? (original ?? image) : image,
                          onSwipe: siblings.count > 1 ? { move($0) } : nil)
                .id(photo.id)
                .transition(.asymmetric(insertion: .move(edge: slideEdge).combined(with: .opacity), removal: .opacity))
                .holdToReveal { now in
                    holding = now
                    if now { Haptics.tap() }
                }
                .accessibilityHint("Touch and hold to see the photograph without its look.")
                .accessibilityValue(revealing ? "Showing original" : "")
                .accessibilityAction(named: "Next photograph") { move(1) }
                .accessibilityAction(named: "Previous photograph") { move(-1) }
                .accessibilityAction(named: pinnedOriginal ? "Show developed look" : "Show original look") { pinnedOriginal.toggle() }
                .overlay {
                    if image == nil || darkroom.developing.contains(photo.id) {
                        ProgressView().tint(Theme.champagne)
                    }
                }
                .overlay(alignment: .top) {
                    if revealing {
                        OriginalLookBadge(loading: original == nil || originalFor != photo.id).padding(.top, 12).transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: revealing)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            caption
            actionBar
        }
        .task(id: "\(url.path)#\(darkroom.renderTick)") { await load(url) }
        .task(id: "\(revealing)#\(darkroom.originalLookURL(photo, thumb: false).lastPathComponent)") {
            guard revealing else { return }
            let target = photo
            let loaded = await darkroom.originalLookImage(for: target, thumb: false)
            if target.id == photo.id { original = loaded; originalFor = target.id }
        }
        .sheet(isPresented: $showInfo) {
            PhotoInfoSheet(photo: photo)
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $showEditor) {
            EditorScreen(photo: photo)
        }
        .sheet(item: $exportSelection) { item in
            ExportSheet(photos: item.photos)
        }
        .confirmationDialog("Delete this photograph?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deletePhoto() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The original and every edit are removed from this iPhone. This can't be undone.")
        }
        .confirmationDialog("Revert to the look this photograph was taken with?", isPresented: $confirmRevert, titleVisibility: .visible) {
            Button("Revert") { darkroom.revertToOriginal(photo) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your edits are replaced by the original film profile and settings. The original file is never changed.")
        }
    }

    private var caption: some View {
        HStack(spacing: 8) {
            Text(revealing ? "Original" : photo.profileName).font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.text)
            Badge(text: photo.captureFormat.badge)
            Spacer()
            if let position, siblings.count > 1 {
                Text("\(position + 1) of \(siblings.count)")
                    .font(Theme.mono(11)).foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Photograph \(position + 1) of \(siblings.count)")
            }
            Text(photo.capturedAt.formatted(date: .abbreviated, time: .shortened))
                .font(Theme.mono(11)).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    /// Everything is in the thumb zone: secondary actions in a row, Edit as the large primary pill.
    private var actionBar: some View {
        VStack(spacing: 10) {
            HStack {
                IconButton(systemName: photo.isFavorite ? "heart.fill" : "heart",
                           label: photo.isFavorite ? "Remove from favourites" : "Add to favourites",
                           active: photo.isFavorite, size: 22) { darkroom.toggleFavorite(photo) }
                Spacer()
                IconButton(systemName: "square.and.arrow.up", label: "Export or share", size: 22) {
                    exportSelection = PhotoSelection(photos: [photo])
                }
                Spacer()
                IconButton(systemName: "info.circle", label: "Details", size: 22) { showInfo = true }
                Spacer()
                Menu {
                    Button { confirmRevert = true } label: { Label("Revert to original look", systemImage: "arrow.uturn.backward") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .frame(width: Theme.minTouch, height: Theme.minTouch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More")
            }
            .padding(.horizontal, 12)
            HStack(spacing: 10) {
                Button { dismiss() } label: { Label("Library", systemImage: "chevron.left") }
                    .buttonStyle(ThumbPillButtonStyle(primary: false))
                    .frame(maxWidth: 140)
                Button { showEditor = true } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                    .buttonStyle(ThumbPillButtonStyle(primary: true))
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func load(_ url: URL) async {
        if loadedPath == url.path, image != nil { return }
        if let loaded = await RenderLoader.image(at: url) {
            image = loaded
            loadedPath = url.path
            return
        }
        // Show the thumbnail while the preview develops.
        if image == nil, let thumb = await RenderLoader.image(at: darkroom.thumbURL(photo)) { image = thumb }
        if !requestedRender, !darkroom.developing.contains(photo.id) {
            requestedRender = true
            darkroom.refreshRenders(for: photo)
        }
    }

    private func deletePhoto() {
        let doomed = photo
        let room = darkroom
        removed = true
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { room.delete([doomed]) }
    }
}

/// Pinch to zoom, drag to pan, double-tap to toggle 1x / 2.5x.
/// When the picture is not zoomed, a horizontal swipe reports +1 (next) or -1 (previous) to `onSwipe`.
struct ZoomableImage: View {
    let image: UIImage?
    var onSwipe: ((Int) -> Void)? = nil
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .offset(offset)
                        .accessibilityLabel("Photograph")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .clipped()
            .gesture(magnify(in: geo.size))
            .simultaneousGesture(pan(in: geo.size))
            .onTapGesture(count: 2) {
                withAnimation(.easeOut(duration: 0.2)) {
                    if scale > 1.01 { scale = 1; offset = .zero } else { scale = 2.5 }
                    baseScale = scale; baseOffset = offset
                }
            }
        }
    }

    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(baseScale * value.magnification, 1), 8)
                offset = clamped(offset, in: size)
            }
            .onEnded { _ in
                baseScale = scale
                if scale <= 1.01 { withAnimation(.easeOut(duration: 0.15)) { offset = .zero } }
                baseOffset = offset
            }
    }

    private func pan(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard scale > 1.01 else { return }
                let next = CGSize(width: baseOffset.width + value.translation.width, height: baseOffset.height + value.translation.height)
                offset = clamped(next, in: size)
            }
            .onEnded { value in
                baseOffset = offset
                guard scale <= 1.01, let onSwipe else { return }
                let dx = value.translation.width, dy = value.translation.height
                if abs(dx) > 60, abs(dx) > abs(dy) * 1.5 { onSwipe(dx < 0 ? 1 : -1) }
            }
    }

    private func clamped(_ o: CGSize, in size: CGSize) -> CGSize {
        let maxX = max(0, (scale - 1) * size.width / 2), maxY = max(0, (scale - 1) * size.height / 2)
        return CGSize(width: min(max(o.width, -maxX), maxX), height: min(max(o.height, -maxY), maxY))
    }
}

/// Technical details of a photograph.
struct PhotoInfoSheet: View {
    let photo: PhotoRecord

    var body: some View {
        SheetScaffold(title: "Details") {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(photo.profileName).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                                Badge(text: photo.captureFormat.badge)
                            }
                            Text(photo.captureFormat.provenance).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                            if let note = photo.fusionNote, !note.isEmpty {
                                Text(note).font(Theme.body(13)).foregroundStyle(Theme.champagne)
                            }
                        }
                    }
                    Card {
                        VStack(spacing: 0) {
                            ForEach(rows, id: \.0) { row in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.0).font(Theme.body(14)).foregroundStyle(Theme.secondary)
                                    Spacer(minLength: 12)
                                    Text(row.1).font(Theme.mono(13)).foregroundStyle(Theme.text).multilineTextAlignment(.trailing)
                                }
                                .frame(minHeight: 36)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private var rows: [(String, String)] {
        var out: [(String, String)] = []
        out.append(("Taken", photo.capturedAt.formatted(date: .long, time: .shortened)))
        out.append(("Mode", photo.captureMode.title))
        if let v = photo.iso, v > 0 { out.append(("ISO", String(Int(v.rounded())))) }
        if let v = photo.shutterSeconds, v > 0 { out.append(("Shutter", ExposureMath.shutterLabel(v))) }
        if let v = photo.aperture, v > 0 { out.append(("Aperture", String(format: "f/%.1f", v))) }
        if let v = photo.focalLength, v > 0 { out.append(("Focal length", String(format: "%.1f mm", v))) }
        if let v = photo.lensName, !v.isEmpty { out.append(("Lens", v)) }
        if let v = photo.whiteBalanceKelvin, v > 0 { out.append(("White balance", ExposureMath.kelvinLabel(v))) }
        if photo.width > 0, photo.height > 0 {
            out.append(("Dimensions", "\(photo.width) × \(photo.height) (\(String(format: "%.1f", photo.megapixels)) MP)"))
        }
        out.append(("Original size", ByteFormat.string(photo.byteSize)))
        if photo.originals.count > 1 { out.append(("Frames", String(photo.originals.count))) }
        if let s = photo.sceneKind { out.append(("Scene", s.title)) }
        if let lat = photo.latitude, let lon = photo.longitude {
            out.append(("Location", String(format: "%.4f, %.4f", lat, lon)))
        }
        return out
    }
}
