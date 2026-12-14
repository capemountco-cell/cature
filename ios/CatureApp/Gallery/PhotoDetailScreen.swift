import SwiftUI
import UIKit
import CatureCore

/// One photograph, full screen: zoom, favourite, edit, export, details.
/// Swipe left or right (or use the VoiceOver actions) to move through `siblings`; swipe down, or
/// the back pill, to close. Presented full screen on its own, never inside another sheet.
struct PhotoDetailScreen: View {
    private let siblings: [PhotoRecord]
    @State private var current: PhotoRecord
    /// How far the photographs are dragged sideways right now; the neighbours ride along beside it.
    @State private var dragX: CGFloat = 0
    @State private var pageWidth: CGFloat = 390
    @State private var settling = false
    /// Developed previews of the photographs either side, so a swipe never shows an empty frame.
    @State private var neighbourImages: [UUID: UIImage] = [:]
    @State private var flashText: String?
    @State private var flashToken = 0
    private let pageGap: CGFloat = 14
    /// Where the back pill goes ("Library", "Roll").
    private let backLabel: String
    /// How far the photograph is pulled down to close; it follows the finger and the background fades.
    @State private var dismissY: CGFloat = 0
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
    init(photo: PhotoRecord, among siblings: [PhotoRecord] = [], backLabel: String = "Library") {
        self.siblings = siblings
        self.backLabel = backLabel
        _current = State(initialValue: photo)
    }

    private var position: Int? { siblings.firstIndex { $0.id == current.id } }

    private var previous: PhotoRecord? { position.flatMap { siblings.indices.contains($0 - 1) ? siblings[$0 - 1] : nil } }
    private var next: PhotoRecord? { position.flatMap { siblings.indices.contains($0 + 1) ? siblings[$0 + 1] : nil } }

    /// Moves to the neighbouring photograph with the same slide a swipe makes.
    /// `step` is +1 for the next one, -1 for the previous (VoiceOver actions and the filmstrip use it).
    private func move(_ step: Int) {
        guard let index = position, !settling else { return }
        guard siblings.indices.contains(index + step) else { bump(atEnd: step > 0); return }
        slide(step)
    }

    private func dragChanged(_ dx: CGFloat) {
        guard !settling, siblings.count > 1 else { return }
        // Past either end the photograph only gives a little, so the edge is felt.
        let blocked = (dx > 0 && previous == nil) || (dx < 0 && next == nil)
        dragX = blocked ? dx / 3 : dx
    }

    private func dragEnded(_ dx: CGFloat, predicted: CGFloat) {
        guard !settling, siblings.count > 1 else { return }
        let threshold = pageWidth * 0.3
        var step = 0
        if dx < -threshold || predicted < -pageWidth * 0.6 { step = 1 }
        if dx > threshold || predicted > pageWidth * 0.6 { step = -1 }
        if step != 0, let index = position, siblings.indices.contains(index + step) {
            slide(step)
        } else {
            if step != 0 { bump(atEnd: step > 0) }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { dragX = 0 }
        }
    }

