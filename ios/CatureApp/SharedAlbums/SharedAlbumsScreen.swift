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
    @State private var joinPrefill: String?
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
            JoinAlbumSheet(initialToken: joinPrefill) { joined in
                Haptics.success()
                toast = "Joined \(joined.title)"
                path = [joined.albumID]
            }
            .environmentObject(backend)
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

    /// A deep-link or camera-scanned token waits here until sharing is started, then opens the join
    /// sheet straight at the PIN step. The PIN is never in the link.
    private func takePendingToken() {
        guard backend.isSignedIn, let token = backend.pendingJoinToken else { return }
        backend.pendingJoinToken = nil
        joinPrefill = token
        showJoin = true
    }

    private func openJoin() {
        joinPrefill = nil
        showJoin = true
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
                    NoticeText(text: "Add your name to join the album you were invited to.", color: Theme.amber).padding(.horizontal, 20).padding(.top, 12)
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
                Button { showCreate = true } label: { Label("New shared album", systemImage: "plus") }
                    .buttonStyle(SharePillStyle())
                HStack(spacing: 10) {
                    Button { openJoin() } label: { Label("Join", systemImage: "qrcode.viewfinder") }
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

/// Join in two steps: scan the friend's QR code (or paste the link), then type the 6-digit PIN
/// they read out. The PIN is checked on the server; five wrong tries cancel the invitation.
struct JoinAlbumSheet: View {
    var initialToken: String?
    let onJoined: ((albumID: UUID, title: String)) -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var token: String?
    @State private var pin = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var pinFocused: Bool

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if token == nil { scanStep } else { pinStep }
                    if let error { NoticeText(text: error) }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if token == nil {
                    Button("Next") { accept(text, fromScanner: false) }
                        .buttonStyle(SharePillStyle())
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    HStack(spacing: 10) {
                        Button("Paste") { if let s = UIPasteboard.general.string { text = s; error = nil } }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                        Button("Cancel") { dismiss() }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    }
                } else {
                    if busy { ProgressView().tint(Theme.champagne).frame(height: 24) }
                    Button("Join") { join() }
                        .buttonStyle(SharePillStyle())
                        .disabled(busy || !InvitePIN.isValid(pin))
                        .accessibilityIdentifier("joinWithPIN")
                    HStack(spacing: 10) {
                        if initialToken == nil {
                            Button("Scan again") { token = nil; reset() }
                                .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                        }
                        Button("Cancel") { dismiss() }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    }
                }
            }
        }
        .onAppear { if token == nil, let initialToken { token = initialToken; pinFocused = true } }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private var scanStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Join an album").font(Theme.title(26)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("Point the camera at a friend's Silver QR code, or paste the link they sent you. Then type the PIN they tell you.")
                .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            QRScannerView { scanned in accept(scanned, fromScanner: true) }
                .aspectRatio(1, contentMode: .fit)
            ShareField(title: "Paste invitation link", text: $text)
        }
    }

    private var pinStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Invitation found", systemImage: "checkmark.circle.fill")
                .font(Theme.label(14, weight: .semibold)).foregroundStyle(Theme.champagne)
            Text("Enter the PIN").font(Theme.title(26)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("Ask the person who showed you the code for its 6-digit PIN. It isn't in the link, so a forwarded link alone can't join.")
                .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            PINBoxes(pin: pin)
                .overlay {
                    // The real field sits on top so a tap anywhere on the boxes focuses it and the
                    // keyboard's one-time-code autofill and VoiceOver both work.
                    TextField("", text: Binding(get: { pin }, set: { pin = InvitePIN.clean($0); error = nil }))
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($pinFocused)
                        .foregroundStyle(.clear).tint(.clear)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("PIN, 6 digits")
                        .accessibilityValue(pin.isEmpty ? "Empty" : pin.map(String.init).joined(separator: " "))
                        .onSubmit { join() }
                }
                .contentShape(Rectangle())
                .onTapGesture { pinFocused = true }
        }
    }

    private func reset() {
        pin = ""; error = nil; text = ""
    }

    private func accept(_ input: String, fromScanner: Bool) {
        guard let found = InviteLink.token(fromUserInput: input) else {
            error = fromScanner ? "That QR code isn't a Silver invitation." : "That doesn't look like a Silver invitation link."
            return
        }
        Haptics.success()
        error = nil
        token = found
        pinFocused = true
    }

    private func join() {
        guard let token, InvitePIN.isValid(pin), !busy else { return }
        busy = true; error = nil
        Task {
            do {
                let joined = try await backend.redeemInvite(token: token, pin: pin)
                dismiss()
                onJoined(joined)
            } catch let e {
                Haptics.warning()
                pin = ""
                error = BackendErrorText.describe(e)
                if (e as? BackendError) == .invalidInvitation, initialToken == nil { self.token = nil }
            }
            busy = false
        }
    }
}

/// Six boxes showing the digits typed so far. Decorative: the text field over them is what
/// VoiceOver reads.
struct PINBoxes: View {
    let pin: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<InvitePIN.length, id: \.self) { i in
                let digits = Array(pin)
                let filled = i < digits.count
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(i == digits.count ? Theme.champagne : Color.white.opacity(0.16), lineWidth: i == digits.count ? 2 : 1)
                    }
                    .overlay {
                        Text(filled ? String(digits[i]) : "")
                            .font(Theme.title(26)).monospacedDigit().foregroundStyle(Theme.text)
                    }
                    .frame(height: 60)
                    .frame(maxWidth: .infinity)
                if i == 2 { Spacer().frame(width: 6) }
            }
        }
        .accessibilityHidden(true)
    }
}
