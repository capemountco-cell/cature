import Foundation
import SwiftUI
import SwiftData
import Network
import UIKit
import Supabase
import CatureCore

/// Everything that talks to Supabase: sign-in, shared albums, timed sharing sessions and the upload queue.
///
/// The app is fully usable without it. Only the project's public URL and publishable key are in the
/// bundle; every request is made as the signed-in user and is limited by Row Level Security.
/// Photographs are uploaded only (a) while a sharing session the user started is active, or
/// (b) when the user explicitly adds chosen photographs to an album.
@MainActor
final class Backend: ObservableObject {
    let darkroom: Darkroom
    let settings: AppSettings
    let client: SupabaseClient?

    @Published var pendingJoinToken: String?
    @Published private(set) var isSignedIn = false
    @Published private(set) var userEmail: String?
    @Published private(set) var userID: UUID?
    @Published private(set) var displayName = ""
    @Published private(set) var activeSharing: ActiveSharing?
    @Published private(set) var albums: [AlbumRow] = []
    @Published private(set) var memberCounts: [UUID: Int] = [:]
    @Published private(set) var isLoadingAlbums = false
    @Published private(set) var albumsError: String?
    @Published private(set) var isOnline = true
    /// Changes whenever the upload queue changes, so views re-read the counts.
    @Published private(set) var uploadRevision = 0
    @Published private(set) var uploadingPhotoID: UUID?

    var isConfigured: Bool { client != nil }

    static let sharedBucket = "cature-shared"
    private static let sharingKey = "cature.activeSharing"
    private let monitor = NWPathMonitor()
    private var authTask: Task<Void, Never>?
    private var queueTask: Task<Void, Never>?
    private var retryAfter: [UUID: Date] = [:]
    private var timer: Timer?
    private var foregroundObserver: NSObjectProtocol?
    private let maxAttempts = 6

