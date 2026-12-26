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
    /// How far the photograph is lifted by a swipe up, which sends it in Messages.
    @State private var liftY: CGFloat = 0
    @State private var sendingMessage = false
    @State private var messageItems: ShareItems?
    @State private var shareFallback: ShareItems?
    @EnvironmentObject private var settings: AppSettings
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

    private static let sendDistance: CGFloat = 110

    private func liftEnded(_ dy: CGFloat, predicted: CGFloat) {
        let send = dy < -Self.sendDistance || predicted < -360
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { liftY = 0 }
        if send { sendByMessages() }
    }

    /// Shows while lifting, and while the photograph is being prepared.
    @ViewBuilder private var sendHint: some View {
        if liftY < -8 || sendingMessage {
            let ready = liftY * (1 / 0.6) <= -Self.sendDistance
            HStack(spacing: 8) {
                if sendingMessage { ProgressView().tint(Theme.text) } else { Image(systemName: "message.fill") }
                Text(sendingMessage ? "Preparing…" : (ready ? "Release to send in Messages" : "Swipe up to send in Messages"))
            }
            .font(Theme.body(14, weight: .semibold))
            .foregroundStyle(ready || sendingMessage ? Color.black : Theme.text)
            .padding(.horizontal, 16).frame(minHeight: 40)
            .background(Capsule().fill(ready || sendingMessage ? Theme.champagne : Color.black.opacity(0.7)))
            .padding(.bottom, 14)
            .transition(.opacity)
            .accessibilityHidden(true)
        }
    }

    /// Develops the photograph as Send is set up (HEIC at full size by default) and opens a new
    /// message with it attached. Where Messages can't send attachments, the share sheet opens instead.
    private func sendByMessages() {
        guard !sendingMessage else { return }
        Haptics.tap()
        let job = ExportService.makeJob(for: photo, darkroom: darkroom)
        let options = settings.export.forSending
        let sequence = settings.exportSequence + 1
        let store = darkroom.store
        sendingMessage = true
        Task { @MainActor in
            defer { sendingMessage = false }
            do {
                let exported = try await ExportService.export(job, settings: options, sequence: sequence, store: store)
                settings.exportSequence = sequence
                let urls = exported.all
                guard !urls.isEmpty else { return }
                if MessageComposer.available { messageItems = ShareItems(urls: urls) } else { shareFallback = ShareItems(urls: urls) }
            } catch {
                Haptics.warning()
                flash(error.localizedDescription)
            }
        }
    }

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
                .offset(y: dismissY + liftY)
                .overlay(alignment: .bottom) { sendHint }
                .overlay { if !revealing && liftY == 0 { heartLayer } }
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
                          onPullDownEnd: { dismissDragEnded($0, predicted: $1) },
                          onPullUp: { liftY = max(-160, $0 * 0.6) },
                          onPullUpEnd: { liftEnded($0, predicted: $1) })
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
                .accessibilityAction(named: "Send in Messages") { sendByMessages() }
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
        .sheet(item: $messageItems) { items in
            MessageComposer(urls: items.urls) { messageItems = nil }.ignoresSafeArea()
        }
        .sheet(item: $shareFallback) { items in
            ShareSheet(items: items.urls)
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
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    /// One row in the thumb zone: back, Edit as the primary pill, Share, and More for everything else.
    /// Saving to favourites is the heart on the photograph itself.
    private var actionBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: { Label(backLabel, systemImage: "chevron.left") }
                .buttonStyle(ThumbPillButtonStyle(primary: false, height: 56))
                .fixedSize(horizontal: true, vertical: false)
            Button { showEditor = true } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                .buttonStyle(ThumbPillButtonStyle(primary: true, height: 56))
            Button { exportSelection = PhotoSelection(photos: [photo]) } label: {
                Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .medium))
                    .offset(y: -1)
                    .frame(width: 56, height: 56)
                    .background(Color(white: 0.17), in: Circle())
                    .foregroundStyle(Theme.text)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
            Menu {
                Button { showInfo = true } label: { Label("Details", systemImage: "info.circle") }
                Button { sendByMessages() } label: { Label("Send in Messages", systemImage: "message") }
                Button { confirmRevert = true } label: { Label("Revert to original look", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold))
                    .frame(width: 56, height: 56)
                    .background(Color(white: 0.17), in: Circle())
                    .foregroundStyle(Theme.text)
                    .contentShape(Circle())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
    }

    /// Places the heart inside the photograph's visible edge (not the screen's), so it never
    /// hangs over the black bars of a landscape or square picture.
    private var heartLayer: some View {
        GeometryReader { geo in
            let box = geo.size
            let size = image?.size ?? box
            let fit = min(box.width / max(size.width, 1), box.height / max(size.height, 1))
            let w = size.width * fit, h = size.height * fit
            let right = (box.width + w) / 2, bottom = (box.height + h) / 2
            favouriteHeart
                .position(x: right - 12 - 22, y: bottom - 12 - 22)
        }
    }

    /// The favourite heart, floating on the photograph's bottom-right corner.
    private var favouriteHeart: some View {
        Button {
            Haptics.tap()
            darkroom.toggleFavorite(photo)
        } label: {
            Image(systemName: photo.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.text)
                .symbolEffect(.bounce, value: photo.isFavorite)
                .frame(width: 44, height: 44)
                .background(Color(red: 0.086, green: 0.086, blue: 0.094).opacity(0.55), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.isFavorite ? "Remove from favourites" : "Add to favourites")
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
    /// An upward drag at normal size: the photograph is sent in Messages when it is long or quick enough.
    var onPullUp: ((CGFloat) -> Void)? = nil
    var onPullUpEnd: ((CGFloat, CGFloat) -> Void)? = nil
    @State private var paging = false
    @State private var pulling = false
    @State private var lifting = false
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
                    if !paging, !pulling, !lifting {
                        if abs(dx) > abs(dy) { paging = true }
                        else if dy > 0, onPullDown != nil { pulling = true }
                        else if dy < 0, onPullUp != nil { lifting = true }
                    }
                    if paging { onDrag?(dx) }
                    if pulling { onPullDown?(dy) }
                    if lifting { onPullUp?(dy) }
                    return
                }
                let next = CGSize(width: baseOffset.width + value.translation.width, height: baseOffset.height + value.translation.height)
                offset = clamped(next, in: size)
            }
            .onEnded { value in
                baseOffset = offset
                defer { paging = false; pulling = false; lifting = false }
                guard scale <= 1.01 else { return }
                if pulling { onPullDownEnd?(value.translation.height, value.predictedEndTranslation.height); return }
                if lifting { onPullUpEnd?(value.translation.height, value.predictedEndTranslation.height); return }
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
/// always exactly on the centre line with the same gap either side; the rest are laid out from it,
/// so the strip balances whether you are at the start, middle or end of the roll. The edges fade.
/// Tap one to jump to it, or drag the strip to move through the roll.
/// VoiceOver reads it as one adjustable control: swipe up or down to move between photographs.
struct Filmstrip: View {
    let photos: [PhotoRecord]
    let currentID: UUID
    let onPick: (PhotoRecord) -> Void
    let onStep: (Int) -> Void

    private let cellW: CGFloat = 34, cellH: CGFloat = 48
    private let currentW: CGFloat = 44, currentH: CGFloat = 60
    private let gap: CGFloat = 6
    /// Extra room either side of the current one, so it stands apart evenly.
    private let currentGap: CGFloat = 4
    @State private var dragX: CGFloat = 0
    /// How much of the current drag has already been turned into moves between photographs.
    @State private var consumed: CGFloat = 0
    @State private var dragging = false

    private var index: Int { photos.firstIndex { $0.id == currentID } ?? 0 }
    private var stepWidth: CGFloat { cellW + gap }

    /// Follows the finger exactly; each time a neighbour reaches the centre it becomes current,
    /// and the offset is handed over so nothing jumps.
    private func scrub(_ translation: CGFloat) {
        dragging = true
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            var x = translation - consumed
            let steps = Int((-x / stepWidth).rounded())
            let target = min(max(index + steps, 0), photos.count - 1)
            if target != index {
                // The new current one was centre(target) from the line; hand that offset over exactly.
                consumed -= centre(target)
                x = translation - consumed
                onPick(photos[target])
                Haptics.tap()
            }
            // Past either end, resist instead of sliding freely.
            let atStart = index == 0 && x > 0, atEnd = index == photos.count - 1 && x < 0
            dragX = (atStart || atEnd) ? x * 0.35 : x
        }
    }

    /// Carries the flick on by its momentum, then glides the chosen photograph onto the centre line.
    private func settle(_ translation: CGFloat, predicted: CGFloat) {
        let flick = (predicted - translation) * 0.5
        let steps = Int((-(dragX + flick) / stepWidth).rounded())
        let target = min(max(index + steps, 0), photos.count - 1)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            if target != index {
                dragX += centre(target)
                onPick(photos[target])
            }
        }
        consumed = 0
        dragging = false
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { dragX = 0 }
    }

    /// Centre of photograph `i` relative to the strip's centre line.
    private func centre(_ i: Int) -> CGFloat {
        let d = i - index
        if d == 0 { return 0 }
        let step = cellW + gap
        let first = currentW / 2 + currentGap + gap + cellW / 2
        return (d > 0 ? 1 : -1) * (first + CGFloat(abs(d) - 1) * step)
    }

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            let reach = Int(geo.size.width / (cellW + gap) / 2) + 3 + Int(abs(dragX) / (cellW + gap))
            let lo = max(0, index - reach), hi = min(photos.count - 1, index + reach)
            ZStack {
                if lo <= hi {
                    ForEach(photos[lo...hi]) { photo in
                        let i = photos.firstIndex { $0.id == photo.id } ?? 0
                        let isCurrent = i == index
                        Button { onPick(photo) } label: {
                            PhotoThumbnail(photo: photo, aspect: isCurrent ? currentW / currentH : cellW / cellH)
                                .frame(width: isCurrent ? currentW : cellW, height: isCurrent ? currentH : cellH)
                                .clipShape(RoundedRectangle(cornerRadius: isCurrent ? 7 : 5, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: isCurrent ? 7 : 5, style: .continuous)
                                        .strokeBorder(isCurrent ? Color.white : Color.white.opacity(0.14), lineWidth: isCurrent ? 2 : 1)
                                }
                                .opacity(isCurrent ? 1 : 0.72)
                                .frame(width: (isCurrent ? currentW : cellW) + gap, height: 64)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .position(x: mid + centre(i) + dragX, y: 32)
                    }
                }
            }
            .frame(width: geo.size.width, height: 64)
            .contentShape(Rectangle())
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.09),
                                         .init(color: .black, location: 0.91), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .highPriorityGesture(DragGesture(minimumDistance: 6)
                .onChanged { v in scrub(v.translation.width) }
                .onEnded { v in settle(v.translation.width, predicted: v.predictedEndTranslation.width) })
        }
        .frame(height: 64)
        .animation(dragging ? nil : .spring(response: 0.32, dampingFraction: 0.88), value: currentID)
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
