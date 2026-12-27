import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
import CatureCore

private enum GalleryFilter: Hashable {
    case all, favourites, raw
    case roll(UUID)
}

/// A photograph opened from a grid, to drive `.fullScreenCover(item:)`.
struct OpenedPhoto: Identifiable {
    let id: UUID
}

/// Wrapper so a selection of photographs can drive `.sheet(item:)`.
struct PhotoSelection: Identifiable {
    let id = UUID()
    let photos: [PhotoRecord]
}

/// The library: developed photographs, newest first.
struct GalleryScreen: View {
    /// Closes the library and returns to the camera.
    var onClose: () -> Void = {}
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @Query(sort: \PhotoRecord.capturedAt, order: .reverse) private var photos: [PhotoRecord]
    @Query(sort: \FilmRollRecord.createdAt, order: .reverse) private var rolls: [FilmRollRecord]

    @State private var filter: GalleryFilter = .all
    @State private var opened: OpenedPhoto?
    @State private var selection: Set<UUID> = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var exportSelection: PhotoSelection?
    @State private var confirmDelete = false
    @State private var deleteEverything = false
    @State private var importing = false
    @State private var toast: String?
    @State private var now = Date()

    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()
    /// A pinboard collage on pure black: three photographs side by side, each in its own shape,
    /// 3 pt black gaps, soft corners. No grey anywhere.
    private let columnCount = 3
    private let gap: CGFloat = 3
    private let tileCorner: CGFloat = 4
    /// A black band at the top, so the grab handle has room and never sits on a photograph.
    /// Tall enough to be a 44 pt target: tapping the handle also closes the library.
    private let handleRoom: CGFloat = 44