    init(darkroom: Darkroom, settings: AppSettings) {
        self.darkroom = darkroom
        self.settings = settings
        client = Backend.makeClient()
        displayName = settings.displayName

        if let data = UserDefaults.standard.data(forKey: Backend.sharingKey),
           let saved = try? JSONDecoder().decode(ActiveSharing.self, from: data), saved.isValid {
            activeSharing = saved
        }
        guard let client else { return }

        isSignedIn = client.auth.currentSession != nil
        userID = client.auth.currentUser?.id
        userEmail = client.auth.currentUser?.email
        if !isSignedIn { setSharing(nil) }

        authTask = Task { [weak self] in
            for await change in client.auth.authStateChanges {
                await self?.authChanged(event: change.event, session: change.session)
            }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.setOnline(online) }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private static func makeClient() -> SupabaseClient? {
        func value(_ key: String) -> String? {
            guard let s = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.contains("$(") ? nil : t
        }
        guard let urlText = value("SupabaseURL"), let key = value("SupabasePublishableKey"),
              let url = URL(string: urlText), url.scheme == "https", url.host != nil else { return nil }
        return SupabaseClient(supabaseURL: url, supabaseKey: key)
    }

    // MARK: Plumbing

    private func requireClient() throws -> SupabaseClient {
        guard let client else { throw BackendError.notConfigured }
        return client
    }

    private func requireUser() throws -> UUID {
        guard isSignedIn, let userID else { throw BackendError.notSignedIn }
        return userID
    }

    private func rpc(_ name: String, _ params: some Encodable) async throws -> Data {
        let c = try requireClient()
        let response: PostgrestResponse<Void> = try await c.rpc(name, params: params).execute()
        return response.data
    }

    private func invoke(_ function: String, body: some Encodable) async throws -> Data {
        let c = try requireClient()
        return try await c.functions.invoke(function, options: FunctionInvokeOptions(body: body)) { data, _ in data }
    }

    private func setOnline(_ online: Bool) {
        if online != isOnline { isOnline = online }
        if online { kickQueue() }
    }

    /// Periodic housekeeping: expire the sharing indicator and move the upload queue along.
    private func tick() {
        if let a = activeSharing, !a.isValid { setSharing(nil) }
        kickQueue()
    }

    // MARK: Authentication

    private func authChanged(event: AuthChangeEvent, session: Session?) async {
        switch event {
        case .signedOut:
            clearAccountState()
        default:
            guard let session else {
                if event == .initialSession { clearAccountState() }
                return
            }
            let wasSignedIn = isSignedIn && userID == session.user.id
            isSignedIn = true
            userID = session.user.id
            userEmail = session.user.email
            if !wasSignedIn || event == .initialSession || event == .signedIn { await afterSignIn() }
        }
    }

    private func clearAccountState() {
        isSignedIn = false
        userID = nil
        userEmail = nil
        albums = []
        memberCounts = [:]
        setSharing(nil)
        queueTask?.cancel(); queueTask = nil
    }

    private var signInWorkRunning = false

    private func afterSignIn() async {
        guard !signInWorkRunning else { return }
        signInWorkRunning = true
        defer { signInWorkRunning = false }
        _ = try? await ensureProfile(name: nil)
        await refreshAlbums()
        await restoreSharing()
        kickQueue()
    }

    /// Emails a 6-digit sign-in code (creates the account if it doesn't exist).
    func sendCode(email: String) async throws {
        try await requireClient().auth.signInWithOTP(email: email, shouldCreateUser: true)
    }

    func verify(email: String, code: String, type: EmailOTPType = .email) async throws {
        _ = try await requireClient().auth.verifyOTP(email: email, token: code, type: type)
    }

    func signIn(email: String, password: String) async throws {
        _ = try await requireClient().auth.signIn(email: email, password: password)
    }

    /// Returns true when the address still has to be confirmed with the emailed code.
    func signUp(email: String, password: String) async throws -> Bool {
        let response = try await requireClient().auth.signUp(email: email, password: password)
        if case .session = response { return false }
        return true
    }

    func signOut() async {
        if let client { try? await client.auth.signOut(scope: .local) }
        clearAccountState()
    }

    /// Deletes all of the user's Cature data on the server, then signs out on this device.
    func deleteAccount() async throws {
        _ = try requireUser()
        struct Body: Encodable { let action = "delete"; let confirm = "DELETE" }
        _ = try await invoke("cature-account", body: Body())
        for job in allJobs() { darkroom.context.delete(job) }
        try? darkroom.context.save()
        uploadRevision &+= 1
        await signOut()
    }

    @discardableResult
    func ensureProfile(name: String?) async throws -> ProfileRow {
        var params: [String: String] = [:]
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { params["display_name"] = String(trimmed.prefix(40)) }
        let row = try BackendCoding.one(ProfileRow.self, from: try await rpc("cature_ensure_profile", params))
        displayName = row.displayName
        if settings.displayName != row.displayName { settings.displayName = row.displayName }
        return row
    }

    // MARK: Albums

    func refreshAlbums() async {
        guard let client, isSignedIn else { return }
        isLoadingAlbums = true
        defer { isLoadingAlbums = false }
        do {
            let a: PostgrestResponse<Void> = try await client.from("cature_albums").select().order("created_at", ascending: false).execute()
            let rows = try BackendCoding.many(AlbumRow.self, from: a.data)
            let m: PostgrestResponse<Void> = try await client.from("cature_album_members").select().execute()
            let members = (try? BackendCoding.many(MemberRow.self, from: m.data)) ?? []
            var counts: [UUID: Int] = [:]
            for row in members where row.isActive { counts[row.albumID, default: 0] += 1 }
            albums = rows
            memberCounts = counts
            albumsError = nil
            if let s = activeSharing, let album = rows.first(where: { $0.id == s.albumID }) {
                if album.isArchived { setSharing(nil) }
                else if album.title != s.albumTitle { var u = s; u.albumTitle = album.title; setSharing(u) }
            } else if activeSharing != nil { setSharing(nil) }
        } catch {
            albumsError = BackendErrorText.describe(error)
        }
    }

    func album(id: UUID) -> AlbumRow? { albums.first { $0.id == id } }

    @discardableResult
    func createAlbum(title: String, revealAt: Date?) async throws -> AlbumRow {
        _ = try requireUser()
        var params: [String: String] = ["title": title.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let revealAt { params["reveal_at"] = BackendCoding.string(from: revealAt) }
        let row = try BackendCoding.one(AlbumRow.self, from: try await rpc("cature_create_album", params))
        await refreshAlbums()
        return row
    }

    func fetchAlbum(id: UUID) async throws -> AlbumRow? {
        let c = try requireClient()
        let r: PostgrestResponse<Void> = try await c.from("cature_albums").select().eq("id", value: BackendCoding.id(id)).execute()
        return try BackendCoding.many(AlbumRow.self, from: r.data).first
    }

    func rename(albumID: UUID, title: String) async throws {
        let c = try requireClient()
        let _: PostgrestResponse<Void> = try await c.from("cature_albums").update(["title": title], returning: .minimal)
            .eq("id", value: BackendCoding.id(albumID)).execute()
        await refreshAlbums()
    }

    func setArchived(albumID: UUID, archived: Bool) async throws {
        struct Params: Encodable { let album: String; let archived: Bool }
        _ = try await rpc("cature_archive_album", Params(album: BackendCoding.id(albumID), archived: archived))
        if archived, activeSharing?.albumID == albumID { setSharing(nil) }
        await refreshAlbums()
    }

    func setReveal(albumID: UUID, revealAt: Date?) async throws {
        let params = NullableStringArgs(values: ["album": BackendCoding.id(albumID), "reveal_at": revealAt.map(BackendCoding.string(from:))])
        _ = try await rpc("cature_set_album_reveal", params)
        await refreshAlbums()
    }

    func leave(albumID: UUID) async throws {
        _ = try await rpc("cature_leave_album", ["album": BackendCoding.id(albumID)])
        if activeSharing?.albumID == albumID { setSharing(nil) }
        discardUploads(albumID: albumID, onlyFailed: false)
        await refreshAlbums()
    }

    func remove(member: UUID, from albumID: UUID) async throws {
        _ = try await rpc("cature_remove_member", ["album": BackendCoding.id(albumID), "member": BackendCoding.id(member)])
    }

    func deleteAlbum(id: UUID) async throws {
        struct Body: Encodable { let action = "delete"; let album_id: String }
        _ = try await invoke("cature-album", body: Body(album_id: BackendCoding.id(id)))
        if activeSharing?.albumID == id { setSharing(nil) }
        discardUploads(albumID: id, onlyFailed: false)
        await refreshAlbums()
    }

    func fetchMembers(albumID: UUID) async throws -> [MemberRow] {
        let c = try requireClient()
        let r: PostgrestResponse<Void> = try await c.from("cature_album_members").select().eq("album_id", value: BackendCoding.id(albumID)).execute()
        return try BackendCoding.many(MemberRow.self, from: r.data).filter(\.isActive)
    }

    func fetchProfiles(ids: [UUID]) async throws -> [UUID: ProfileRow] {
        guard !ids.isEmpty else { return [:] }
        let c = try requireClient()
        let r: PostgrestResponse<Void> = try await c.from("cature_profiles").select("id,display_name,avatar_path")
            .in("id", values: ids.map { BackendCoding.id($0) }).execute()
        var out: [UUID: ProfileRow] = [:]
        for p in try BackendCoding.many(ProfileRow.self, from: r.data) { out[p.id] = p }
        return out
    }

    func fetchPhotos(albumID: UUID) async throws -> [SharedPhotoRow] {
        let c = try requireClient()
        let r: PostgrestResponse<Void> = try await c.from("cature_shared_photos").select()
            .eq("album_id", value: BackendCoding.id(albumID)).order("created_at", ascending: false).limit(1000).execute()
        return try BackendCoding.many(SharedPhotoRow.self, from: r.data)
    }

    func fetchSessions(albumID: UUID) async throws -> [SessionRow] {
        let c = try requireClient()
        let r: PostgrestResponse<Void> = try await c.from("cature_sharing_sessions").select()
            .eq("album_id", value: BackendCoding.id(albumID)).order("started_at", ascending: false).limit(30).execute()
        return try BackendCoding.many(SessionRow.self, from: r.data)
    }

    private func fetchSession(id: UUID) async throws -> SessionRow? {
        let c = try requireClient()
        let r: PostgrestResponse<Void> = try await c.from("cature_sharing_sessions").select().eq("id", value: BackendCoding.id(id)).execute()
        return try BackendCoding.many(SessionRow.self, from: r.data).first
    }

    /// Deletes a shared photograph: the files first, then the row (uploader or album owner).
    func delete(photo: SharedPhotoRow) async throws {
        let c = try requireClient()
        let paths = [photo.storagePath] + (photo.thumbPath.map { [$0] } ?? [])
        _ = try await c.storage.from(Backend.sharedBucket).remove(paths: paths)
        let _: PostgrestResponse<Void> = try await c.from("cature_shared_photos").delete(returning: .minimal)
            .eq("id", value: BackendCoding.id(photo.id)).execute()
        RemoteImageStore.shared.forget(paths)
    }

    func download(path: String) async throws -> Data {
        try await requireClient().storage.from(Backend.sharedBucket).download(path: path)
    }

    /// Copies a shared photograph into the local library as an imported picture.
    func saveToLibrary(_ photo: SharedPhotoRow) async throws {
        let data = try await download(path: photo.storagePath)
        let ext = (photo.storagePath as NSString).pathExtension
        _ = try darkroom.importImage(data: data, fileExtension: ext.isEmpty ? "jpg" : ext, profile: .neutral)
    }

    // MARK: Invitations

    func createInvitation(albumID: UUID, hours: Int, maxUses: Int) async throws -> CreatedInvitation {
        struct Body: Encodable { let action = "create"; let album_id: String; let expires_in_hours: Int; let max_uses: Int }
        let data = try await invoke("cature-invite", body: Body(album_id: BackendCoding.id(albumID), expires_in_hours: hours, max_uses: maxUses))
        return try BackendCoding.decoder.decode(CreatedInvitation.self, from: data)
    }

    func listInvitations(albumID: UUID) async throws -> [InvitationInfo] {
        struct Body: Encodable { let action = "list"; let album_id: String }
        struct Reply: Decodable { let invitations: [InvitationInfo] }
        let data = try await invoke("cature-invite", body: Body(album_id: BackendCoding.id(albumID)))
        return try BackendCoding.decoder.decode(Reply.self, from: data).invitations
    }

    func revokeInvitation(id: UUID) async throws {
        struct Body: Encodable { let action = "revoke"; let invite_id: String }
        _ = try await invoke("cature-invite", body: Body(invite_id: BackendCoding.id(id)))
    }

    /// Joins the album an invitation points to. The token is checked locally before it is sent.
    func redeemInvite(token: String) async throws -> (albumID: UUID, title: String) {
        _ = try requireUser()
        guard InviteLink.isValid(token: token) else { throw BackendError.invalidInvitation }
        struct Body: Encodable { let action = "redeem"; let token: String }
        struct Reply: Decodable { let album_id: UUID; let title: String }
        do {
            let data = try await invoke("cature-invite", body: Body(token: token))
            let reply = try BackendCoding.decoder.decode(Reply.self, from: data)
            await refreshAlbums()
            return (reply.album_id, reply.title)
        } catch let FunctionsError.httpError(code, _) where code == 404 {
            throw BackendError.invalidInvitation
        }
    }

    // MARK: Sharing sessions

    /// Starts a timed sharing session. From now until it ends, new captures are queued for this album.
    @discardableResult
    func startSession(album: AlbumRow, duration: SessionDuration) async throws -> SessionRow {
        _ = try requireUser()
        var endsAt: Date?
        switch duration {
        case .untilSunrise:
            guard let location = await LocationProvider.shared.current() else {
                throw BackendError.message("Cature needs your location once to work out when the sun rises. Allow location access, or choose another duration.")
            }
            guard let sunrise = SunCalculator.nextSunrise(after: Date(), latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) else {
                throw BackendError.message("There's no sunrise where you are right now. Choose another duration.")
            }
            endsAt = max(sunrise, Date().addingTimeInterval(120))
        case .until(let date):
            endsAt = max(date, Date().addingTimeInterval(120))
        default:
            endsAt = nil
        }
        let params = NullableStringArgs(values: ["album": BackendCoding.id(album.id), "duration_kind": duration.serverKind,
                                                 "ends_at": endsAt.map(BackendCoding.string(from:))])
        let row = try BackendCoding.one(SessionRow.self, from: try await rpc("cature_start_session", params))
        setSharing(ActiveSharing(albumID: album.id, albumTitle: album.title, sessionID: row.id, endsAt: row.endsAt))
        return row
    }

    func endSession(id: UUID) async throws {
        _ = try await rpc("cature_end_session", ["session": BackendCoding.id(id)])
        if activeSharing?.sessionID == id { setSharing(nil) }
    }

    /// Stops sharing new captures. The indicator clears even if the server can't be reached;
    /// the server-side session then simply runs out (or is refused on upload).
    func endActiveSharing() async {
        guard let a = activeSharing else { return }
        setSharing(nil)
        _ = try? await rpc("cature_end_session", ["session": BackendCoding.id(a.sessionID)])
    }

    private func setSharing(_ value: ActiveSharing?) {
        if activeSharing != value { activeSharing = value }
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Backend.sharingKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Backend.sharingKey)
        }
    }

