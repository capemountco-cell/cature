import SwiftUI
import SwiftData
import UIKit
import CatureCore

// MARK: - Start a sharing session

/// Choose how long new captures are shared to the album.
struct StartSessionSheet: View {
    let album: AlbumRow?
    let onDone: () async -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var choice: SessionDuration = .threeHours
    @State private var useCustom = false
    @State private var customEnd = Date().addingTimeInterval(2 * 3600)
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Share to \(album?.title ?? "this album")").font(Theme.title(26)).foregroundStyle(Theme.text)
                    Text("While sharing is on, every photograph you take in Silver is added to this album. Nothing taken before or after is uploaded, and your RAW originals never leave this device.")
                        .font(Theme.body(14)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(SessionDuration.presets, id: \.self) { option in
                        row(option.title, selected: !useCustom && choice == option) { useCustom = false; choice = option }
                    }
                    row("Until a set time", selected: useCustom) { useCustom = true }
                    if useCustom {
                        DatePicker("Ends", selection: $customEnd, in: Date().addingTimeInterval(120)...Date().addingTimeInterval(31 * 86400))
                            .foregroundStyle(Theme.text).tint(Theme.amber).frame(minHeight: Theme.minTouch)
                    }
                    if let other = backend.activeSharing, other.albumID != album?.id {
                        NoticeText(text: "You're currently sharing to \(other.albumTitle). Starting here switches new photographs to this album.", color: Theme.champagne)
                    }
                    if let error { NoticeText(text: error) }
                }
                .padding(20)
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne) }
                Button("Start sharing") { start() }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || album == nil)
                Button("Cancel") { dismiss() }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(busy)
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tick(); action() }) {
            HStack {
                Text(title).font(Theme.body(17, weight: selected ? .semibold : .regular)).foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 22)).foregroundStyle(selected ? Theme.amber : Theme.secondary)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 58)
            .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner).stroke(selected ? Theme.amber : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func start() {
        guard let album else { return }
        busy = true; error = nil
        let duration: SessionDuration = useCustom ? .until(customEnd) : choice
        Task {
            do {
                // If another album was being shared to, close that session first so only one is ever live.
                if let other = backend.activeSharing, other.albumID != album.id { await backend.endActiveSharing() }
                try await backend.startSession(album: album, duration: duration)
                Haptics.success()
                await onDone()
                dismiss()
            } catch let e {
                error = BackendErrorText.describe(e)
            }
            busy = false
        }
    }
}

// MARK: - Invite

/// Invitation as a QR code and a link, in the layout of a shared-roll card.
struct InviteSheet: View {
    let albumID: UUID
    let title: String
    let session: SessionRow?
    let onChange: () async -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss

    @State private var invitation: CreatedInvitation?
    @State private var existing: [InvitationInfo] = []
    @State private var hours = 24
    @State private var maxUses = 25
    @State private var busy = false
    @State private var error: String?
    @State private var sharing = false
    @State private var sessionEnded = false