    // Swipe down to close. The drag is followed only when it starts with the photographs scrolled to the top.
    @State private var pull: CGFloat = 0
    @State private var pulling: Bool?
    /// True while a finger is dragging across photographs to pick them.
    @State private var painting = false
    @State private var scrollTop: CGFloat?
    @State private var scrollRest: CGFloat?
    /// How far past a drag the library must travel, or be flung, to close rather than spring back.
    private let closeDistance: CGFloat = 110
    private let closeFling: CGFloat = 260

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                content
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { toolbarContent }
            // The library is only photographs: no title bar.
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .top) {
                if importing { ProgressView().tint(Theme.champagne).padding(.top, 8) }
            }
        }
        // A photograph opens on its own, full screen, over the library: not inside this sheet,
        // where it was small and had two ways back.
        .fullScreenCover(item: $opened) { item in
            if let photo = photos.first(where: { $0.id == item.id }) {
                PhotoDetailScreen(photo: photo, among: visible)
            } else {
                EmptyState(systemName: "photo", title: "Photograph removed", message: "This photograph is no longer in the library.")
                    .background(Theme.background)
                    .onTapGesture { opened = nil }
            }
        }
        .tint(Theme.champagne)
        .background(Color.black)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: pull > 0 ? 28 : 0, topTrailingRadius: pull > 0 ? 28 : 0,
                                          style: .continuous))
        .offset(y: pull)
        .simultaneousGesture(swipeToClose)
        // Escape leaves selecting first; only then does it close the library.
        .accessibilityAction(.escape) { if selection.isEmpty { onClose() } else { selection.removeAll() } }
        // What is picked belongs to the photographs on show.
        .onChange(of: filter) { _, _ in selection.removeAll() }
        .toast($toast)
        .onReceive(clock) { now = $0 }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems, maxSelectionCount: 20,
                      selectionBehavior: .default, matching: .images, preferredItemEncoding: .current)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            importFromPicker(items)
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image, .rawImage], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): toast = error.localizedDescription
            }
        }
        .sheet(item: $exportSelection) { item in
            ExportSheet(photos: item.photos)
        }
        .confirmationDialog(deleteTitle, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(deleteEverything ? "Delete all" : "Delete", role: .destructive) { deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The originals and every edit are removed from this iPhone. This can't be undone.")
        }
    }

    // MARK: Derived data

    private var developed: [PhotoRecord] { photos.filter { $0.isDeveloped(now: now) } }
    private var waiting: [PhotoRecord] { photos.filter { !$0.isDeveloped(now: now) } }

    private var visible: [PhotoRecord] {
        switch filter {
        case .all: return developed
        case .favourites: return developed.filter { $0.isFavorite }
        case .raw: return developed.filter { $0.captureFormat.isRAW }
        case .roll(let id): return developed.filter { $0.rollID == id }
        }
    }

    private var rollsWithPhotos: [FilmRollRecord] {
        let used = Set(photos.compactMap { $0.rollID })
        return rolls.filter { used.contains($0.id) }
    }

    private var selectedPhotos: [PhotoRecord] { visible.filter { selection.contains($0.id) } }

    private var deleteTitle: String {
        if deleteEverything {
            return visible.count == 1 ? "Delete this photograph?" : "Delete all \(visible.count) photographs?"
        }
        return selection.count == 1 ? "Delete this photograph?" : "Delete \(selection.count) photographs?"
    }

    private var waitingMessage: String {
        let dates = waiting.compactMap { $0.developsAt }.filter { $0 > now }
        let onRoll = waiting.filter { $0.awaitingRoll }.count
        var parts: [String] = []
        if let next = dates.min() {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .full
            parts.append("Next frame is ready \(f.localizedString(for: next, relativeTo: now)).")
        }
        if onRoll > 0 {
            parts.append(onRoll == 1 ? "1 frame develops when its roll is finished." : "\(onRoll) frames develop when their roll is finished.")
        }
        return parts.joined(separator: " ")
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if photos.isEmpty {
            VStack(spacing: 0) {
                handle
                EmptyState(systemName: "photo.on.rectangle.angled", title: "No photographs yet",
                           message: "Take a picture, or import one from your photo library or Files to develop it with Silver's film profiles.")
                if importing { ProgressView().tint(Theme.champagne).padding(.bottom, 20) }
                importPill
            }
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 2) {
                        if !waiting.isEmpty && filter == .all { developingTile }
                        if visible.isEmpty {
                            Text(waiting.isEmpty || filter != .all ? "Nothing matches this filter." : "Your photographs are still developing.")
                                .font(Theme.body(14)).foregroundStyle(Theme.secondary)
                                .padding(.top, 60)
                        } else {
                            collage
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: ScrollTopKey.self, value: g.frame(in: .named("libraryScroll")).minY)
                    })
                }
                .coordinateSpace(name: "libraryScroll")
                .onPreferenceChange(ScrollTopKey.self) { y in
                    scrollTop = y
                    // The first reading is the resting top: the scroll view opens scrolled to the top.
                    if scrollRest == nil { scrollRest = y }
                }
                .safeAreaInset(edge: .top, spacing: 0) { handle }
                // Nothing sits over the photographs until one is tapped; then its controls slide up.
                // The one menu button sits bottom right under the thumb; picking photos swaps it for their controls.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if selection.isEmpty {
                        libraryMenu.transition(.opacity)
                    } else {
                        selectionBar.transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selection.isEmpty)
            }
        }
    }

    /// The grab handle in its own black band. Dragging anywhere closes the library; so does tapping this.
    private var handle: some View {
        Button(action: onClose) {
            ZStack {
                if selection.isEmpty {
                    Capsule().fill(Color.white.opacity(0.35)).frame(width: 40, height: 5)
                } else {
                    // While picking, the band shows the count, centred and clear of the buttons.
                    Text(selection.count == 1 ? "1 selected" : "\(selection.count) selected")
                        .font(Theme.body(17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .contentTransition(.numericText())
                        .accessibilityIdentifier("librarySelectedCount")
                }
            }
                .frame(maxWidth: .infinity, minHeight: handleRoom)
                .background(Color.black)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Stuck to the top while photographs are selected; clear the selection to close.
        .disabled(!selection.isEmpty)
        .accessibilityLabel(selection.isEmpty ? "Close library" : "\(selection.count) selected")
        .accessibilityHint(selection.isEmpty ? "Returns to the camera. You can also swipe down." : "")
        .accessibilityIdentifier("libraryClose")
    }

    /// True while the photographs are scrolled to the very top (or there is nothing to scroll).
    private var atTop: Bool {
        guard let top = scrollTop, let rest = scrollRest else { return true }
        return top >= rest - 2
    }

    /// One swipe down closes the library. The library follows the finger exactly: the scroll view's own
    /// rubber band at the top is taken off the offset, so photographs don't run ahead of the thumb.
    private var swipeToClose: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                let dy = value.translation.height, dx = value.translation.width
                // Dragging across photographs to pick them never pulls the library closed.
                // While photographs are selected the library stays put: no pulling it closed mid-edit.
                if painting || !selection.isEmpty { pulling = false; pull = 0; return }
                if pulling == nil { pulling = atTop && dy > 0 && dy > abs(dx) }
                guard pulling == true else { return }
                let overscroll = max(0, (scrollTop ?? 0) - (scrollRest ?? 0))
                pull = max(0, dy - overscroll)
            }
            .onEnded { value in
                defer { pulling = nil }
                guard pulling == true else { return }
                let flung = value.predictedEndTranslation.height - value.translation.height
                if pull > closeDistance || (value.translation.height > 30 && flung > closeFling) {
                    onClose()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { pull = 0 }
                }
            }
    }

    /// Photographs drop into whichever column is shortest, keeping their own shape.
    private var collage: some View {
        let shown = visible
        let lanes = Masonry.columns(aspects: shown.map { Masonry.aspect(width: $0.width, height: $0.height) },
                                    count: columnCount)
        return HStack(alignment: .top, spacing: gap) {
            ForEach(lanes.indices, id: \.self) { lane in
                LazyVStack(spacing: gap) {
                    ForEach(lanes[lane].map { shown[$0] }) { photo in cell(photo) }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, gap)
        // Drag across photographs to pick many at once.
        .background(GeometryReader { g in
            DragSelectSurface(tiles: tileFrames(shown, width: g.size.width), picking: !selection.isEmpty,
                              selection: $selection, painting: $painting)
        })
    }

    /// Where each photograph sits on the collage: the same placement the columns above draw.
    private func tileFrames(_ shown: [PhotoRecord], width: CGFloat) -> [(id: UUID, frame: Masonry.Frame)] {
        let frames = Masonry.frames(aspects: shown.map { Masonry.aspect(width: $0.width, height: $0.height) },
                                    count: columnCount, width: Double(width), gap: Double(gap))
        return zip(shown, frames).map { ($0.id, $1) }
    }

    /// Filters and import, condensed into one menu button at the bottom right.
    private var libraryMenu: some View {
        HStack {
            Spacer(minLength: 0)
            Menu {
                Section("Show") {
                    filterOption("All", .all)
                    filterOption("Favourites", .favourites)
                    filterOption("RAW", .raw)
                    ForEach(rollsWithPhotos) { roll in filterOption(roll.name, .roll(roll.id)) }
                }
                Section {
                    Button { showPhotoPicker = true } label: { Label("Import from Photos", systemImage: "photo.on.rectangle") }
                    Button { showFileImporter = true } label: { Label("Import from Files", systemImage: "folder") }
                }
            } label: {
                menuLabel
            }
            .accessibilityLabel(filter == .all ? "Library menu" : "Library menu, showing \(filterName)")
            .accessibilityHint("Filters and import.")
            .accessibilityIdentifier("libraryMenu")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6).padding(.bottom, 10)
    }

    /// A round button; while a filter is on it carries the filter's name so you know the grid is filtered.
    @ViewBuilder private var menuLabel: some View {
        let dots = Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
        Group {
        if filter == .all {
            dots.foregroundStyle(Theme.text)
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18)))
                .contentShape(Circle())
        } else {
            HStack(spacing: 8) {
                Text(filterName).font(Theme.body(15, weight: .semibold)).lineLimit(1)
                dots
            }
            .foregroundStyle(Theme.text)
            .padding(.leading, 20).padding(.trailing, 16)
            .frame(height: 56)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
            .contentShape(Capsule())
        }
        }
        .environment(\.colorScheme, .dark)
    }

    private var filterName: String {
        switch filter {
        case .all: return "All"
        case .favourites: return "Favourites"
        case .raw: return "RAW"
        case .roll(let id): return rolls.first(where: { $0.id == id })?.name ?? "Roll"
        }
    }

    private func filterOption(_ title: String, _ value: GalleryFilter) -> some View {
        Button { filter = value } label: {
            if filter == value { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func importMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            Button { showPhotoPicker = true } label: { Label("Import from Photos", systemImage: "photo.on.rectangle") }
            Button { showFileImporter = true } label: { Label("Import from Files", systemImage: "folder") }
        } label: {
            label()
        }
        .accessibilityIdentifier("libraryImport")
    }

    /// The one action an empty library needs.
    private var importPill: some View {
        importMenu {
            Label("Import", systemImage: "plus")
                .font(Theme.body(17, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Capsule().fill(Theme.frost))
                .contentShape(Capsule())
        }
        .padding(.horizontal, 24).padding(.bottom, 12)
    }

    private var developingTile: some View {
        HStack(spacing: 12) {
            Image(systemName: "hourglass")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.amber)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(waiting.count == 1 ? "1 frame developing" : "\(waiting.count) frames developing")
                    .font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text)
                if !waitingMessage.isEmpty {
                    Text(waitingMessage).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
    }

    /// A tap opens the photograph large. Touch and hold picks it, which brings its controls up;
    /// while anything is picked, taps add or remove photographs instead.
    private func cell(_ photo: PhotoRecord) -> some View {
        let selected = selection.contains(photo.id)
        let picking = !selection.isEmpty
        return LibraryTile(photo: photo, cornerRadius: tileCorner, onHold: {
            Haptics.tap()
            selection.insert(photo.id)
        }) {
            if picking {
                Haptics.tick()
                if selected { selection.remove(photo.id) } else { selection.insert(photo.id) }
            } else {
                open(photo.id)
            }
        } content: {
            cellImage(photo, selected: selected)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(picking ? (selected ? "Double tap to unpick." : "Double tap to pick.")
                                   : "Double tap to open. Touch and hold to pick; keep holding and drag to pick more.")
        .accessibilityAction(named: selected ? "Unpick" : "Pick") {
            if selected { selection.remove(photo.id) } else { selection.insert(photo.id) }
        }
    }

    private func cellImage(_ photo: PhotoRecord, selected: Bool) -> some View {
        PhotoThumbnail(photo: photo, aspect: CGFloat(Masonry.aspect(width: photo.width, height: photo.height)))
            .clipShape(RoundedRectangle(cornerRadius: tileCorner, style: .continuous))
            // No outline: black gaps separate photographs. A pick is dimmed slightly and gets a white
            // ring with a dark edge inside it, so it shows on bright photographs too.
            .overlay {
                if selected {
                    ZStack(alignment: .topTrailing) {
                        Color.black.opacity(0.18)
                        RoundedRectangle(cornerRadius: tileCorner, style: .continuous).strokeBorder(Color.black.opacity(0.55), lineWidth: 5)
                        RoundedRectangle(cornerRadius: tileCorner, style: .continuous).strokeBorder(Color.white, lineWidth: 3)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.black, Color.white)
                            .shadow(color: .black.opacity(0.5), radius: 2)
                            .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: tileCorner, style: .continuous))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }

    /// The controls for whatever is picked. Only on screen while something is.
    /// Share is the one call to action, centred; two buttons sit either side so it stays balanced.
    /// The count lives at the top, in the handle's band.
    private var selectionBar: some View {
        ZStack {
            HStack(spacing: 10) {
                barButton("xmark", label: "Clear selection") { selection.removeAll() }
                barButton("trash", label: "Delete", tint: Theme.danger) {
                    deleteEverything = false
                    confirmDelete = true
                }
                Spacer(minLength: 0)
                if selection.count == 1, let id = selection.first {
                    barButton("arrow.up.left.and.arrow.down.right", label: "Open") { open(id) }
                        .accessibilityIdentifier("libraryOpen")
                } else {
                    barButton("checkmark.circle", label: "Select all") { selection = Set(visible.map { $0.id }) }
                }
                Menu {
                    Button { selection = Set(visible.map { $0.id }) } label: { Label("Select all", systemImage: "checkmark.circle") }
                    Button(role: .destructive) {
                        deleteEverything = true
                        confirmDelete = true
                    } label: { Label("Delete all \(visible.count)", systemImage: "trash") }
                } label: {
                    barIcon("ellipsis", tint: Theme.text)
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("libraryMore")
            }
            Button {
                let items = selectedPhotos
                if !items.isEmpty { exportSelection = PhotoSelection(photos: items) }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .font(Theme.body(17, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .frame(width: 124, height: 58)
                    .background(Capsule().fill(Theme.text))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("libraryShare")
        }
        .padding(.horizontal, 16).padding(.top, 28).padding(.bottom, 8)
        .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.85)], startPoint: .top, endPoint: .center)
            .allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
    }

    private func barIcon(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 50, height: 50)
            .background(.ultraThinMaterial, in: Circle())
            .background(Circle().fill(Theme.frost))
            .contentShape(Circle())
    }

    private func barButton(_ systemName: String, label: String, tint: Color = Theme.text, action: @escaping () -> Void) -> some View {
        Button(action: action) { barIcon(systemName, tint: tint) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func open(_ id: UUID) {
        selection.removeAll()
        opened = OpenedPhoto(id: id)
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if importing { ProgressView().tint(Theme.champagne) }
        }
    }

    // MARK: Actions

    private func deleteSelected() {
        let doomed: [PhotoRecord] = deleteEverything ? visible : selectedPhotos
        selection.removeAll()
        deleteEverything = false
        darkroom.delete(doomed)
    }

    private func importFromPicker(_ items: [PhotosPickerItem]) {
        pickerItems = []
        importing = true
        let profile = camera.profile
        Task { @MainActor in
            var imported = 0
            var lastError: String?
            for item in items {
                let type = item.supportedContentTypes.first(where: { $0.conforms(to: .rawImage) }) ?? item.supportedContentTypes.first
                let ext = type?.preferredFilenameExtension ?? "jpg"
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        lastError = "A photograph couldn't be loaded from your library."
                        continue
                    }
                    try darkroom.importImage(data: data, fileExtension: ImportSupport.fileExtension(for: data, suggested: ext), profile: profile)
                    imported += 1
                } catch {
                    lastError = error.localizedDescription
                }
            }
            finishImport(imported: imported, error: lastError)
        }
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        importing = true
        let profile = camera.profile
        Task { @MainActor in
            var imported = 0
            var lastError: String?
            for url in urls {
                let data: Data? = await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }.value
                guard let data else { lastError = "\(url.lastPathComponent) couldn't be read."; continue }
                do {
                    try darkroom.importImage(data: data, fileExtension: ImportSupport.fileExtension(for: data, suggested: url.pathExtension), profile: profile)
                    imported += 1
                } catch {
                    lastError = error.localizedDescription
                }
            }
            finishImport(imported: imported, error: lastError)
        }
    }

    private func finishImport(imported: Int, error: String?) {
        importing = false
        if let error {
            Haptics.warning()
            toast = imported > 0 ? "Imported \(imported). \(error)" : error
        } else if imported > 0 {
            Haptics.success()
            toast = imported == 1 ? "Imported 1 photograph." : "Imported \(imported) photographs."
        }
    }
}

/// Works out the right file extension for imported data, so RAW files are developed as RAW.
enum ImportSupport {
    static func fileExtension(for data: Data, suggested: String) -> String {
        let s = suggested.lowercased()
        let known = ["dng", "jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "arw", "cr2", "cr3", "nef", "raf", "orf", "rw2", "raw"]
        let b = [UInt8](data.prefix(12))
        if b.count >= 12 {
            if b[0] == 0xFF, b[1] == 0xD8 { return "jpg" }
            if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
            if b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 {
                // ISO base media ("ftyp"): HEIC/HEIF, or Canon CR3.
                if b[8] == 0x63, b[9] == 0x72, b[10] == 0x78 { return "cr3" }
                return s == "heif" ? "heif" : "heic"
            }
        }
        if known.contains(s) { return s }
        return "jpg"
    }
}

/// The top edge of the library's photographs, in the scroll view's coordinates.
private struct ScrollTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