    /// Reconciles the sharing indicator with the server after launch or sign-in.
    private func restoreSharing() async {
        guard let client, let uid = userID else { return }
        if let local = activeSharing {
            let row: SessionRow?
            do { row = try await fetchSession(id: local.sessionID) } catch { return } // offline: keep the local state
            if let row, row.isActive, row.startedBy == uid {
                var u = local; u.endsAt = row.endsAt; setSharing(u)
            } else {
                setSharing(nil)
            }
            return
        }
        let r: PostgrestResponse<Void>? = try? await client.from("cature_sharing_sessions").select()
            .eq("started_by", value: BackendCoding.id(uid)).is("ended_at", value: nil)
            .order("started_at", ascending: false).limit(5).execute()
        guard let r, let rows = try? BackendCoding.many(SessionRow.self, from: r.data) else { return }
        for row in rows where row.isActive {
            if let album = albums.first(where: { $0.id == row.albumID && !$0.isArchived }) {
                setSharing(ActiveSharing(albumID: album.id, albumTitle: album.title, sessionID: row.id, endsAt: row.endsAt))
                return
            }
        }
    }

    // MARK: Upload queue

    struct UploadCounts: Equatable {
        var pending = 0
        var failed = 0
        var lastError: String?
    }

    /// Called for every saved capture. Queues an upload only while a sharing session is on.
    func photoCaptured(_ photo: PhotoRecord) {
        guard isConfigured, isSignedIn, let sharing = activeSharing else { return }
        guard sharing.isValid else { setSharing(nil); return }
        enqueue(photoID: photo.id, albumID: sharing.albumID, sessionID: sharing.sessionID)
    }