    private var hasSession: Bool { session != nil && !sessionEnded }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    Text(title)
                        .font(Theme.title(30)).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                    Text(status)
                        .font(Theme.label(12, weight: .bold)).tracking(1.4)
                        .foregroundStyle(Theme.amber)
                        .multilineTextAlignment(.center)
                    if let invitation {
                        QRCodeView(text: invitation.url)
                            .frame(maxWidth: 300)
                            .padding(.vertical, 6)
                            .accessibilityLabel("Invitation QR code for \(title)")
                        if let pin = invitation.pin {
                            VStack(spacing: 4) {
                                Text("PIN")
                                    .font(Theme.label(12, weight: .bold)).tracking(1.4)
                                    .foregroundStyle(Theme.secondary)
                                Text(InvitePIN.display(pin))
                                    .font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("PIN \(pin.map(String.init).joined(separator: " "))")
                            .accessibilityIdentifier("invitePIN")
                            Text("Tell friends the PIN in person. It isn't in the QR code or the link. Five wrong tries cancel this invitation.")
                                .font(Theme.body(13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                        }
                        Text("Friends scan this in Silver, or open the link. Works \(invitation.maxUses) time\(invitation.maxUses == 1 ? "" : "s").")
                            .font(Theme.body(13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    } else {
                        options
                    }
                    if let error { NoticeText(text: error) }
                    if !existing.isEmpty { manage }
                }
                .padding(20)
            }
        }
        .safeAreaInset(edge: .bottom) { actions }
        .task { await reload() }
        .sheet(isPresented: $sharing) {
            if let invitation {
                ActivitySheet(items: ["Join \"\(title)\" on Silver: \(invitation.url)\nAsk me for the PIN."])
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private var status: String {
        if let session, !sessionEnded {
            return SessionRules.statusLabel(duration: session.duration, endsAt: session.endsAt, active: true)
        }
        if let invitation { return "INVITATION VALID UNTIL \(ShareFormat.dateTime(invitation.expiresAt).uppercased())" }
        return "INVITE FRIENDS"
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Invitation lasts")
            HStack(spacing: 8) {
                Chip(title: "1 hour", selected: hours == 1) { hours = 1 }
                Chip(title: "24 hours", selected: hours == 24) { hours = 24 }
                Chip(title: "7 days", selected: hours == 168) { hours = 168 }
            }
            SectionHeader(title: "Can be used by")
            HStack(spacing: 8) {
                Chip(title: "5 people", selected: maxUses == 5) { maxUses = 5 }
                Chip(title: "25", selected: maxUses == 25) { maxUses = 25 }
                Chip(title: "100", selected: maxUses == 100) { maxUses = 100 }
            }
            Text("Anyone holding the code can join until it expires, runs out, or you revoke it.")
                .font(Theme.body(13)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    private var manage: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Invitations").padding(.top, 14)
            ForEach(existing) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.isLive ? "Valid until \(ShareFormat.dateTime(item.expiresAt))" : (item.revokedAt != nil ? "Revoked" : "Expired or used up"))
                            .font(Theme.body(14, weight: .medium)).foregroundStyle(item.isLive ? Theme.text : Theme.secondary)
                        Text("Used \(item.useCount) of \(item.maxUses)").font(Theme.body(12)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    if item.isLive {
                        Button("Revoke") { revoke(item.id) }
                            .font(Theme.body(14, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                            .frame(minWidth: 72, minHeight: Theme.minTouch)
                            .accessibilityLabel("Revoke invitation valid until \(ShareFormat.dateTime(item.expiresAt))")
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
            }
        }
    }

    @ViewBuilder private var actions: some View {
        BottomActions {
            if busy { ProgressView().tint(Theme.champagne) }
            if invitation != nil {
                Button { sharing = true } label: { Label("Send the link", systemImage: "square.and.arrow.up") }
                    .buttonStyle(SharePillStyle(height: 68))
                if hasSession {
                    Button("End now") { endSession() }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 60))
                        .accessibilityHint("Stops sharing your new photographs to this album")
                } else if let invitation {
                    Button("Revoke this invitation") { revoke(invitation.inviteID) }
                        .buttonStyle(SharePillStyle(kind: .destructive, height: 60))
                }
            } else {
                Button { create() } label: { Label("Create invitation", systemImage: "qrcode") }
                    .buttonStyle(SharePillStyle(height: 68))
            }
            Button("Done") { dismiss() }
                .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
        }
        .disabled(busy)
    }

    private func reload() async {
        if let list = try? await backend.listInvitations(albumID: albumID) { existing = list }
    }

    private func create() {
        busy = true; error = nil
        Task {
            do {
                invitation = try await backend.createInvitation(albumID: albumID, hours: hours, maxUses: maxUses)
                Haptics.success()
                await reload()
            } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }

    private func revoke(_ id: UUID) {
        busy = true; error = nil
        Task {
            do {
                try await backend.revokeInvitation(id: id)
                if invitation?.inviteID == id { invitation = nil }
                await reload()
            } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }

    private func endSession() {
        guard let session else { return }
        busy = true; error = nil
        Task {
            do {
                try await backend.endSession(id: session.id)
                sessionEnded = true
                await onChange()
            } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }
}

// MARK: - Members

struct MembersSheet: View {
    @ObservedObject var model: AlbumDetailModel
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var removing: MemberRow?
    @State private var busy = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Members").font(Theme.title(26)).foregroundStyle(Theme.text)
                    ForEach(model.members) { member in
                        HStack(spacing: 12) {
                            AvatarView(path: member.userID == backend.userID ? backend.avatarPath : model.profiles[member.userID]?.avatarPath)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.name(of: member.userID)).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                                Text(member.isOwner ? "Owner" : "Member").font(Theme.body(12)).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            if model.isOwner && !member.isOwner {
                                Button("Remove") { removing = member }
                                    .font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.danger)
                                    .frame(minWidth: 76, minHeight: Theme.minTouch)
                                    .accessibilityLabel("Remove \(model.name(of: member.userID))")
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 60)
                        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                    }
                    if model.members.isEmpty {
                        Text("No members loaded yet.").font(Theme.body(14)).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(20)
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne) }
                Button("Done") { dismiss() }.buttonStyle(SharePillStyle(kind: .secondary, height: 60))
            }
        }
        .confirmationDialog("Remove this member?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove from album", role: .destructive) {
                guard let member = removing else { return }
                removing = nil; busy = true
                Task {
                    _ = await model.run { try await backend.remove(member: member.userID, from: model.albumID) }
                    busy = false
                }
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: {
            Text("They lose access immediately and can't rejoin with an invitation. Photographs they shared stay in the album.")
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }
}

// MARK: - Reveal time

struct RevealSheet: View {
    let albumID: UUID
    let current: Date?
    let onDone: () async -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(12 * 3600)
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Reveal time").font(Theme.title(26)).foregroundStyle(Theme.text)
                    Text(current.map { $0 > Date() ? "Photographs are hidden from other members until \(ShareFormat.dateTime($0))." : "This album was revealed \(ShareFormat.dateTime($0))." }
                         ?? "Everyone sees photographs as soon as they're added.")
                        .font(Theme.body(14)).foregroundStyle(Theme.secondary)
                    DatePicker("Reveal at", selection: $date, in: Date().addingTimeInterval(300)...Date().addingTimeInterval(365 * 86400))
                        .datePickerStyle(.graphical)
                        .tint(Theme.amber)
                    if let error { NoticeText(text: error) }
                }
                .padding(20)
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne) }
                Button("Hide until this time") { apply(date) }.buttonStyle(SharePillStyle())
                Button("Reveal everything now") { apply(nil) }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(current == nil || (current ?? Date()) <= Date())
                Button("Cancel") { dismiss() }.buttonStyle(SharePillStyle(kind: .secondary, height: 56))
            }
            .disabled(busy)
        }
        .onAppear { if let c = current, c > Date() { date = c } }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func apply(_ value: Date?) {
        busy = true; error = nil
        Task {
            do {
                try await backend.setReveal(albumID: albumID, revealAt: value)
                await onDone()
                dismiss()
            } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }
}

