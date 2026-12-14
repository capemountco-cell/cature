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
    @Published private(set) var avatarPath: String?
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
    static let coversBucket = "cature-covers"
    static let avatarsBucket = "cature-avatars"
    private let endpoint: (url: URL, key: String)?
    private let uploader = BackgroundUploader.shared
    private var queueDirty = false
    private var reconciling = false
    private var preparingJobID: UUID?
    private var startedAt: [UUID: Date] = [:]
    private let maxInFlight = 4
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
        endpoint = Backend.configuration()
        client = endpoint.map { SupabaseClient(supabaseURL: $0.url, supabaseKey: $0.key) }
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
        // Background transfers report here; `drain` lets the album rows be written before the
        // system is told that a background wake-up has been dealt with.
        uploader.activate()
        uploader.onEvent = { [weak self] in Task { @MainActor in self?.kickQueue() } }
        uploader.drain = { [weak self] in await self?.reconcileUploads() }
    }

    private static func configuration() -> (url: URL, key: String)? {
        func value(_ key: String) -> String? {
            guard let s = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.contains("$(") ? nil : t
        }
        guard let urlText = value("SupabaseURL"), let key = value("SupabasePublishableKey"),
              let url = URL(string: urlText), url.scheme == "https", url.host != nil else { return nil }
        return (url, key)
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
        avatarPath = nil
        albums = []
        memberCounts = [:]
        setSharing(nil)
        queueTask?.cancel(); queueTask = nil
        // Nothing is sent for an account that is no longer signed in on this device.
        // The jobs stay queued and are rendered again after the next sign-in.
        uploader.removeAll()
        startedAt = [:]
        for job in allJobs() where job.status == "uploading" { job.status = "pending" }
        try? darkroom.context.save()
        uploadRevision &+= 1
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

    /// Marks accounts that Cature itself created, so deleting the account can also remove the sign-in.
    /// It is only applied when the address has no account yet.
    private static let newAccountMetadata: [String: AnyJSON] = ["created_in": .string("cature")]

    /// Starts shared albums on this iPhone without an email address: registers the device's private
    /// identity (see `DeviceIdentity`) once, signs in with it, and saves the name friends will see.
    func startSharing(name: String) async throws {
        let c = try requireClient()
        let identity = try DeviceIdentity.loadOrCreate()
        struct Body: Encodable { let device_id: String; let secret: String }
        do {
            _ = try await c.functions.invoke("cature-device", options: FunctionInvokeOptions(
                body: Body(device_id: identity.id.uuidString.lowercased(), secret: identity.secret))) { data, _ in data }
        } catch let FunctionsError.httpError(code, _) where code == 404 {
            throw BackendError.message("Sharing without email isn't switched on for this server yet.")
        }
        _ = try await c.auth.signIn(email: identity.email, password: identity.secret)
        try await ensureProfile(name: name)
    }

    /// True when the signed-in account is this iPhone's own identity rather than an email account.
    var isDeviceAccount: Bool { DeviceIdentity.isDeviceAddress(userEmail) }

    /// Emails a 6-digit sign-in code (creates the account if it doesn't exist).
    func sendCode(email: String) async throws {
        try await requireClient().auth.signInWithOTP(email: email, shouldCreateUser: true, data: Backend.newAccountMetadata)
    }

    func verify(email: String, code: String, type: EmailOTPType = .email) async throws {
        _ = try await requireClient().auth.verifyOTP(email: email, token: code, type: type)
    }

    func signIn(email: String, password: String) async throws {
        _ = try await requireClient().auth.signIn(email: email, password: password)
    }

    /// Returns true when the address still has to be confirmed with the emailed code.
    func signUp(email: String, password: String) async throws -> Bool {
        let response = try await requireClient().auth.signUp(email: email, password: password, data: Backend.newAccountMetadata)
        if case .session = response { return false }
        return true
    }

    func signOut() async {
        if let client { try? await client.auth.signOut(scope: .local) }
        clearAccountState()
    }

    /// Deletes all of the user's Cature data on the server, then signs out on this device.
    /// Returns true when the sign-in identity itself was deleted too (accounts that Cature created).
    @discardableResult
    func deleteAccount() async throws -> Bool {
        _ = try requireUser()
        struct Body: Encodable { let action = "delete"; let confirm = "DELETE" }
        struct Reply: Decodable { let auth_user_deleted: Bool? }
        let data = try await invoke("cature-account", body: Body())
        let identityDeleted = (try? JSONDecoder().decode(Reply.self, from: data))?.auth_user_deleted ?? false
        if identityDeleted && isDeviceAccount { DeviceIdentity.remove() }
        uploader.removeAll()
        for job in allJobs() { darkroom.context.delete(job) }
        try? darkroom.context.save()
        uploadRevision &+= 1
        await signOut()
        return identityDeleted
    }

    @discardableResult
    func ensureProfile(name: String?) async throws -> ProfileRow {
        var params: [String: String] = [:]
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { params["display_name"] = String(trimmed.prefix(40)) }
        let row = try BackendCoding.one(ProfileRow.self, from: try await rpc("cature_ensure_profile", params))
        displayName = row.displayName
        avatarPath = row.avatarPath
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

    func download(path: String, bucket: String = Backend.sharedBucket) async throws -> Data {
        try await requireClient().storage.from(bucket).download(path: path)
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

    /// Joins the album an invitation points to, with the 6-digit PIN shown beside its QR code.
    /// The token and PIN are checked locally before they are sent.
    func redeemInvite(token: String, pin: String) async throws -> (albumID: UUID, title: String) {
        _ = try requireUser()
        guard InviteLink.isValid(token: token) else { throw BackendError.invalidInvitation }
        guard InvitePIN.isValid(pin) else { throw BackendError.wrongPIN(attemptsLeft: nil) }
        struct Body: Encodable { let action = "redeem"; let token: String; let pin: String }
        struct Reply: Decodable { let album_id: UUID; let title: String }
        struct Refusal: Decodable { let error: String; let attempts_left: Int? }
        do {
            let data = try await invoke("cature-invite", body: Body(token: token, pin: pin))
            let reply = try BackendCoding.decoder.decode(Reply.self, from: data)
            await refreshAlbums()
            return (reply.album_id, reply.title)
        } catch let FunctionsError.httpError(code, data) where code == 404 || code == 403 || code == 400 {
            let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
            switch refusal?.error {
            case "wrong_pin", "pin_required": throw BackendError.wrongPIN(attemptsLeft: refusal?.attempts_left)
            default: throw BackendError.invalidInvitation
            }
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
                throw BackendError.message("Silver needs your location once to work out when the sun rises. Allow location access, or choose another duration.")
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
            uploader.remove(jobID: job.id)
            job.status = "pending"; job.attempts = 0; job.lastError = nil; job.sessionID = nil
            retryAfter[job.id] = nil
        }
        try? darkroom.context.save()
        uploadRevision &+= 1
        kickQueue()
    }

    func discardUploads(albumID: UUID, onlyFailed: Bool = true) {
        for job in allJobs() where job.albumID == albumID && (!onlyFailed || job.status == "failed") {
            uploader.remove(jobID: job.id)
            darkroom.context.delete(job)
        }
        try? darkroom.context.save()
        uploadRevision &+= 1
    }

    /// Moves the queue along. Safe to call at any time; a call made while the queue is already
    /// running makes it take one more pass when it finishes.
    func kickQueue() {
        guard isConfigured, isSignedIn else { return }
        if queueTask != nil { queueDirty = true; return }
        queueTask = Task { [weak self] in
            repeat {
                self?.queueDirty = false
                await self?.runQueue()
            } while self?.queueDirty == true && !Task.isCancelled
            self?.queueTask = nil
        }
    }

    private func runQueue() async {
        await reconcileUploads()
        while !Task.isCancelled, isSignedIn, isOnline {
            let jobs = allJobs()
            guard jobs.filter({ $0.status == "uploading" }).count < maxInFlight else { return }
            let now = Date()
            let waiting = jobs.filter { $0.status == "pending" }.sorted { $0.createdAt < $1.createdAt }
            guard let job = waiting.first(where: { (retryAfter[$0.id] ?? .distantPast) <= now && isReady($0) }) else { return }
            await prepare(job)
        }
    }

    /// Film-roll frames wait until they are developed; missing photos are "ready" so the job gets cleaned up.
    private func isReady(_ job: UploadJobRecord) -> Bool {
        guard let photo = darkroom.photo(id: job.photoID) else { return true }
        return photo.isDeveloped()
    }

    private enum UploadRefusal: Error { case sessionEnded, notAllowed, albumGone }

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

    private struct RenderedSize: Sendable {
        var width: Int
        var height: Int
        var byteSize: Int
        var hasThumbnail: Bool
    }

    private func backoff(_ attempts: Int) -> Date {
        Date().addingTimeInterval(min(600, 5 * pow(2, Double(attempts))))
    }

    /// Stage 1: check the session, render the share-sized JPEG into the outbox and hand the files to
    /// the background session. The transfer then continues even if Cature is suspended.
    private func prepare(_ job: UploadJobRecord) async {
        let context = darkroom.context
        guard let client, let endpoint, let uid = userID else { return }
        let jobID = job.id, photoID = job.photoID, albumID = job.albumID, sessionID = job.sessionID, remoteID = job.remotePhotoID
        preparingJobID = jobID
        defer { preparingJobID = nil }
        job.status = "uploading"
        job.attempts += 1
        try? context.save()
        uploadingPhotoID = photoID
        uploadRevision &+= 1

        do {
            if let sessionID {
                // Don't even send the picture if the session it was taken in is over.
                guard let session = try await fetchSession(id: sessionID), session.isActive else { throw UploadRefusal.sessionEnded }
            }
            var manifest: UploadManifest
            if let saved = uploader.manifest(jobID: jobID), saved.userID == uid, saved.sessionID == sessionID, uploader.hasFiles(for: saved) {
                manifest = saved   // rendered by an earlier attempt: only the missing parts are sent again
            } else {
                guard let photo = darkroom.photo(id: photoID) else {
                    uploader.remove(jobID: jobID)
                    if let j = jobRecord(id: jobID) { context.delete(j) }
                    uploadingPhotoID = nil
                    try? context.save(); uploadRevision &+= 1
                    return
                }
                let snap = darkroom.snapshot(photo)
                let imageURL = uploader.fileURL(jobID: jobID, part: .image), thumbURL = uploader.fileURL(jobID: jobID, part: .thumb)
                // Render a share-sized sRGB JPEG off the main thread. The original (RAW) never leaves the device,
                // and no location or other EXIF is written into the shared file.
                let size = try await Task.detached(priority: .utility) { () throws -> RenderedSize in
                    let result = try DevelopEngine.shared.develop(snap.source.source, profile: snap.profile, edits: snap.edits,
                                                                  seedID: snap.id.uuidString, capturedAt: snap.capturedAt,
                                                                  maxLongEdge: 3000, colorSpace: .sRGB)
                    let data = try DevelopEngine.shared.encode(result.image, format: .jpeg, quality: 0.88)
                    try data.write(to: imageURL, options: .atomic)
                    var hasThumb = false
                    if let thumb = DevelopEngine.shared.thumbnailData(result.image, longEdge: 480) {
                        try thumb.write(to: thumbURL, options: .atomic)
                        hasThumb = true
                    }
                    return RenderedSize(width: result.image.width, height: result.image.height, byteSize: data.count, hasThumbnail: hasThumb)
                }.value
                let base = "\(BackendCoding.id(albumID))/\(BackendCoding.id(uid))/\(BackendCoding.id(remoteID))"
                manifest = UploadManifest(jobID: jobID, photoID: photoID, albumID: albumID, sessionID: sessionID, remoteID: remoteID, userID: uid,
                                          imagePath: base + ".jpg", thumbPath: size.hasThumbnail ? base + "_thumb.jpg" : nil,
                                          width: size.width, height: size.height, byteSize: size.byteSize, capturedAt: snap.capturedAt,
                                          profileName: String(photo.profileName.prefix(60)), captureFormat: photo.captureFormat.badge)
                manifest.thumb = size.hasThumbnail ? .waiting : nil
                manifest.iso = photo.iso; manifest.shutterSeconds = photo.shutterSeconds; manifest.aperture = photo.aperture
                manifest.focalLength = photo.focalLength; manifest.lens = photo.lensName.map { String($0.prefix(80)) }
                manifest.processingMode = photo.captureModeRaw; manifest.whiteBalanceKelvin = photo.whiteBalanceKelvin
            }

            // The request is made as the signed-in user; `session` refreshes the token when it is about to expire.
            let token = try await client.auth.session.accessToken
            var parts: [UploadManifest.Part] = []
            if manifest.image != .done { manifest.image = .sending; parts.append(.image) }
            if let t = manifest.thumb, t != .done { manifest.thumb = .sending; parts.append(.thumb) }
            manifest.lastStatus = nil; manifest.lastMessage = nil
            uploader.save(manifest)
            if parts.isEmpty {
                await finalize(manifest, client: client)
            } else {
                startedAt[jobID] = Date()
                let objectBase = endpoint.url.appendingPathComponent("storage/v1/object/\(Backend.sharedBucket)")
                uploader.start(manifest, parts: parts, objectBase: objectBase, apiKey: endpoint.key, accessToken: token)
            }
        } catch {
            let failure = classify(error, hadSession: sessionID != nil)
            if let j = jobRecord(id: jobID) {
                j.lastError = String(failure.message.prefix(300))
                if failure.permanent || j.attempts >= maxAttempts {
                    j.status = "failed"
                    uploader.remove(jobID: jobID)
                } else {
                    j.status = "pending"
                    retryAfter[jobID] = backoff(j.attempts)
                }
            }
        }
        uploadingPhotoID = nil
        try? context.save()
        uploadRevision &+= 1
    }

    /// Stage 2: look at what the background session has finished (including while the app was not
    /// running) and act on it: record uploaded photographs in their album, retry or fail the rest.
    func reconcileUploads() async {
        guard !reconciling, let client, isSignedIn, isOnline, let uid = userID else { return }
        reconciling = true
        defer { reconciling = false }
        let context = darkroom.context
        let listed = uploader.allManifests()
        let live = await uploader.activeJobIDs()
        let now = Date()
        var known = Set<UUID>()
        for stale in listed {
            known.insert(stale.jobID)
            // Read it again: a transfer may have finished while the list of live transfers was fetched.
            guard var m = uploader.manifest(jobID: stale.jobID) else { continue }
            guard let job = jobRecord(id: m.jobID) else { uploader.remove(jobID: m.jobID); continue }
            if m.userID != uid {
                uploader.remove(jobID: m.jobID)
                job.status = "pending"
                continue
            }
            if m.jobID == preparingJobID || (retryAfter[m.jobID] ?? .distantPast) > now { continue }
            if m.isUploaded {
                await finalize(m, client: client)
            } else if m.isSending && live.contains(m.jobID) {
                continue
            } else if m.hasFailure {
                await handleFailure(m, client: client)
            } else if m.isSending {
                // Marked as sending but the system has no such transfer (it was lost): queue it again.
                if let started = startedAt[m.jobID], now.timeIntervalSince(started) < 30 { continue }
                if m.image == .sending { m.image = .waiting }
                if m.thumb == .sending { m.thumb = .waiting }
                uploader.save(m)
                job.status = "pending"
            } else if job.status == "uploading" {
                job.status = "pending"
            }
        }
        // Jobs marked as uploading with nothing behind them: the app was closed while rendering.
        for job in allJobs() where job.status == "uploading" && !known.contains(job.id) && job.id != preparingJobID {
            job.status = "pending"
        }
        try? context.save()
        uploadRevision &+= 1
    }

    private func handleFailure(_ manifest: UploadManifest, client: SupabaseClient) async {
        var m = manifest
        guard let job = jobRecord(id: m.jobID) else { uploader.remove(jobID: m.jobID); return }
        let status = m.lastStatus ?? 0
        let text = (m.lastMessage ?? "").lowercased()
        let refusedByPolicy = text.contains("row-level security") || text.contains("violates")
        let authTrouble = (status == 401 || status == 403 || text.contains("jwt")) && !refusedByPolicy
        if m.image == .failed { m.image = .waiting }
        if m.thumb == .failed { m.thumb = .waiting }

        if authTrouble && m.authRetries < 2 {
            // Most likely the access token expired while the transfer was waiting. Refresh and send again.
            m.authRetries += 1
            uploader.save(m)
            job.status = "pending"
            do {
                _ = try await client.auth.refreshSession()
                retryAfter[m.jobID] = nil
            } catch {
                job.lastError = "Sign in again to finish uploading."
                retryAfter[m.jobID] = Date().addingTimeInterval(60)
            }
            return
        }

        var permanent = false
        var message = m.lastMessage ?? "The upload failed."
        if refusedByPolicy || status == 401 || status == 403 {
            permanent = true
            message = "You can no longer add photographs to this album."
        } else if status == 413 || text.contains("too large") || text.contains("mime") {
            permanent = true
            message = "The server refused this file: \(m.lastMessage ?? "it is too large")"
        } else if (400..<500).contains(status), status != 408, status != 429 {
            permanent = true
        }
        if permanent || job.attempts >= maxAttempts {
            await fail(m, job: job, message: message, client: client)
        } else {
            uploader.save(m)
            job.status = "pending"
            job.lastError = String(message.prefix(300))
            retryAfter[m.jobID] = backoff(job.attempts)
        }
    }

    /// Gives up on a job: anything already uploaded for it is removed again.
    private func fail(_ m: UploadManifest, job: UploadJobRecord, message: String, client: SupabaseClient) async {
        let uploaded = m.uploadedPaths
        if !uploaded.isEmpty { _ = try? await client.storage.from(Backend.sharedBucket).remove(paths: uploaded) }
        uploader.remove(jobID: m.jobID)
        startedAt[m.jobID] = nil
        job.status = "failed"
        job.lastError = String(message.prefix(300))
    }

    /// Stage 3: both files are on the server, so record the photograph in the album. The session id
    /// goes with it, so the server refuses the row if the sharing session is no longer active.
    private func finalize(_ m: UploadManifest, client: SupabaseClient) async {
        let context = darkroom.context
        guard let job = jobRecord(id: m.jobID) else { uploader.remove(jobID: m.jobID); return }
        let row = PhotoInsert(id: BackendCoding.id(m.remoteID), album_id: BackendCoding.id(m.albumID), session_id: m.sessionID.map { BackendCoding.id($0) },
                              uploader_id: BackendCoding.id(m.userID), storage_path: m.imagePath, thumb_path: m.thumbPath,
                              width: m.width, height: m.height, byte_size: m.byteSize,
                              captured_at: BackendCoding.string(from: m.capturedAt), profile_name: m.profileName, capture_format: m.captureFormat)
        let meta = MetadataInsert(photo_id: BackendCoding.id(m.remoteID), iso: m.iso, shutter_seconds: m.shutterSeconds, aperture: m.aperture,
                                  focal_length: m.focalLength, lens: m.lens, processing_mode: m.processingMode,
                                  white_balance_kelvin: m.whiteBalanceKelvin)
        do {
            do {
                let _: PostgrestResponse<Void> = try await client.from("cature_shared_photos").insert(row, returning: .minimal).execute()
            } catch let e as PostgrestError where e.code == "23505" {
                // Already recorded by an earlier attempt.
            }
            let _: PostgrestResponse<Void>? = try? await client.from("cature_photo_metadata").insert(meta, returning: .minimal).execute()

            if let live = darkroom.photo(id: m.photoID) {
                var ids = live.sharedAlbumIDs.split(separator: "|").map(String.init)
                let key = BackendCoding.id(m.albumID)
                if !ids.contains(key) { ids.append(key); live.sharedAlbumIDs = ids.joined(separator: "|") }
            }
            context.delete(job)
            uploader.remove(jobID: m.jobID)
            retryAfter[m.jobID] = nil
            startedAt[m.jobID] = nil
        } catch {
            let failure = classify(error, hadSession: m.sessionID != nil)
            job.attempts += 1
            if failure.permanent || job.attempts >= maxAttempts * 2 {
                await fail(m, job: job, message: failure.message, client: client)
            } else {
                // Stays "uploading": the files are already on the server, only the album row is missing.
                job.lastError = String(failure.message.prefix(300))
                retryAfter[m.jobID] = backoff(min(job.attempts, 5))
            }
        }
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

    // MARK: Album covers and avatars

    /// A JPEG no longer than `longEdge` on its long side (optionally cropped to a centred square), drawn at scale 1.
    static func jpeg(from image: UIImage, longEdge: CGFloat, square: Bool, quality: CGFloat = 0.85) -> Data? {
        let source = image.size
        guard source.width > 0, source.height > 0 else { return nil }
        var target: CGSize
        var drawRect: CGRect
        if square {
            let side = min(longEdge, min(source.width, source.height) * image.scale)
            let scale = side / min(source.width, source.height)
            let drawn = CGSize(width: source.width * scale, height: source.height * scale)
            target = CGSize(width: side, height: side)
            drawRect = CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height)
        } else {
            let scale = min(1, longEdge / (max(source.width, source.height) * image.scale)) * image.scale
            target = CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
            drawRect = CGRect(origin: .zero, size: target)
        }
        target = CGSize(width: max(1, target.width.rounded()), height: max(1, target.height.rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: drawRect) }
        return rendered.jpegData(compressionQuality: quality)
    }

    static func coverPath(albumID: UUID) -> String { "\(BackendCoding.id(albumID))/cover.jpg" }

    /// Sets the album's cover (owner only). The picture is re-encoded, so it carries no location or other metadata.
    func setCover(albumID: UUID, image: UIImage) async throws {
        let c = try requireClient()
        _ = try requireUser()
        guard let data = Backend.jpeg(from: image, longEdge: 1400, square: false) else {
            throw BackendError.message("That picture couldn't be prepared.")
        }
        let path = Backend.coverPath(albumID: albumID)
        _ = try await c.storage.from(Backend.coversBucket)
            .upload(path, data: data, options: FileOptions(cacheControl: "3600", contentType: "image/jpeg", upsert: true))
        let _: PostgrestResponse<Void> = try await c.from("cature_albums").update(["cover_path": path], returning: .minimal)
            .eq("id", value: BackendCoding.id(albumID)).execute()
        await refreshAlbums()
    }

    /// Uses a photograph that is already in the album as its cover.
    func setCover(albumID: UUID, from photo: SharedPhotoRow) async throws {
        let data = try await download(path: photo.storagePath)
        guard let image = UIImage(data: data) else { throw BackendError.message("That photograph couldn't be read.") }
        try await setCover(albumID: albumID, image: image)
    }

    /// Uses a developed photograph from the library as the album's cover.
    func setCover(albumID: UUID, fromLibrary photo: PhotoRecord) async throws {
        guard let image = UIImage(contentsOfFile: darkroom.previewURL(photo).path) else {
            throw BackendError.message("That photograph hasn't been developed yet.")
        }
        try await setCover(albumID: albumID, image: image)
    }

    func removeCover(albumID: UUID) async throws {
        let c = try requireClient()
        let cleared: [String: String?] = ["cover_path": nil]
        let _: PostgrestResponse<Void> = try await c.from("cature_albums").update(NullableStringArgs(values: cleared), returning: .minimal)
            .eq("id", value: BackendCoding.id(albumID)).execute()
        _ = try? await c.storage.from(Backend.coversBucket).remove(paths: [Backend.coverPath(albumID: albumID)])
        await refreshAlbums()
    }

    /// Sets the picture people you share an album with see next to your name.
    func setAvatar(_ image: UIImage) async throws {
        let c = try requireClient()
        let uid = try requireUser()
        guard let data = Backend.jpeg(from: image, longEdge: 512, square: true) else {
            throw BackendError.message("That picture couldn't be prepared.")
        }
        let old = avatarPath
        // A new name each time, so everyone's cached copy is replaced.
        let path = "\(BackendCoding.id(uid))/avatar-\(UUID().uuidString.prefix(8).lowercased()).jpg"
        _ = try await c.storage.from(Backend.avatarsBucket)
            .upload(path, data: data, options: FileOptions(cacheControl: "31536000", contentType: "image/jpeg", upsert: false))
        let _: PostgrestResponse<Void> = try await c.from("cature_profiles").update(["avatar_path": path], returning: .minimal)
            .eq("id", value: BackendCoding.id(uid)).execute()
        avatarPath = path
        if let old, old != path { _ = try? await c.storage.from(Backend.avatarsBucket).remove(paths: [old]) }
    }

    func removeAvatar() async throws {
        let c = try requireClient()
        let uid = try requireUser()
        let old = avatarPath
        let cleared: [String: String?] = ["avatar_path": nil]
        let _: PostgrestResponse<Void> = try await c.from("cature_profiles").update(NullableStringArgs(values: cleared), returning: .minimal)
            .eq("id", value: BackendCoding.id(uid)).execute()
        avatarPath = nil
        if let old { _ = try? await c.storage.from(Backend.avatarsBucket).remove(paths: [old]) }
    }

    // MARK: Recipe links

    private struct RecipeInsert: Encodable {
        var id: String
        var owner_id: String
        var name: String
        var base_profile_id: String
        var current_version: Int
    }

    private struct RecipeUpdate: Encodable {
        var name: String
        var base_profile_id: String
        var current_version: Int
    }

    private struct RecipeVersionInsert: Encodable {
        var recipe_id: String
        var version: Int
        var schema_version: Int
        var engine_version: Int
        var payload: AnyJSON
    }

    private static func remoteRecipeKey(_ id: UUID) -> String { "cature.recipeRemote.\(id.uuidString)" }

    /// The id this recipe is stored under in the user's account. It is never the local id: imported
    /// and bundled recipes share their local ids with other people.
    private func remoteRecipeID(for recipe: Recipe, record: RecipeRecord?, renew: Bool) -> UUID {
        let key = Backend.remoteRecipeKey(recipe.id)
        if !renew {
            if let id = record?.remoteID { return id }
            if record == nil, let text = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: text) { return id }
        }
        let fresh = UUID()
        if let record {
            record.remoteID = fresh
            try? darkroom.context.save()
        } else {
            UserDefaults.standard.set(fresh.uuidString, forKey: key)
        }
        return fresh
    }

    /// Publishes the recipe to the signed-in user's account and returns a short `cature://recipe?c=…` link.
    /// Anyone signed in to Cature who has the link can import the recipe; nothing else about the account is exposed.
    func shareLink(for recipe: Recipe, record: RecipeRecord?) async throws -> URL {
        do {
            return try await publish(recipe, record: record, renew: false)
        } catch let e as PostgrestError where e.code == "23505" || e.code == "42501" {
            // The stored id belongs to another account that used this device: publish under a new one.
            return try await publish(recipe, record: record, renew: true)
        }
    }

    private func publish(_ recipe: Recipe, record: RecipeRecord?, renew: Bool) async throws -> URL {
        let c = try requireClient()
        let uid = try requireUser()
        let remote = BackendCoding.id(remoteRecipeID(for: recipe, record: record, renew: renew))
        let payload = try JSONDecoder().decode(AnyJSON.self, from: try RecipeCodec.encode(recipe))
        let trimmed = recipe.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Recipe" : String(trimmed.prefix(60))
        let base = recipe.baseProfileID.isEmpty ? "custom" : String(recipe.baseProfileID.prefix(80))

        struct Head: Decodable { let current_version: Int }
        struct Stored: Decodable { let payload: AnyJSON }
        let head: PostgrestResponse<Void> = try await c.from("cature_recipes").select("current_version").eq("id", value: remote).execute()
        func version(_ number: Int) -> RecipeVersionInsert {
            RecipeVersionInsert(recipe_id: remote, version: number, schema_version: max(1, recipe.schemaVersion),
                                engine_version: max(1, recipe.engineVersion), payload: payload)
        }
        if let existing = try BackendCoding.many(Head.self, from: head.data).first {
            let stored: PostgrestResponse<Void> = try await c.from("cature_recipe_versions").select("payload")
                .eq("recipe_id", value: remote).eq("version", value: existing.current_version).execute()
            let current = (try? BackendCoding.many(Stored.self, from: stored.data))?.first?.payload
            if current != payload {
                // The recipe changed since it was last shared: the link now points at the new version.
                let next = existing.current_version + 1
                let _: PostgrestResponse<Void> = try await c.from("cature_recipe_versions").insert(version(next), returning: .minimal).execute()
                let _: PostgrestResponse<Void> = try await c.from("cature_recipes")
                    .update(RecipeUpdate(name: name, base_profile_id: base, current_version: next), returning: .minimal)
                    .eq("id", value: remote).execute()
            }
        } else {
            let row = RecipeInsert(id: remote, owner_id: BackendCoding.id(uid), name: name, base_profile_id: base, current_version: 1)
            let _: PostgrestResponse<Void> = try await c.from("cature_recipes").insert(row, returning: .minimal).execute()
            let _: PostgrestResponse<Void> = try await c.from("cature_recipe_versions").insert(version(1), returning: .minimal).execute()
        }

        let data = try await rpc("cature_share_recipe", ["recipe": remote])
        guard let code = try? JSONDecoder().decode(String.self, from: data), let url = RecipeShareLink.url(code: code) else {
            throw BackendError.message("The server didn't return a link for this recipe.")
        }
        return url
    }

    /// Fetches a recipe someone shared by link. It becomes a new local object; nothing is saved until the user accepts it.
    func fetchSharedRecipe(code: String) async throws -> Recipe {
        _ = try requireUser()
        guard RecipeShareLink.isValid(code: code) else { throw BackendError.message("That recipe link isn't valid.") }
        let data = try await rpc("cature_get_shared_recipe", ["code": code])
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, text != "null" else {
            throw BackendError.message("That recipe is no longer shared.")
        }
        var recipe = try RecipeCodec.decode(data)
        recipe.id = UUID()
        return recipe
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