    /// The user explicitly chose these photographs for this album.
    func addToAlbum(photoIDs: [UUID], albumID: UUID) {
        for id in photoIDs { enqueue(photoID: id, albumID: albumID, sessionID: nil) }
    }

    private func enqueue(photoID: UUID, albumID: UUID, sessionID: UUID?) {
        if allJobs().contains(where: { $0.photoID == photoID && $0.albumID == albumID && $0.status != "failed" }) { return }
        darkroom.context.insert(UploadJobRecord(photoID: photoID, albumID: albumID, sessionID: sessionID))
        try? darkroom.context.save()
        uploadRevision &+= 1
        kickQueue()
    }

    private func allJobs() -> [UploadJobRecord] {
        (try? darkroom.context.fetch(FetchDescriptor<UploadJobRecord>())) ?? []
    }

    func uploadCounts(albumID: UUID) -> UploadCounts {
        var c = UploadCounts()
        for job in allJobs() where job.albumID == albumID {
            if job.status == "failed" { c.failed += 1; c.lastError = job.lastError ?? c.lastError }
            else if job.status != "done" { c.pending += 1 }
        }
        return c
    }

    var totalPendingUploads: Int { allJobs().filter { $0.status == "pending" || $0.status == "uploading" }.count }

    /// Retrying is an explicit choice, so the photographs are sent as ordinary additions to the album.
    func retryFailedUploads(albumID: UUID) {
        for job in allJobs() where job.albumID == albumID && job.status == "failed" {
            job.status = "pending"; job.attempts = 0; job.lastError = nil; job.sessionID = nil
            retryAfter[job.id] = nil
        }
        try? darkroom.context.save()
        uploadRevision &+= 1
        kickQueue()
    }

