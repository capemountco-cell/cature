import Foundation
import UIKit

/// What one queued photograph needs in order to be uploaded and then recorded in its album.
/// Saved next to the rendered files so the work survives the app being suspended or killed.
struct UploadManifest: Codable, Equatable {
    enum Part: String, Codable { case image, thumb }
    enum PartState: String, Codable { case waiting, sending, done, failed }

    var jobID: UUID
    var photoID: UUID
    var albumID: UUID
    var sessionID: UUID?
    var remoteID: UUID
    var userID: UUID

    var imagePath: String
    var thumbPath: String?
    var width: Int
    var height: Int
    var byteSize: Int
    var capturedAt: Date
    var profileName: String
    var captureFormat: String

    var iso: Double?
    var shutterSeconds: Double?
    var aperture: Double?
    var focalLength: Double?
    var lens: String?
    var processingMode: String?
    var whiteBalanceKelvin: Double?

    var image: PartState = .waiting
    var thumb: PartState?
    /// HTTP status (or the status inside the storage error body) of the last failed part; 0 for a network error.
    var lastStatus: Int?
    var lastMessage: String?
    var authRetries = 0

    var isUploaded: Bool { image == .done && (thumb == nil || thumb == .done) }
    var hasFailure: Bool { image == .failed || thumb == .failed }
    var isSending: Bool { image == .sending || thumb == .sending }

    func state(of part: Part) -> PartState? { part == .image ? image : thumb }
    mutating func set(_ state: PartState, for part: Part) {
        if part == .image { image = state } else if thumb != nil { thumb = state }
    }
    func storagePath(of part: Part) -> String? { part == .image ? imagePath : thumbPath }
    var uploadedPaths: [String] {
        var out: [String] = []
        if image == .done { out.append(imagePath) }
        if thumb == .done, let thumbPath { out.append(thumbPath) }
        return out
    }
}

/// Sends shared-album photographs with a background `URLSession`, so an upload that has started
/// carries on while Cature is suspended. It only moves bytes and records the outcome in the
/// manifest; `Backend` decides what is uploaded and writes the album row afterwards.
final class BackgroundUploader: NSObject, URLSessionDataDelegate {
    static let shared = BackgroundUploader()
    static let sessionIdentifier = (Bundle.main.bundleIdentifier ?? "com.cature.app") + ".uploads"

    /// Called (on any thread) whenever a manifest changed because a transfer finished.
    var onEvent: (() -> Void)?
    /// Lets the owner finish its bookkeeping before the system is told background events are handled.
    var drain: (() async -> Void)?

    private let io = DispatchQueue(label: "cature.uploader.io")
    private let fm = FileManager.default
    private let folder: URL
    private var bodies: [Int: Data] = [:]
    private var backgroundCompletion: (() -> Void)?
    private var session: URLSession!

