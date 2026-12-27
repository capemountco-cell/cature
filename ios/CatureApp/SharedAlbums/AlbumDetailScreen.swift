import SwiftUI
import CatureCore

/// One shared album: status, photographs, and the sharing controls at the bottom of the screen.
struct AlbumDetailScreen: View {
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: AlbumDetailModel

    private enum Sheet: String, Identifiable {
        case session, invite, members, reveal, picker, cover, more
        var id: String { rawValue }
    }

    @State private var sheet: Sheet?
    @State private var viewing: SharedPhotoRow?
    @State private var toast: String?
    @State private var working = false
    @State private var confirmDelete = false
    @State private var confirmLeave = false
    @State private var renaming = false
    @State private var newTitle = ""

    init(albumID: UUID, backend: Backend) {
        _model = StateObject(wrappedValue: AlbumDetailModel(albumID: albumID, backend: backend))
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if model.isGone {
                EmptyState(systemName: "questionmark.folder", title: "Album unavailable",
                           message: "This album was deleted, or you're no longer a member.")
            } else {
                scroll
            }
        }
        .navigationTitle(model.album?.title ?? "Album")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .toast($toast)
        .task { await model.start() }
        .onDisappear { Task { await model.stop() } }
        .onChange(of: backend.uploadRevision) { _, _ in
            if backend.uploadCounts(albumID: model.albumID).pending == 0 { Task { await model.load() } }
        }
        .onChange(of: model.error) { _, new in if let new { toast = new; model.error = nil } }
        .sheet(item: $sheet) { which in sheetView(which).environmentObject(backend) }
        .fullScreenCover(item: $viewing) { photo in
            SharedPhotoViewer(photo: photo, uploader: model.name(of: photo.uploaderID), canDelete: model.canDelete(photo),
                              canSetCover: model.isOwner && model.album?.isArchived == false) { deleted in
                if deleted { Task { await model.load() } }
            }
            .environmentObject(backend)
        }
        .confirmationDialog("Delete this album for everyone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete album and its photographs", role: .destructive) { perform("Album deleted", close: true) { try await backend.deleteAlbum(id: model.albumID) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Every shared photograph in it is removed from the server. Copies saved to people's own libraries stay.") }
        .confirmationDialog("Leave this album?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave album", role: .destructive) { perform("You left the album", close: true) { try await backend.leave(albumID: model.albumID) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You'll need a new invitation to come back. Photographs you shared stay in the album.") }
        .alert("Rename album", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") {
                let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { perform("Renamed") { try await backend.rename(albumID: model.albumID, title: String(t.prefix(80))) } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Content

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if model.isHiddenUntilReveal, let reveal = model.album?.revealAt { revealNotice(reveal) }
                uploadStatus
                grid
            }
            .padding(16)
        }
        .refreshable { await model.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.album?.title ?? "Album")
                .font(Theme.title(28)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(statusLine)
                .font(Theme.label(12, weight: .bold)).tracking(1.2)
                .foregroundStyle(model.mySession != nil ? Theme.amber : Theme.secondary)
            Text(summaryLine).font(Theme.body(13)).foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var statusLine: String {
        if model.album?.isArchived == true { return "ARCHIVED" }
        if let mine = model.mySession {
            return SessionRules.statusLabel(duration: mine.duration, endsAt: mine.endsAt, active: true)
        }
        let others = model.activeSessions.count
        if others > 0 { return "\(others) MEMBER\(others == 1 ? "" : "S") SHARING NOW" }
        return "YOU'RE NOT SHARING"
    }

    private var summaryLine: String {
        let m = model.members.count, p = model.photos.count
        var s = "\(m) member\(m == 1 ? "" : "s") · \(p) photograph\(p == 1 ? "" : "s")"
        if !model.isLive && model.hasLoaded { s += " · pull down to refresh" }
        return s
    }

    private func revealNotice(_ reveal: Date) -> some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hourglass").foregroundStyle(Theme.champagne)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Developing until \(ShareFormat.dateTime(reveal))")
                        .font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Until then you only see the photographs you added. Everyone else's appear at the reveal time.")
                        .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var uploadStatus: some View {
        let counts = backend.uploadCounts(albumID: model.albumID)
        if counts.pending > 0 {
            Card(padding: 14) {
                HStack(spacing: 10) {
                    if backend.isOnline { ProgressView().tint(Theme.champagne) } else { Image(systemName: "wifi.slash").foregroundStyle(Theme.secondary) }
                    Text(backend.isOnline ? "Uploading \(counts.pending) photograph\(counts.pending == 1 ? "" : "s")…"
                                          : "\(counts.pending) waiting - uploads resume when you're back online")
                        .font(Theme.body(14)).foregroundStyle(Theme.text)
                }
            }
        }
        if counts.failed > 0 {
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(counts.failed) photograph\(counts.failed == 1 ? "" : "s") couldn't be uploaded")
                        .font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.danger)
                    if let reason = counts.lastError {
                        Text(reason).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    }
                    HStack(spacing: 10) {
                        Button("Add them anyway") { backend.retryFailedUploads(albumID: model.albumID) }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 48))
                        Button("Discard") { backend.discardUploads(albumID: model.albumID) }
                            .buttonStyle(SharePillStyle(kind: .destructive, height: 48))
                    }
                }
            }
        }
    }

    @ViewBuilder private var grid: some View {
        if model.photos.isEmpty {
            if model.isLoading && !model.hasLoaded {
                ProgressView().tint(Theme.secondary).frame(maxWidth: .infinity).padding(.top, 50)
            } else {
                EmptyState(systemName: "photo.on.rectangle.angled", title: "Nothing here yet",
                           message: model.isHiddenUntilReveal
                               ? "Photographs from other members stay hidden until the reveal time."
                               : "Start sharing to send new photographs here as you take them, or add some from your library.")
                    .frame(minHeight: 260)
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                ForEach(model.photos) { photo in
                    Button { viewing = photo } label: {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(RemoteImage(path: photo.thumbPath ?? photo.storagePath))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photograph by \(model.name(of: photo.uploaderID))")
                }
            }
        }
    }

    // MARK: Bottom actions

    @ViewBuilder private var bottomBar: some View {
        if !model.isGone, let album = model.album {
            BottomActions {
                if working { ProgressView().tint(Theme.champagne) }
                if album.isArchived {
                    if model.isOwner {
                        Button("Unarchive album") { perform("Album restored") { try await backend.setArchived(albumID: album.id, archived: false) } }
                            .buttonStyle(SharePillStyle())
                    }
                } else if let mine = model.mySession {
                    Button { perform("Sharing ended") { try await backend.endSession(id: mine.id) } } label: {
                        Label("End sharing now", systemImage: "stop.circle")
                    }
                    .buttonStyle(SharePillStyle())
                } else {
                    Button { sheet = .session } label: { Label("Start sharing", systemImage: "dot.radiowaves.left.and.right") }
                        .buttonStyle(SharePillStyle())
                }
                HStack(spacing: 10) {
                    if !album.isArchived {
                        Button { sheet = .picker } label: { Label("Add", systemImage: "plus") }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                            .accessibilityLabel("Add photographs from my library")
                        if model.isOwner {
                            Button { sheet = .invite } label: { Label("Invite", systemImage: "qrcode") }
                                .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                        }
                    }
                    Button { sheet = .more } label: { Label("More", systemImage: "ellipsis") }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                }
            }
            .disabled(working)
        } else {
            BottomActions {
                Button("Back") { dismiss() }.buttonStyle(SharePillStyle(kind: .secondary, height: 56))
            }
        }
    }

    private func perform(_ success: String, close: Bool = false, _ work: @escaping () async throws -> Void) {
        working = true
        Task {
            let ok = await model.run(work)
            working = false
            if ok {
                Haptics.success()
                toast = success
                if close { dismiss() }
            }
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ which: Sheet) -> some View {
        switch which {
        case .session:
            StartSessionSheet(album: model.album) { await model.load() }
        case .invite:
            InviteSheet(albumID: model.albumID, title: model.album?.title ?? "Album", session: model.mySession) { await model.load() }
        case .members:
            MembersSheet(model: model)
        case .reveal:
            RevealSheet(albumID: model.albumID, current: model.album?.revealAt) { await model.load() }
        case .picker:
            LibraryPickerSheet(albumID: model.albumID) { count in
                toast = count == 1 ? "1 photograph queued" : "\(count) photographs queued"
            }
        case .cover:
            SinglePhotoPickerSheet(title: "Album cover",
                                   explanation: "A small copy of the photograph is uploaded as the cover, without location data. To use a photograph that's already in the album, open it and choose Use as album cover.",
                                   actionTitle: "Use as cover") { photo in
                perform("Cover updated") { try await backend.setCover(albumID: model.albumID, fromLibrary: photo) }
            }
        case .more:
            moreSheet
        }
    }

    private func later(_ next: Sheet) {
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sheet = next }
    }

    private var moreSheet: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
              VStack(spacing: 10) {
                Button { later(.members) } label: { Label("Members", systemImage: "person.2") }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                if model.isOwner {
                    Button { later(.reveal) } label: { Label("Reveal time", systemImage: "hourglass") }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                    Button { later(.cover) } label: { Label("Cover from my library", systemImage: "photo") }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                    if model.album?.coverPath != nil {
                        Button {
                            sheet = nil
                            perform("Cover removed") { try await backend.removeCover(albumID: model.albumID) }
                        } label: { Label("Remove cover", systemImage: "xmark.rectangle") }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                    }
                    Button {
                        sheet = nil
                        newTitle = model.album?.title ?? ""
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { renaming = true }
                    } label: { Label("Rename", systemImage: "pencil") }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                    if model.album?.isArchived == false {
                        Button {
                            sheet = nil
                            perform("Album archived") { try await backend.setArchived(albumID: model.albumID, archived: true) }
                        } label: { Label("Archive", systemImage: "archivebox") }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                    }
                    Button {
                        sheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { confirmDelete = true }
                    } label: { Label("Delete album", systemImage: "trash") }
                        .buttonStyle(SharePillStyle(kind: .destructive, height: 60))
                } else {
                    Button {
                        sheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { confirmLeave = true }
                    } label: { Label("Leave album", systemImage: "rectangle.portrait.and.arrow.right") }
                        .buttonStyle(SharePillStyle(kind: .destructive, height: 60))
                }
                Button("Close") { sheet = nil }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
              }
              .padding(16)
            }
            .defaultScrollAnchor(.bottom)
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}