// MARK: - Add from my library

/// The explicit way to share: pick developed photographs from the library and add them to the album.
struct LibraryPickerSheet: View {
    let albumID: UUID
    let onQueued: (Int) -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [PhotoRecord] = []
    @State private var selected: Set<UUID> = []

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if photos.isEmpty {
                EmptyState(systemName: "photo.on.rectangle", title: "Your library is empty",
                           message: "Take or import a photograph first. Film-roll frames appear here once they're developed.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Add to album").font(Theme.title(26)).foregroundStyle(Theme.text)
                        Text("A share-sized JPEG of each chosen photograph is uploaded, without location data. Originals stay on this device.")
                            .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 3) {
                            ForEach(photos, id: \.id) { photo in
                                LibraryPickerCell(url: backend.darkroom.thumbURL(photo), selected: selected.contains(photo.id)) {
                                    if selected.contains(photo.id) { selected.remove(photo.id) } else { selected.insert(photo.id) }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                Button(selected.isEmpty ? "Choose photographs" : "Add \(selected.count) to album") {
                    let ids = photos.filter { selected.contains($0.id) }.map(\.id)
                    backend.addToAlbum(photoIDs: ids, albumID: albumID)
                    Haptics.success()
                    onQueued(ids.count)
                    dismiss()
                }
                .buttonStyle(SharePillStyle())
                .disabled(selected.isEmpty)
                Button("Cancel") { dismiss() }.buttonStyle(SharePillStyle(kind: .secondary, height: 56))
            }
        }
        .onAppear(perform: load)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func load() {
        let descriptor = FetchDescriptor<PhotoRecord>(sortBy: [SortDescriptor(\PhotoRecord.capturedAt, order: .reverse)])
        let all = (try? backend.darkroom.context.fetch(descriptor)) ?? []
        photos = all.filter { $0.isDeveloped() }
    }
}

private struct LibraryPickerCell: View {
    let url: URL
    let selected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: { Haptics.tick(); toggle() }) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = ImageCache.shared.image(at: url) {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Theme.surface.overlay(Image(systemName: "photo").foregroundStyle(Theme.secondary))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? Theme.amber : Color.clear, lineWidth: 3))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(selected ? Theme.amber : Color.white.opacity(0.8))
                        .shadow(radius: 2)
                        .padding(6)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photograph")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Full-screen viewer