    func discardUploads(albumID: UUID, onlyFailed: Bool = true) {
        for job in allJobs() where job.albumID == albumID && (!onlyFailed || job.status == "failed") {
            darkroom.context.delete(job)
        }
        try? darkroom.context.save()
        uploadRevision &+= 1
    }

    func kickQueue() {
        guard queueTask == nil, isConfigured, isSignedIn, isOnline else { return }
        queueTask = Task { [weak self] in
            await self?.runQueue()
            self?.queueTask = nil
        }
    }

    private func runQueue() async {
        while !Task.isCancelled, isSignedIn, isOnline {
            let now = Date()
            let waiting = allJobs().filter { $0.status == "pending" || $0.status == "uploading" }.sorted { $0.createdAt < $1.createdAt }
            guard let job = waiting.first(where: { (retryAfter[$0.id] ?? .distantPast) <= now && isReady($0) }) else { return }
            await process(job)
        }
    }

    /// Film-roll frames wait until they are developed; missing photos are "ready" so the job gets cleaned up.
    private func isReady(_ job: UploadJobRecord) -> Bool {
        guard let photo = darkroom.photo(id: job.photoID) else { return true }
        return photo.isDeveloped()
    }

    private enum UploadRefusal: Error { case sessionEnded, notAllowed, albumGone }

