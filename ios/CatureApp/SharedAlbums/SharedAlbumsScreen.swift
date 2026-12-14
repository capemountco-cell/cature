import SwiftUI
import UIKit
import CatureCore

/// Shared albums home: your shared rolls, creating one, and joining with an invitation.
struct SharedAlbumsScreen: View {
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss

    @State private var path: [UUID] = []
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var joinToken: String?
    @State private var joining = false
    @State private var toast: String?

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Theme.background.ignoresSafeArea()
                content
            }
            .navigationTitle("Shared albums")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Theme.text) }
                        .accessibilityLabel("Close")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                AlbumDetailScreen(albumID: id, backend: backend)
            }
        }
        .tint(Theme.champagne)
        .toast($toast)
        .sheet(isPresented: $showCreate) {
            CreateAlbumSheet { album in path = [album.id] }
                .environmentObject(backend)
        }
        .sheet(isPresented: $showJoin) {
            JoinAlbumSheet { token in joinToken = token }
                .environmentObject(backend)
        }
        .alert("Join this shared album?", isPresented: Binding(get: { joinToken != nil && backend.isSignedIn }, set: { if !$0 { joinToken = nil } })) {
            Button("Join") { if let t = joinToken { redeem(t) } }
            Button("Not now", role: .cancel) { joinToken = nil }
        } message: {
            Text("You'll see the photographs people add to it, and they'll see your name and what you choose to share.")
        }
        .task {
            takePendingToken()
            await backend.refreshAlbums()
        }
        .onChange(of: backend.pendingJoinToken) { _, _ in takePendingToken() }
        .onChange(of: backend.isSignedIn) { _, signedIn in
            if signedIn { takePendingToken(); Task { await backend.refreshAlbums() } }
        }
    }

    /// A deep-link token waits here until the user is signed in, then asks for confirmation.
    private func takePendingToken() {
        guard backend.isSignedIn, let token = backend.pendingJoinToken else { return }
        backend.pendingJoinToken = nil
        showJoin = false
        joinToken = token
    }

    private func redeem(_ token: String) {
        joinToken = nil
        joining = true
        Task {
            do {
                let joined = try await backend.redeemInvite(token: token)
                Haptics.success()
                toast = "Joined \(joined.title)"
                path = [joined.albumID]
            } catch let e {
                Haptics.warning()
                toast = BackendErrorText.describe(e)
            }
            joining = false
        }
    }

    @ViewBuilder private var content: some View {
        if !backend.isConfigured {
            VStack(spacing: 0) {
                EmptyState(systemName: "icloud.slash", title: "Sharing unavailable",
                           message: "This build of Silver has no sharing server configured. The camera, editor and your library work as usual.")
                BottomActions { closeButton }
            }
        } else if !backend.isSignedIn {
            VStack(spacing: 0) {
                if backend.pendingJoinToken != nil {
                    NoticeText(text: "Sign in to accept your invitation.", color: Theme.amber).padding(.horizontal, 20).padding(.top, 12)
                }
                SignInView()
            }
        } else {
            albumList
        }
    }

    private var closeButton: some View {
        Button("Close") { dismiss() }.buttonStyle(SharePillStyle(kind: .secondary, height: 56))
    }

    private var active: [AlbumRow] { backend.albums.filter { !$0.isArchived } }
    private var archived: [AlbumRow] { backend.albums.filter(\.isArchived) }

    private var albumList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !backend.isOnline {
                    NoticeText(text: "You're offline. Albums will update when you reconnect.", color: Theme.secondary)
                }
                if let error = backend.albumsError { NoticeText(text: error) }
                if let sharing = backend.activeSharing {
                    ActiveSharingBanner(sharing: sharing) { path = [sharing.albumID] }
                }
                if backend.albums.isEmpty {
                    if backend.isLoadingAlbums {
                        ProgressView().tint(Theme.secondary).frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        EmptyState(systemName: "person.2.crop.square.stack", title: "No shared albums yet",
                                   message: "Create a shared roll for a night out, a trip or a wedding, then invite friends with a QR code. Photographs are shared only while you switch sharing on.")
                            .frame(minHeight: 320)
                    }
                }
                ForEach(active) { album in
                    NavigationLink(value: album.id) { AlbumRowView(album: album) }.buttonStyle(.plain)
                }
                if !archived.isEmpty {
                    SectionHeader(title: "Archived").padding(.top, 12)
                    ForEach(archived) { album in
                        NavigationLink(value: album.id) { AlbumRowView(album: album) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .refreshable { await backend.refreshAlbums() }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if joining { ProgressView().tint(Theme.champagne) }
                Button { showCreate = true } label: { Label("New shared album", systemImage: "plus") }
                    .buttonStyle(SharePillStyle())
                HStack(spacing: 10) {
                    Button { showJoin = true } label: { Label("Join", systemImage: "qrcode.viewfinder") }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    closeButton
                }
            }
        }
    }
}

