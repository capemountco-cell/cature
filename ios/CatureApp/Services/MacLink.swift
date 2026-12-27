import Foundation
import Network
import Security
import SwiftData
import UIKit
import CatureCore

/// Sends photographs to a paired Mac's Silver folder, so they can be removed from this iPhone.
///
/// Off until the photographer pairs a Mac by scanning the code Silver for Mac shows. After that,
/// whenever Silver is open on the same network as that Mac, new and changed photographs go across:
/// the originals byte for byte as captured, and a developed full-resolution 16-bit TIFF with no
/// compression. Nothing passes through a server. The Mac checks every file's SHA-256 before keeping
/// it; only photographs whose every file the Mac has confirmed can be removed from the iPhone.
@MainActor
final class MacLink: ObservableObject {
    enum Status: Equatable {
        case unpaired
        case idle
        case searching
        case sending(done: Int, total: Int)
        case upToDate
        case notFound
        case failed(String)
    }

    @Published private(set) var pairing: MacSync.Pairing?
    @Published private(set) var status: Status = .unpaired
    @Published private(set) var lastSynced: Date?
    /// What the Mac has confirmed holding: entry → version.
    @Published private(set) var confirmed: [String: String] = [:]
    /// Also send a developed TIFF of each photograph, not only its originals.
    @Published var sendDeveloped: Bool { didSet { defaults.set(sendDeveloped, forKey: "macSync.sendDeveloped"); syncSoon() } }