    private struct RenderedUpload: @unchecked Sendable {
        var image: Data
        var thumbnail: Data?
        var width: Int
        var height: Int
    }

    private struct PhotoInsert: Encodable {
        var id: String
        var album_id: String
        var session_id: String?
        var uploader_id: String
        var storage_path: String
        var thumb_path: String?
        var width: Int
        var height: Int
        var byte_size: Int
        var captured_at: String
        var profile_name: String
        var capture_format: String
    }

    private struct MetadataInsert: Encodable {
        var photo_id: String
        var iso: Double?
        var shutter_seconds: Double?
        var aperture: Double?
        var focal_length: Double?
        var lens: String?
        var processing_mode: String?
        var white_balance_kelvin: Double?
    }

    private func process(_ job: UploadJobRecord) async {
        let context = darkroom.context
        guard let client, let uid = userID else { return }
        guard let photo = darkroom.photo(id: job.photoID) else {
            context.delete(job); try? context.save(); uploadRevision &+= 1
            return
        }
        let jobID = job.id, albumID = job.albumID, sessionID = job.sessionID, remoteID = job.remotePhotoID
        job.status = "uploading"
        job.attempts += 1
        try? context.save()
        uploadingPhotoID = photo.id
        uploadRevision &+= 1

        let snap = darkroom.snapshot(photo)
        let base = "\(BackendCoding.id(albumID))/\(BackendCoding.id(uid))/\(BackendCoding.id(remoteID))"
        let imagePath = base + ".jpg", thumbPath = base + "_thumb.jpg"
        var meta = MetadataInsert(photo_id: BackendCoding.id(remoteID))
        meta.iso = photo.iso; meta.shutter_seconds = photo.shutterSeconds; meta.aperture = photo.aperture
        meta.focal_length = photo.focalLength; meta.lens = photo.lensName.map { String($0.prefix(80)) }
        meta.processing_mode = photo.captureModeRaw; meta.white_balance_kelvin = photo.whiteBalanceKelvin
        let profileName = String(photo.profileName.prefix(60)), format = photo.captureFormat.badge
        var uploaded: [String] = []

        do {
            if let sessionID {
                // Don't even send the picture if the session it was taken in is over.
                guard let session = try await fetchSession(id: sessionID), session.isActive else { throw UploadRefusal.sessionEnded }
            }
            // Render a share-sized sRGB JPEG off the main thread. The original (RAW) never leaves the device,
            // and no location or other EXIF is written into the shared file.
            let rendered = try await Task.detached(priority: .utility) { () throws -> RenderedUpload in
                let result = try DevelopEngine.shared.develop(snap.source.source, profile: snap.profile, edits: snap.edits,
                                                              seedID: snap.id.uuidString, capturedAt: snap.capturedAt,
                                                              maxLongEdge: 3000, colorSpace: .sRGB)
                let data = try DevelopEngine.shared.encode(result.image, format: .jpeg, quality: 0.88)
                let thumb = DevelopEngine.shared.thumbnailData(result.image, longEdge: 480)
                return RenderedUpload(image: data, thumbnail: thumb, width: result.image.width, height: result.image.height)
            }.value

            let bucket = client.storage.from(Backend.sharedBucket)
            let options = FileOptions(cacheControl: "31536000", contentType: "image/jpeg", upsert: false)
            do { _ = try await bucket.upload(imagePath, data: rendered.image, options: options) }
            catch let e as StorageError where BackendErrorText.isDuplicate(e) {}
            uploaded.append(imagePath)
            var storedThumb: String?
            if let thumb = rendered.thumbnail {
                do { _ = try await bucket.upload(thumbPath, data: thumb, options: options); storedThumb = thumbPath }
                catch let e as StorageError where BackendErrorText.isDuplicate(e) { storedThumb = thumbPath }
                uploaded.append(thumbPath)
            }

            let row = PhotoInsert(id: BackendCoding.id(remoteID), album_id: BackendCoding.id(albumID), session_id: sessionID.map { BackendCoding.id($0) },
                                  uploader_id: BackendCoding.id(uid), storage_path: imagePath, thumb_path: storedThumb,
                                  width: rendered.width, height: rendered.height, byte_size: rendered.image.count,
                                  captured_at: BackendCoding.string(from: snap.capturedAt), profile_name: profileName, capture_format: format)
            do {
                let _: PostgrestResponse<Void> = try await client.from("cature_shared_photos").insert(row, returning: .minimal).execute()
            } catch let e as PostgrestError where e.code == "23505" {
                // Already recorded by an earlier attempt.
            }
            let _: PostgrestResponse<Void>? = try? await client.from("cature_photo_metadata").insert(meta, returning: .minimal).execute()

            if let live = darkroom.photo(id: snap.id) {
                var ids = live.sharedAlbumIDs.split(separator: "|").map(String.init)
                let key = BackendCoding.id(albumID)
                if !ids.contains(key) { ids.append(key); live.sharedAlbumIDs = ids.joined(separator: "|") }
            }
            if let j = jobRecord(id: jobID) { context.delete(j) }
            retryAfter[jobID] = nil
        } catch {
            let failure = classify(error, hadSession: sessionID != nil)
            if failure.permanent, !uploaded.isEmpty {
                _ = try? await client.storage.from(Backend.sharedBucket).remove(paths: uploaded)
            }
            if let j = jobRecord(id: jobID) {
                j.lastError = String(failure.message.prefix(300))
                if failure.permanent || j.attempts >= maxAttempts {
                    j.status = "failed"
                } else {
                    j.status = "pending"
                    retryAfter[jobID] = Date().addingTimeInterval(min(600, 5 * pow(2, Double(j.attempts))))
                }
            }
        }
        uploadingPhotoID = nil
        try? context.save()
        uploadRevision &+= 1
    }

