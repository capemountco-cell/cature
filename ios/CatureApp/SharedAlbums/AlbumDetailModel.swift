import SwiftUI
import CatureCore

/// Loads one album and keeps it fresh (realtime when available, pull-to-refresh always).
@MainActor
final class AlbumDetailModel: ObservableObject {
    let albumID: UUID
    private let backend: Backend

    @Published private(set) var album: AlbumRow?
    @Published private(set) var photos: [SharedPhotoRow] = []
    @Published private(set) var members: [MemberRow] = []
    @Published private(set) var profiles: [UUID: ProfileRow] = [:]
    @Published private(set) var sessions: [SessionRow] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var isLive = false
    /// The album was deleted, or this user is no longer a member.
    @Published private(set) var isGone = false
    @Published var error: String?

    private var feed: Backend.AlbumFeed?
    private var refreshTask: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?

    init(albumID: UUID, backend: Backend) {
        self.albumID = albumID
        self.backend = backend
        album = backend.album(id: albumID)
    }

    var isOwner: Bool { album != nil && album?.ownerID == backend.userID }
    var activeSessions: [SessionRow] { sessions.filter(\.isActive) }
    var mySession: SessionRow? { activeSessions.first { $0.startedBy == backend.userID } }
    var isHiddenUntilReveal: Bool { !(album?.isRevealed ?? true) }

    func name(of user: UUID) -> String {
        if user == backend.userID { return "You" }
        return profiles[user]?.displayName ?? "Member"
    }

    func canDelete(_ photo: SharedPhotoRow) -> Bool { isOwner || photo.uploaderID == backend.userID }

    func start() async {
        await load()
        if feed == nil {
            feed = await backend.openFeed(albumID: albumID) { [weak self] in
                Task { @MainActor in self?.scheduleRefresh() }
            }
            isLive = feed != nil
        }
    }

    func stop() async {
        refreshTask?.cancel(); revealTask?.cancel()
        if let feed { await backend.closeFeed(feed) }
        feed = nil
        isLive = false
    }

    /// Coalesces bursts of realtime events into one reload.
    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    func load() async {
        guard backend.isSignedIn else { return }
        isLoading = true
        defer { isLoading = false; hasLoaded = true }
        do {
            guard let fresh = try await backend.fetchAlbum(id: albumID) else {
                isGone = true
                return
            }
            album = fresh
            async let photoRows = backend.fetchPhotos(albumID: albumID)
            async let memberRows = backend.fetchMembers(albumID: albumID)
            async let sessionRows = backend.fetchSessions(albumID: albumID)
            let (p, m, s) = try await (photoRows, memberRows, sessionRows)
            photos = p
            members = m.sorted { ($0.isOwner ? 0 : 1, $0.joinedAt ?? .distantPast) < ($1.isOwner ? 0 : 1, $1.joinedAt ?? .distantPast) }
            sessions = s
            let ids = Array(Set(m.map(\.userID) + p.map(\.uploaderID)))
            if let found = try? await backend.fetchProfiles(ids: ids) { profiles = found }
            error = nil
            scheduleReveal()
        } catch let e {
            error = BackendErrorText.describe(e)
        }
    }

    /// Other members' photographs become visible at the reveal time, so reload just after it.
    private func scheduleReveal() {
        revealTask?.cancel()
        guard let reveal = album?.revealAt, reveal > Date() else { return }
        let delay = min(reveal.timeIntervalSinceNow + 2, 6 * 3600)
        revealTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    func run(_ work: @escaping () async throws -> Void) async -> Bool {
        do {
            try await work()
            await load()
            return true
        } catch let e {
            error = BackendErrorText.describe(e)
            Haptics.warning()
            return false
        }
    }
}