struct SharedPhotoViewer: View {
    let photo: SharedPhotoRow
    let uploader: String
    let canDelete: Bool
    /// Shown to the album's owner: use this photograph as the album's cover.
    var canSetCover = false
    let onClose: (Bool) -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var zoom: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RemoteImage(path: photo.storagePath, fill: false)
                .scaleEffect(zoom)
                .gesture(MagnificationGesture()
                    .onChanged { zoom = min(max($0, 1), 4) }
                    .onEnded { _ in withAnimation { if zoom < 1.1 { zoom = 1 } } })
                .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2 } }
                .accessibilityLabel("Photograph by \(uploader)")
        }
        .overlay(alignment: .top) {
            VStack(spacing: 2) {
                Text(uploader).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text)
                Text(caption).font(Theme.body(12)).foregroundStyle(Theme.secondary)
            }
            .padding(.top, 14)
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne) }
                if let message { NoticeText(text: message, color: Theme.champagne) }
                Button { save() } label: { Label("Save to my library", systemImage: "square.and.arrow.down") }
                    .buttonStyle(SharePillStyle())
                if canSetCover {
                    Button { useAsCover() } label: { Label("Use as album cover", systemImage: "rectangle.portrait.on.rectangle.portrait") }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                }
                HStack(spacing: 10) {
                    if canDelete {
                        Button { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                            .buttonStyle(SharePillStyle(kind: .destructive, height: 56))
                    }
                    Button("Close") { onClose(false); dismiss() }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                }
            }
            .disabled(busy)
        }
        .confirmationDialog("Delete this photograph from the album?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete for everyone", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        }
        .preferredColorScheme(.dark)
    }

    private var caption: String {
        var parts: [String] = []
        if let p = photo.profileName, !p.isEmpty { parts.append(p) }
        if let f = photo.captureFormat, !f.isEmpty { parts.append(f) }
        if let d = photo.capturedAt ?? photo.createdAt { parts.append(ShareFormat.dateTime(d)) }
        return parts.joined(separator: " · ")
    }

    private func save() {
        busy = true; message = nil
        Task {
            do {
                try await backend.saveToLibrary(photo)
                Haptics.success()
                message = "Saved to your library."
            } catch let e { message = BackendErrorText.describe(e) }
            busy = false
        }
    }

    private func useAsCover() {
        busy = true; message = nil
        Task {
            do {
                try await backend.setCover(albumID: photo.albumID, from: photo)
                Haptics.success()
                message = "This is now the album's cover."
            } catch let e { message = BackendErrorText.describe(e) }
            busy = false
        }
    }

    private func delete() {
        busy = true; message = nil
        Task {
            do {
                try await backend.delete(photo: photo)
                onClose(true)
                dismiss()
            } catch let e { message = BackendErrorText.describe(e) }
            busy = false
        }
    }
}

// MARK: - Choose one photograph

/// Picks a single developed photograph from the library (album cover, profile picture).
struct SinglePhotoPickerSheet: View {
    let title: String
    let explanation: String
    let actionTitle: String
    let onPick: (PhotoRecord) -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [PhotoRecord] = []
    @State private var selected: UUID?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if photos.isEmpty {
                EmptyState(systemName: "photo.on.rectangle", title: "Your library is empty",
                           message: "Take or import a photograph first. Film-roll frames appear here once they're developed.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(title).font(Theme.title(26)).foregroundStyle(Theme.text)
                        Text(explanation).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 3) {
                            ForEach(photos, id: \.id) { photo in
                                LibraryPickerCell(url: backend.darkroom.thumbURL(photo), selected: selected == photo.id) {
                                    selected = selected == photo.id ? nil : photo.id
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                Button(actionTitle) {
                    guard let photo = photos.first(where: { $0.id == selected }) else { return }
                    Haptics.success()
                    onPick(photo)
                    dismiss()
                }
                .buttonStyle(SharePillStyle())
                .disabled(selected == nil)
                Button("Cancel") { dismiss() }.buttonStyle(SharePillStyle(kind: .secondary, height: 56))
            }
        }
        .onAppear {
            let descriptor = FetchDescriptor<PhotoRecord>(sortBy: [SortDescriptor(\PhotoRecord.capturedAt, order: .reverse)])
            let all = (try? backend.darkroom.context.fetch(descriptor)) ?? []
            photos = all.filter { $0.isDeveloped() }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }
}