    private func jobRecord(id: UUID) -> UploadJobRecord? { allJobs().first { $0.id == id } }

    private func classify(_ error: Error, hadSession: Bool) -> (permanent: Bool, message: String) {
        if let refusal = error as? UploadRefusal {
            switch refusal {
            case .sessionEnded: return (true, "The sharing session ended before this photograph could be uploaded.")
            case .notAllowed: return (true, "You can no longer add photographs to this album.")
            case .albumGone: return (true, "This album no longer exists.")
            }
        }
        if let e = error as? PostgrestError {
            if e.code == "42501" {
                return (true, hadSession ? "The sharing session ended before this photograph could be uploaded."
                                         : "You can no longer add photographs to this album.")
            }
            if e.code == "23503" { return (true, "This album no longer exists.") }
            if let c = e.code, c.hasPrefix("22") || c.hasPrefix("23") { return (true, BackendErrorText.describe(e)) }
        }
        if let e = error as? StorageError {
            let text = (e.message + " " + (e.error ?? "")).lowercased()
            if e.statusCode == "403" || e.statusCode == "401" || text.contains("row-level security") || text.contains("unauthorized") {
                return (true, "You can no longer add photographs to this album.")
            }
            if e.statusCode == "413" || text.contains("too large") || text.contains("mime") {
                return (true, "The server refused this file: \(e.message)")
            }
        }
        if error is DevelopError || error is DarkroomError { return (true, error.localizedDescription) }
        if error is AuthError { return (false, "Sign in again to finish uploading.") }
        return (!BackendErrorText.isTransient(error), BackendErrorText.describe(error))
    }

