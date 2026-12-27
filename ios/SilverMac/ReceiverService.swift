import Foundation
import Network
import AppKit
import Security
import CatureCore

/// Keeps the Silver folder on this Mac and receives photographs from paired iPhones into it.
///
/// It listens on the local network only, advertised by Bonjour, and accepts only connections that
/// prove they hold the pairing key (TLS with a pre-shared key). Files are written to a temporary name,
/// checked by size and SHA-256, then moved into place. Nothing here sends photographs anywhere.
@MainActor
final class ReceiverService: ObservableObject {
    enum Status: Equatable {
        case starting
        case waiting
        case receiving(device: String, count: Int)
        case failed(String)
    }

    @Published private(set) var status: Status = .starting
    @Published private(set) var folder: URL
    @Published private(set) var pairing: MacSync.Pairing
    @Published private(set) var recent: [URL] = []
    @Published private(set) var lastReceived: Date?
    @Published private(set) var totalFiles = 0

    private var listener: NWListener?
    private var active: SyncChannel?
    private var receiver: MacSync.Receiver?
    private let queue = DispatchQueue(label: "com.cature.mac.receiver")
    private let defaults = UserDefaults.standard

    init() {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        if let path = defaults.string(forKey: "folderPath") {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = pictures.appendingPathComponent("Silver", isDirectory: true)
        }
        pairing = Self.loadOrCreatePairing()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        countFiles()
        start()
    }

    // MARK: Listening

    func start() {
        listener?.cancel()
        do {
            let l = try NWListener(using: SyncTLS.parameters(key: pairing.key))
            var txt = NWTXTRecord()
            txt["id"] = pairing.macID
            l.service = NWListener.Service(name: pairing.macName, type: MacSync.serviceType, txtRecord: txt)
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready: if case .receiving = self.status {} else { self.status = .waiting }
                    case .failed(let e): self.status = .failed("Silver can't listen on this network: \(e.localizedDescription)")
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in self?.accept(conn) }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            status = .failed("Silver can't listen on this network: \(error.localizedDescription)")
        }
    }

    private func accept(_ conn: NWConnection) {
        // One iPhone at a time keeps the folder's index consistent; another tries again on its next sync.
        guard active == nil else { conn.cancel(); return }
        let folder = self.folder
        let ch = SyncChannel(connection: conn, queue: queue)
        let rx = MacSync.Receiver(folder: folder)
        active = ch
        receiver = rx
        var stored = 0
        ch.onEvent = { [weak self] event in
            // On `queue`: file work happens here, off the main thread.
            do {
                for reply in try rx.handle(event) {
                    ch.send(reply)
                    if reply.kind == .stored {
                        stored += 1
                        let name = rx.deviceID.flatMap { rx.index.deviceNames[$0] } ?? "iPhone"
                        let path = rx.lastStoredPath.map { folder.appendingPathComponent($0) }
                        let count = stored
                        Task { @MainActor in self?.didStore(path, device: name, count: count) }
                    } else if reply.kind == .inventory {
                        let name = rx.deviceID.flatMap { rx.index.deviceNames[$0] } ?? "iPhone"
                        Task { @MainActor in self?.status = .receiving(device: name, count: 0) }
                    }
                }
            } catch {
                ch.close(error)
            }
        }
        ch.onClose = { [weak self] _ in
            rx.discardPartial()
            Task { @MainActor in
                guard let self else { return }
                self.active = nil
                self.receiver = nil
                self.status = .waiting
                self.countFiles()
            }
        }
        ch.start()
    }

    private func didStore(_ url: URL?, device: String, count: Int) {
        status = .receiving(device: device, count: count)
        lastReceived = Date()
        totalFiles += 1
        if let url {
            recent.removeAll { $0 == url }
            recent.insert(url, at: 0)
            if recent.count > 8 { recent.removeLast(recent.count - 8) }
        }
    }

    private func countFiles() {
        let folder = self.folder
        queue.async { [weak self] in
            let index = MacSync.Receiver.loadIndex(folder)
            let n = index.devices.values.reduce(0) { $0 + $1.count }
            Task { @MainActor in self?.totalFiles = n }
        }
    }

    // MARK: Folder

    func openFolder() {
        NSWorkspace.shared.open(folder)
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        panel.message = "Choose where Silver keeps your photographs."
        panel.directoryURL = folder
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url
        defaults.set(url.path, forKey: "folderPath")
        recent = []
        countFiles()
    }

    /// A new pairing key: iPhones paired before must scan the new code.
    func resetPairing() {
        active?.close(nil)
        pairing = Self.makePairing()
        Self.savePairing(pairing)
        start()
    }

    // MARK: Pairing key

    /// Kept in a file only this user can read, in Application Support.
    private static var pairingURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Silver", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("pairing")
    }

    private static func loadOrCreatePairing() -> MacSync.Pairing {
        if let text = try? String(contentsOf: pairingURL, encoding: .utf8), let url = URL(string: text),
           let p = MacSync.Pairing(url: url) { return p }
        let p = makePairing()
        savePairing(p)
        return p
    }

    private static func makePairing() -> MacSync.Pairing {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let name = Host.current().localizedName ?? "Mac"
        return MacSync.Pairing(macID: UUID().uuidString.lowercased(), macName: name, key: Data(bytes))
    }

    private static func savePairing(_ p: MacSync.Pairing) {
        let url = pairingURL
        FileManager.default.createFile(atPath: url.path, contents: Data(p.url.absoluteString.utf8), attributes: [.posixPermissions: 0o600])
    }
}