    private override init() {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? files.temporaryDirectory
        var outbox = support.appendingPathComponent("Cature", isDirectory: true).appendingPathComponent("Outbox", isDirectory: true)
        try? files.createDirectory(at: outbox, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? outbox.setResourceValues(values)
        folder = outbox
        super.init()

        let config = URLSessionConfiguration.background(withIdentifier: BackgroundUploader.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 24 * 3600
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    /// Creating the session is what makes the system deliver events for transfers that
    /// finished while the app was not running.
    func activate() {}

    func setBackgroundCompletion(_ handler: @escaping () -> Void) {
        io.sync { backgroundCompletion = handler }
    }

    // MARK: Files

    func fileURL(jobID: UUID, part: UploadManifest.Part) -> URL {
        folder.appendingPathComponent("\(jobID.uuidString)-\(part.rawValue).jpg")
    }

    private func manifestURL(_ jobID: UUID) -> URL { folder.appendingPathComponent("\(jobID.uuidString).json") }

    private func readManifest(_ jobID: UUID) -> UploadManifest? {
        guard let data = try? Data(contentsOf: manifestURL(jobID)) else { return nil }
        return try? JSONDecoder().decode(UploadManifest.self, from: data)
    }

    private func writeManifest(_ m: UploadManifest) {
        guard let data = try? JSONEncoder().encode(m) else { return }
        try? data.write(to: manifestURL(m.jobID), options: .atomic)
    }

    func manifest(jobID: UUID) -> UploadManifest? { io.sync { readManifest(jobID) } }

    func allManifests() -> [UploadManifest] {
        io.sync {
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.filter { $0.hasSuffix(".json") }
                .compactMap { UUID(uuidString: String($0.dropLast(5))) }
                .compactMap { readManifest($0) }
        }
    }

    func save(_ manifest: UploadManifest) { io.sync { writeManifest(manifest) } }

    func hasFiles(for manifest: UploadManifest) -> Bool {
        guard fm.fileExists(atPath: fileURL(jobID: manifest.jobID, part: .image).path) else { return false }
        return manifest.thumb == nil || fm.fileExists(atPath: fileURL(jobID: manifest.jobID, part: .thumb).path)
    }

    /// Forgets a job: its manifest and rendered files are deleted and any transfer still running is cancelled.
    func remove(jobID: UUID) {
        io.sync {
            try? fm.removeItem(at: manifestURL(jobID))
            try? fm.removeItem(at: fileURL(jobID: jobID, part: .image))
            try? fm.removeItem(at: fileURL(jobID: jobID, part: .thumb))
        }
        let prefix = jobID.uuidString + "|"
        session.getAllTasks { tasks in
            for task in tasks where (task.taskDescription ?? "").hasPrefix(prefix) { task.cancel() }
        }
    }

    func removeAll() {
        for m in allManifests() { remove(jobID: m.jobID) }
    }

    /// Jobs that still have a transfer in flight.
    func activeJobIDs() async -> Set<UUID> {
        await withCheckedContinuation { (continuation: CheckedContinuation<Set<UUID>, Never>) in
            session.getAllTasks { tasks in
                var ids = Set<UUID>()
                for task in tasks where task.state == .running || task.state == .suspended {
                    if let text = task.taskDescription?.split(separator: "|").first, let id = UUID(uuidString: String(text)) { ids.insert(id) }
                }
                continuation.resume(returning: ids)
            }
        }
    }

    // MARK: Sending

    /// Starts the given parts. The manifest must already be saved with those parts marked `.sending`.
    /// `objectBase` is `<project>/storage/v1/object/<bucket>`; the request is made as the signed-in user.
    func start(_ manifest: UploadManifest, parts: [UploadManifest.Part], objectBase: URL, apiKey: String, accessToken: String) {
        for part in parts {
            guard let path = manifest.storagePath(of: part) else { continue }
            var url = objectBase
            for piece in path.split(separator: "/") { url.appendPathComponent(String(piece)) }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue(apiKey, forHTTPHeaderField: "apikey")
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.setValue("max-age=31536000", forHTTPHeaderField: "Cache-Control")
            request.setValue("false", forHTTPHeaderField: "x-upsert")
            let task = session.uploadTask(with: request, fromFile: fileURL(jobID: manifest.jobID, part: part))
            task.taskDescription = "\(manifest.jobID.uuidString)|\(part.rawValue)"
            task.resume()
        }
    }

    // MARK: URLSession delegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        io.sync {
            var body = bodies[dataTask.taskIdentifier] ?? Data()
            if body.count < 16_384 { body.append(data) }
            bodies[dataTask.taskIdentifier] = body
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let pieces = (task.taskDescription ?? "").split(separator: "|").map(String.init)
        guard pieces.count == 2, let jobID = UUID(uuidString: pieces[0]), let part = UploadManifest.Part(rawValue: pieces[1]) else { return }
        let http = (task.response as? HTTPURLResponse)?.statusCode
        io.sync {
            let body = bodies.removeValue(forKey: task.taskIdentifier) ?? Data()
            // A missing manifest means the job was discarded while the transfer was running.
            guard var m = readManifest(jobID) else { return }
            let outcome = BackgroundUploader.outcome(http: http, body: body, error: error)
            if outcome.success {
                m.set(.done, for: part)
            } else {
                m.set(.failed, for: part)
                m.lastStatus = outcome.status
                m.lastMessage = outcome.message
            }
            writeManifest(m)
        }
        onEvent?()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let handler: (() -> Void)? = io.sync {
            let h = backgroundCompletion
            backgroundCompletion = nil
            return h
        }
        guard let handler else { return }
        let drain = self.drain
        Task { @MainActor in
            if let drain { await drain() }
            handler()
        }
    }

    /// Reads a storage answer. Older servers answer 400 and put the real status in the JSON body.
    static func outcome(http: Int?, body: Data, error: Error?) -> (success: Bool, status: Int, message: String) {
        guard let http else {
            return (false, 0, (error as NSError?)?.localizedDescription ?? "The upload was interrupted.")
        }
        var status = http
        var message = ""
        if let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            if let s = object["statusCode"] as? String, let n = Int(s) { status = n }
            if let n = object["statusCode"] as? Int { status = n }
            let parts = [object["message"] as? String, object["error"] as? String].compactMap { $0 }
            message = parts.joined(separator: " ")
        }
        if (200..<300).contains(http) { return (true, http, "") }
        let lower = message.lowercased()
        // The object is already there from an earlier attempt: names are write-once, so that is success.
        if status == 409 || lower.contains("already exists") || lower.contains("duplicate") { return (true, 409, "") }
        return (false, status, message.isEmpty ? "The server refused the upload (\(status))." : message)
    }
}

/// Receives the system's wake-up when background uploads finish while Cature is not running.
final class CatureAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundUploader.shared.activate()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundUploader.sessionIdentifier else { completionHandler(); return }
        BackgroundUploader.shared.setBackgroundCompletion(completionHandler)
        BackgroundUploader.shared.activate()
    }
}