    // MARK: Realtime

    /// A live subscription to one album's changes. Keep it alive while the album is on screen.
    final class AlbumFeed {
        let channel: RealtimeChannelV2
        var tokens: [RealtimeSubscription]
        init(channel: RealtimeChannelV2, tokens: [RealtimeSubscription]) { self.channel = channel; self.tokens = tokens }
    }

    func openFeed(albumID: UUID, onChange: @escaping @Sendable () -> Void) async -> AlbumFeed? {
        guard let client, isSignedIn else { return nil }
        let id = BackendCoding.id(albumID)
        let channel = client.channel("cature-album-\(id)-\(UUID().uuidString.prefix(8))")
        var tokens: [RealtimeSubscription] = []
        for table in ["cature_shared_photos", "cature_album_members", "cature_sharing_sessions"] {
            tokens.append(channel.onPostgresChange(AnyAction.self, schema: "public", table: table, filter: .eq("album_id", value: id)) { _ in onChange() })
        }
        tokens.append(channel.onPostgresChange(AnyAction.self, schema: "public", table: "cature_albums", filter: .eq("id", value: id)) { _ in onChange() })
        do { try await channel.subscribeWithError() } catch {
            await client.removeChannel(channel)
            return nil
        }
        return AlbumFeed(channel: channel, tokens: tokens)
    }

    func closeFeed(_ feed: AlbumFeed) async {
        for t in feed.tokens { t.cancel() }
        feed.tokens = []
        if let client { await client.removeChannel(feed.channel) }
    }
}