    private let darkroom: Darkroom
    private let settings: AppSettings
    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "com.cature.mac-sync")
    private var browser: NWBrowser?
    private var channel: SyncChannel?
    private var running = false
    private var pendingAcks: Set<String> = []
    private var ackWaiters: [CheckedContinuation<Void, Never>] = []
    private var inventoryWaiter: CheckedContinuation<[String: String]?, Never>?
    private var readyWaiter: CheckedContinuation<Bool, Never>?
    private var debounce: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// When the Mac last told us, over a live connection, what it holds (it checks its files exist).
    private var inventoryAt: Date?

    init(darkroom: Darkroom, settings: AppSettings) {
        self.darkroom = darkroom
        self.settings = settings
        sendDeveloped = defaults.object(forKey: "macSync.sendDeveloped") as? Bool ?? true
        pairing = Self.loadPairing()
        confirmed = Self.loadConfirmed()
        lastSynced = defaults.object(forKey: "macSync.lastSynced") as? Date
        status = pairing == nil ? .unpaired : .idle
    }

    var deviceID: String {
        if let id = defaults.string(forKey: "macSync.deviceID") { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: "macSync.deviceID")
        return id
    }

    // MARK: Pairing

    func pair(_ p: MacSync.Pairing) {
        stop()
        Self.savePairing(p)
        if pairing?.macID != p.macID { confirmed = [:]; Self.saveConfirmed([:]) }
        pairing = p
        status = .idle
        syncSoon(after: 0.5)
    }

    func unpair() {
        stop()
        Self.removePairing()
        pairing = nil
        confirmed = [:]
        Self.saveConfirmed([:])
        status = .unpaired
    }

    // MARK: What is safe on the Mac

    /// The files each developed photograph would be sent as.
    private func entries(for photos: [PhotoRecord]) -> [MacSync.Entry] {
        photos.flatMap { p in
            MacSync.entries(for: MacSync.PhotoFiles(
                id: p.id, capturedAt: p.capturedAt,
                originalExtensions: p.originals.map { ($0 as NSString).pathExtension },
                developedVersion: sendDeveloped ? "\(p.renderVersion)" : nil))
        }
    }

    private func developedPhotos() -> [PhotoRecord] {
        let all = (try? darkroom.context.fetch(FetchDescriptor<PhotoRecord>(sortBy: [SortDescriptor(\.capturedAt)]))) ?? []
        let now = Date()
        return all.filter { $0.isDeveloped(now: now) }
    }

    /// Photographs whose every file the Mac has confirmed, at their current version.
    func photosSafeOnMac() -> [PhotoRecord] {
        guard pairing != nil else { return [] }
        let photos = developedPhotos()
        let safe = MacSync.safeOnMac(entries(for: photos), inventory: confirmed)
        return photos.filter { safe.contains($0.id) }
    }

    /// Photographs not yet on the Mac.
    func photosWaiting() -> Int {
        let photos = developedPhotos()
        let safe = MacSync.safeOnMac(entries(for: photos), inventory: confirmed)
        return photos.filter { !safe.contains($0.id) }.count
    }

    func bytesOnPhone(_ photos: [PhotoRecord]) -> Int64 {
        photos.reduce(0) { sum, p in sum + p.originals.reduce(0) { $0 + darkroom.store.size(of: darkroom.store.originalURL($1)) } }
    }

    enum FreeUpResult: Equatable { case removed(Int), macUnreachable }

    /// Removes photographs from this iPhone, but only after asking the Mac afresh what its folder holds:
    /// a photograph goes only if every one of its files is still there, checked by size and SHA-256 when it
    /// arrived. If the Mac can't be reached right now, nothing is removed.
    func freeUpSpace(_ photos: [PhotoRecord]) async -> FreeUpResult {
        let asked = Date()
        if running { while running { try? await Task.sleep(nanoseconds: 300_000_000) } }
        await sync()
        guard let at = inventoryAt, at >= asked else { return .macUnreachable }
        let safe = Set(photosSafeOnMac().map(\.id))
        let removable = photos.filter { safe.contains($0.id) }
        darkroom.delete(removable)
        return .removed(removable.count)
    }

    // MARK: Sending

    /// Starts a sync shortly (several triggers close together run it once).
    func syncSoon(after seconds: Double = 2) {
        guard pairing != nil else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    func appDidEnterBackground() {
        guard running else { return }
        // Let the file on its way finish; iOS gives a short while.
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Mac folder") { [weak self] in
            self?.stop()
        }
    }

    func stop() {
        debounce?.cancel()
        browser?.cancel(); browser = nil
        channel?.close(nil); channel = nil
        resumeWaiters()
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
        if running { running = false }
        if pairing != nil, case .sending = status { status = .idle }
    }

    func sync() async {
        guard let pairing, !running else { return }
        running = true
        defer {
            running = false
            channel?.close(nil); channel = nil
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
        }
        status = .searching
        guard let endpoint = await find(pairing) else {
            if case .searching = status { status = .notFound }
            return
        }
        let ch = SyncChannel(connection: NWConnection(to: endpoint, using: SyncTLS.parameters(key: pairing.key)), queue: queue)
        channel = ch
        ch.onEvent = { [weak self] event in Task { @MainActor in self?.received(event) } }
        ch.onClose = { [weak self] _ in Task { @MainActor in self?.resumeWaiters() } }
        let ready = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            readyWaiter = c
            ch.onReady = { [weak self] in Task { @MainActor in self?.readyWaiter?.resume(returning: true); self?.readyWaiter = nil } }
            ch.start()
        }
        guard ready else { status = .notFound; return }

        let inventory = await withCheckedContinuation { (c: CheckedContinuation<[String: String]?, Never>) in
            inventoryWaiter = c
            ch.send(.hello(deviceID: deviceID, deviceName: UIDevice.current.name))
        }
        guard let inventory else { status = .failed("The Mac stopped answering."); return }
        confirmed = inventory
        Self.saveConfirmed(inventory)
        inventoryAt = Date()

        let photos = developedPhotos()
        let plan = MacSync.plan(entries(for: photos), inventory: inventory)
        let byID = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        var done = 0
        status = .sending(done: 0, total: plan.count)
        for entry in plan {
            guard channel != nil, let photo = byID[entry.photoID] else { break }
            do {
                let (url, temporary) = try await file(for: entry, photo: photo)
                defer { if temporary { try? FileManager.default.removeItem(at: url) } }
                var stream = try MacSync.FileStream(entry: entry, url: url)
                pendingAcks.insert(entry.id)
                while let piece = stream.next() {
                    try await send(piece, on: ch)
                }
            } catch {
                // One photograph that can't be read or developed doesn't stop the others.
                pendingAcks.remove(entry.id)
                if channel == nil { break }
            }
            done += 1
            status = .sending(done: done, total: plan.count)
        }
        if channel != nil {
            ch.send(MacSync.Message(kind: .done))
            await waitForAcks(timeout: 30)
        }
        if case .failed = status { return }
        let left = MacSync.plan(entries(for: developedPhotos()), inventory: confirmed).count
        if left == 0 {
            status = .upToDate
            lastSynced = Date()
            defaults.set(lastSynced, forKey: "macSync.lastSynced")
        } else {
            status = .failed(left == 1 ? "1 file didn't arrive. Silver will try again." : "\(left) files didn't arrive. Silver will try again.")
        }
    }

    private func received(_ event: MacSync.Event) {
        guard case .message(let m) = event else { return }
        switch m.kind {
        case .inventory:
            inventoryWaiter?.resume(returning: m.entries ?? [:]); inventoryWaiter = nil
        case .stored:
            if let e = m.entry, let v = m.version {
                confirmed[e] = v
                Self.saveConfirmed(confirmed)
                pendingAcks.remove(e)
            }
            if pendingAcks.isEmpty { ackWaiters.forEach { $0.resume() }; ackWaiters = [] }
        case .failed:
            if let e = m.entry { pendingAcks.remove(e) } else { status = .failed(m.reason ?? "The Mac refused the connection.") }
            if pendingAcks.isEmpty { ackWaiters.forEach { $0.resume() }; ackWaiters = [] }
        default:
            break
        }
    }

    private func resumeWaiters() {
        inventoryWaiter?.resume(returning: nil); inventoryWaiter = nil
        readyWaiter?.resume(returning: false); readyWaiter = nil
        ackWaiters.forEach { $0.resume() }; ackWaiters = []
        pendingAcks = []
        channel = nil
    }

    private func waitForAcks(timeout: Double) async {
        guard !pendingAcks.isEmpty else { return }
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self?.ackWaiters.forEach { $0.resume() }; self?.ackWaiters = []
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in ackWaiters.append(c) }
        timer.cancel()
    }

    private func send(_ data: Data, on ch: SyncChannel) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            ch.send(data) { error in if let error { c.resume(throwing: error) } else { c.resume() } }
        }
    }

    /// Looks for the paired Mac on the local network for up to 12 seconds.
    private func find(_ pairing: MacSync.Pairing) async -> NWEndpoint? {
        await withCheckedContinuation { (c: CheckedContinuation<NWEndpoint?, Never>) in
            var finished = false
            let params = NWParameters()
            params.includePeerToPeer = true
            let b = NWBrowser(for: .bonjourWithTXTRecord(type: MacSync.serviceType, domain: nil), using: params)
            browser = b
            func finish(_ e: NWEndpoint?) {
                guard !finished else { return }
                finished = true
                b.cancel()
                c.resume(returning: e)
            }
            b.browseResultsChangedHandler = { results, _ in
                for r in results {
                    if case .bonjour(let txt) = r.metadata, txt["id"] == pairing.macID {
                        DispatchQueue.main.async { finish(r.endpoint) }
                        return
                    }
                }
            }
            b.stateUpdateHandler = { state in
                if case .failed = state { DispatchQueue.main.async { finish(nil) } }
                if case .cancelled = state { DispatchQueue.main.async { finish(nil) } }
            }
            b.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { finish(nil) }
        }
    }

    /// The file to send for an entry: an original straight from storage, or a developed TIFF made now.
    private func file(for entry: MacSync.Entry, photo: PhotoRecord) async throws -> (URL, Bool) {
        if entry.id.hasSuffix("/developed") {
            var options = settings.export
            options.format = .tiff
            options.deepColor = true
            options.size = .full
            options.colorSpace = .displayP3
            options.includeMetadata = true
            let job = ExportService.makeJob(for: photo, darkroom: darkroom)
            let exported = try await ExportService.export(job, settings: options, sequence: 0, store: darkroom.store)
            guard let url = exported.rendered else { throw ExportError.writeFailed }
            for extra in exported.originals { try? FileManager.default.removeItem(at: extra) }
            return (url, true)
        }
        let n = Int(entry.id.split(separator: "/").last ?? "1") ?? 1
        let names = photo.originals
        guard n >= 1, n <= names.count else { throw ExportError.missingOriginal }
        let url = darkroom.store.originalURL(names[n - 1])
        guard FileManager.default.fileExists(atPath: url.path) else { throw ExportError.missingOriginal }
        return (url, false)
    }

    // MARK: Storage

    private static let keychainService = "com.cature.camera.mac-pairing"

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: "mac"]
    }

    private static func loadPairing() -> MacSync.Pairing? {
        var q = keychainQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8), let url = URL(string: text) else { return nil }
        return MacSync.Pairing(url: url)
    }

    private static func savePairing(_ p: MacSync.Pairing) {
        SecItemDelete(keychainQuery as CFDictionary)
        var item = keychainQuery
        item[kSecValueData as String] = Data(p.url.absoluteString.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func removePairing() { SecItemDelete(keychainQuery as CFDictionary) }

    private static var confirmedURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("mac-folder-confirmed.json")
    }

    private static func loadConfirmed() -> [String: String] {
        guard let d = try? Data(contentsOf: confirmedURL), let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m
    }

    private static func saveConfirmed(_ m: [String: String]) {
        try? JSONEncoder().encode(m).write(to: confirmedURL, options: .atomic)
    }
}