    private func slide(_ step: Int) {
        guard let index = position else { return }
        let target = siblings[index + step]
        settling = true
        Haptics.tick()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.92)) {
            dragX = -CGFloat(step) * (pageWidth + pageGap)
        } completion: {
            show(target)
        }
    }

    /// Makes `target` the current photograph without animation: by now it is already on screen.
    private func show(_ target: PhotoRecord) {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            image = neighbourImages[target.id]
            loadedPath = nil
            requestedRender = false
            original = nil
            originalFor = nil
            pinnedOriginal = false
            current = target
            dragX = 0
        }
        settling = false
        if let index = position { flash("\(index + 1) of \(siblings.count)") }
    }

    /// Filmstrip taps can jump several photographs: a quick crossfade.
    private func jump(to target: PhotoRecord) {
        guard target.id != current.id, !settling else { return }
        guard let from = position, let to = siblings.firstIndex(where: { $0.id == target.id }) else { return }
        if abs(to - from) == 1 { slide(to - from); return }
        Haptics.tick()
        show(target)
    }

    private func bump(atEnd: Bool) {
        Haptics.warning()
        flash(atEnd ? "Last photograph" : "First photograph")
    }

    private func flash(_ text: String) {
        flashToken += 1
        let token = flashToken
        withAnimation(.easeOut(duration: 0.15)) { flashText = text }
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            if token == flashToken { withAnimation(.easeIn(duration: 0.25)) { flashText = nil } }
        }
    }

    /// Loads the developed previews either side of the current photograph (thumbnails first).
    private func loadNeighbours() async {
        let wanted = [previous, next].compactMap { $0 }
        neighbourImages = neighbourImages.filter { id, _ in wanted.contains { $0.id == id } }
        for photo in wanted where neighbourImages[photo.id] == nil {
            if let thumb = await RenderLoader.image(at: darkroom.thumbURL(photo)) { neighbourImages[photo.id] = thumb }
            if let preview = await RenderLoader.image(at: darkroom.previewURL(photo)) { neighbourImages[photo.id] = preview }
        }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
                .opacity(1 - min(dismissY / 400, 0.6))
            if !removed { live }
        }
        .presentationBackground(.clear)
        .accessibilityAction(.escape) { dismiss() }
    }

    private func dismissDragChanged(_ dy: CGFloat) { dismissY = max(0, dy) }

    private func dismissDragEnded(_ dy: CGFloat, predicted: CGFloat) {
        if dy > 120 || predicted > 320 {
            dismiss()
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dismissY = 0 }
        }
    }

    private var live: some View { sheets(liveContent) }

    private var liveContent: some View {
        let url = darkroom.previewURL(photo)
        let pull = min(dismissY / 300, 1)
        return VStack(spacing: 0) {
            pager
                .offset(y: dismissY)
                .scaleEffect(1 - pull * 0.15)
            Group {
                caption
                if siblings.count > 1 {
                    Filmstrip(photos: siblings, currentID: current.id, onPick: { jump(to: $0) }, onStep: { move($0) })
                }
                actionBar
            }
            .opacity(1 - pull)
        }
        .task(id: "\(url.path)#\(darkroom.renderTick)") { await load(url) }
        .task(id: "\(current.id)#\(darkroom.renderTick)") { await loadNeighbours() }
        .task(id: "\(revealing)#\(darkroom.originalLookURL(photo, thumb: false).lastPathComponent)") {
            guard revealing else { return }
            let target = photo
            let loaded = await darkroom.originalLookImage(for: target, thumb: false)
            if target.id == photo.id { original = loaded; originalFor = target.id }
        }
    }

    /// The current photograph between its neighbours. A drag moves all three together.
    private var pager: some View {
        GeometryReader { geo in
            ZStack {
                if let previous {
                    NeighbourImage(image: neighbourImages[previous.id])
                        .offset(x: dragX - geo.size.width - pageGap)
                }
                currentPage
                    .offset(x: dragX)
                if let next {
                    NeighbourImage(image: neighbourImages[next.id])
                        .offset(x: dragX + geo.size.width + pageGap)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay(alignment: .top) {
                if let flashText {
                    Text(flashText)
                        .font(Theme.body(13, weight: .semibold)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 12)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { pageWidth = geo.size.width }
            .onChange(of: geo.size.width) { _, w in pageWidth = w }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var currentPage: some View {
            ZoomableImage(image: revealing && originalFor == photo.id ? (original ?? image) : image,
                          onDrag: siblings.count > 1 ? { dragChanged($0) } : nil,
                          onDragEnd: siblings.count > 1 ? { dragEnded($0, predicted: $1) } : nil,
                          onPullDown: { dismissDragChanged($0) },
                          onPullDownEnd: { dismissDragEnded($0, predicted: $1) })
                .id(photo.id)
                .transition(.opacity)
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
    }

    private func sheets<V: View>(_ content: V) -> some View {
        content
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
                Button { dismiss() } label: { Label(backLabel, systemImage: "chevron.left") }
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
/// When the picture is not zoomed, a sideways drag is reported live to `onDrag` (the horizontal
/// distance) and on release to `onDragEnd` (distance, predicted distance including the flick).
struct ZoomableImage: View {
    let image: UIImage?
    var onDrag: ((CGFloat) -> Void)? = nil
    var onDragEnd: ((CGFloat, CGFloat) -> Void)? = nil
    /// A downward drag at normal size: the viewer closes when it is long or quick enough.
    var onPullDown: ((CGFloat) -> Void)? = nil
    var onPullDownEnd: ((CGFloat, CGFloat) -> Void)? = nil
    @State private var paging = false
    @State private var pulling = false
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
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                guard scale > 1.01 else {
                    // Decide once per drag whether it is a sideways page turn.
                    let dx = value.translation.width, dy = value.translation.height
                    if !paging, !pulling {
                        if abs(dx) > abs(dy) { paging = true } else if dy > 0, onPullDown != nil { pulling = true }
                    }
                    if paging { onDrag?(dx) }
                    if pulling { onPullDown?(dy) }
                    return
                }
                let next = CGSize(width: baseOffset.width + value.translation.width, height: baseOffset.height + value.translation.height)
                offset = clamped(next, in: size)
            }
            .onEnded { value in
                baseOffset = offset
                defer { paging = false; pulling = false }
                guard scale <= 1.01 else { return }
                if pulling { onPullDownEnd?(value.translation.height, value.predictedEndTranslation.height); return }
                guard paging else { return }
                onDragEnd?(value.translation.width, value.predictedEndTranslation.width)
            }
    }

    private func clamped(_ o: CGSize, in size: CGSize) -> CGSize {
        let maxX = max(0, (scale - 1) * size.width / 2), maxY = max(0, (scale - 1) * size.height / 2)
        return CGSize(width: min(max(o.width, -maxX), maxX), height: min(max(o.height, -maxY), maxY))
    }
}

/// A neighbouring photograph riding beside the current one during a swipe.
private struct NeighbourImage: View {
    let image: UIImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// A strip of small thumbnails under the photograph. The current one is larger, rimmed in white and
/// kept in the middle, so a swipe visibly moves your place in the roll. Tap one to jump to it.
/// VoiceOver reads it as one adjustable control: swipe up or down to move between photographs.
struct Filmstrip: View {
    let photos: [PhotoRecord]
    let currentID: UUID
    let onPick: (PhotoRecord) -> Void
    let onStep: (Int) -> Void

    private var index: Int { photos.firstIndex { $0.id == currentID } ?? 0 }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 3) {
                        ForEach(photos) { photo in
                            let isCurrent = photo.id == currentID
                            Button { onPick(photo) } label: {
                                PhotoThumbnail(photo: photo, aspect: isCurrent ? 40.0 / 56.0 : 32.0 / 46.0)
                                    .frame(width: isCurrent ? 40 : 32, height: isCurrent ? 56 : 46)
                                    .clipShape(RoundedRectangle(cornerRadius: isCurrent ? 6 : 4, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: isCurrent ? 6 : 4, style: .continuous)
                                            .strokeBorder(isCurrent ? Color.white : Color.white.opacity(0.14), lineWidth: isCurrent ? 2 : 1)
                                    }
                                    .opacity(isCurrent ? 1 : 0.7)
                                    .padding(.horizontal, isCurrent ? 6 : 0)
                                    .frame(height: 60)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(photo.id)
                        }
                    }
                    .padding(.horizontal, max(0, geo.size.width / 2 - 26))
                }
                .onAppear { proxy.scrollTo(currentID, anchor: .center) }
                .onChange(of: currentID) { _, id in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .frame(height: 60)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: currentID)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Filmstrip")
        .accessibilityValue("Photograph \(index + 1) of \(photos.count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(1)
            case .decrement: onStep(-1)
            @unknown default: break
            }
        }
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