private struct ActiveSharingBanner: View {
    let sharing: ActiveSharing
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Circle().fill(Theme.amber).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SessionRules.statusLabel(duration: nil, endsAt: sharing.endsAt, active: sharing.isValid))
                        .font(Theme.label(11, weight: .bold)).tracking(1).foregroundStyle(Theme.amber)
                    Text("New photographs go to \(sharing.albumTitle)")
                        .font(Theme.body(14)).foregroundStyle(Theme.text).lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
            }
            .padding(14)
            .frame(minHeight: 60)
            .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner).stroke(Theme.amber.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the album")
    }
}

private struct AlbumRowView: View {
    let album: AlbumRow
    @EnvironmentObject private var backend: Backend
    @State private var recent: [SharedPhotoRow] = []
    @State private var loaded = false

    var body: some View {
        let counts = backend.uploadCounts(albumID: album.id)
        let members = backend.memberCounts[album.id] ?? 1
        VStack(alignment: .leading, spacing: 10) {
            // The three newest photographs, as the same tall tiles the library uses.
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.frost)
                        if index < recent.count {
                            RemoteImage(path: recent[index].thumbPath ?? recent[index].storagePath)
                        } else if index == 0 && loaded {
                            Image(systemName: "photo.on.rectangle").font(.system(size: 20)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline) {
                Text(album.title).font(Theme.body(18, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 8)
                if backend.activeSharing?.albumID == album.id {
                    Text("SHARING NOW").font(Theme.label(10, weight: .bold)).tracking(1).foregroundStyle(Theme.amber)
                } else if counts.failed > 0 {
                    Text("\(counts.failed) upload\(counts.failed == 1 ? "" : "s") failed").font(Theme.body(12)).foregroundStyle(Theme.danger)
                } else if counts.pending > 0 {
                    Text("\(counts.pending) waiting to upload").font(Theme.body(12)).foregroundStyle(Theme.champagne)
                }
            }
            Text(subtitle(members: members)).font(Theme.body(13)).foregroundStyle(Theme.secondary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: "\(album.id)-\(backend.uploadRevision)") {
            if let photos = try? await backend.fetchPhotos(albumID: album.id) { recent = Array(photos.prefix(3)) }
            loaded = true
        }
    }

    private func subtitle(members: Int) -> String {
        var parts = ["\(members) member\(members == 1 ? "" : "s")"]
        if album.ownerID == backend.userID { parts.append("yours") }
        if let reveal = album.revealAt, reveal > Date() { parts.append("reveals \(ShareFormat.dateTime(reveal))") }
        return parts.joined(separator: " · ")
    }
}

/// New shared album: a title and an optional reveal time.
struct CreateAlbumSheet: View {
    let onCreated: (AlbumRow) -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var delayed = false
    @State private var revealAt = Date().addingTimeInterval(12 * 3600)
    @State private var busy = false
    @State private var error: String?

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("New shared album").font(Theme.title(26)).foregroundStyle(Theme.text)
                    ShareField(title: "Title, e.g. Saturday night", text: $title)
                    Toggle(isOn: $delayed) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Reveal later").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                            Text("Like waiting for film: everyone sees only their own photographs until the reveal time.")
                                .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .tint(Theme.amber)
                    .frame(minHeight: Theme.minTouch)
                    if delayed {
                        DatePicker("Reveal at", selection: $revealAt, in: Date().addingTimeInterval(300)...Date().addingTimeInterval(365 * 86400))
                            .foregroundStyle(Theme.text)
                            .tint(Theme.amber)
                            .frame(minHeight: Theme.minTouch)
                    }
                    if let error { NoticeText(text: error) }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne) }
                Button("Create album") { create() }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || cleanTitle.isEmpty || cleanTitle.count > 80)
                Button("Cancel") { dismiss() }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func create() {
        busy = true; error = nil
        Task {
            do {
                let album = try await backend.createAlbum(title: cleanTitle, revealAt: delayed ? revealAt : nil)
                Haptics.success()
                dismiss()
                onCreated(album)
            } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }
}

/// Join with a scanned QR code or a pasted link / token. The token is validated locally first.
struct JoinAlbumSheet: View {
    let onToken: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Join an album").font(Theme.title(26)).foregroundStyle(Theme.text)
                    Text("Point the camera at a friend's Silver QR code, or paste the invitation link they sent you.")
                        .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                    QRScannerView { scanned in accept(scanned, fromScanner: true) }
                        .aspectRatio(1, contentMode: .fit)
                    ShareField(title: "Paste invitation link", text: $text)
                    if let error { NoticeText(text: error) }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                Button("Join with this link") { accept(text, fromScanner: false) }
                    .buttonStyle(SharePillStyle())
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                HStack(spacing: 10) {
                    Button("Paste") { if let s = UIPasteboard.general.string { text = s; error = nil } }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    Button("Cancel") { dismiss() }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func accept(_ input: String, fromScanner: Bool) {
        guard let token = InviteLink.token(fromUserInput: input) else {
            error = fromScanner ? "That QR code isn't a Silver invitation." : "That doesn't look like a Silver invitation link."
            return
        }
        dismiss()
        onToken(token)
    }
}
