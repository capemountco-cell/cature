import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Moving photographs from the iPhone to a folder on a Mac, byte for byte, so the iPhone can let go of them.
///
/// The iPhone sends; the Mac only receives and keeps a folder. Each photograph is sent as its
/// original files exactly as captured (DNG, ProRAW, HEIC: never re-encoded) and, when wanted, a
/// developed full-resolution TIFF with no compression. The Mac checks every file's SHA-256 before
/// it keeps it and says so; only then does the iPhone count the photograph as safe on the Mac.
///
/// This file is the protocol and the Mac's file handling, with no networking in it, so it runs and is
/// tested anywhere. The apps carry the bytes over an encrypted local-network connection.
public enum MacSync {
    public static let protocolVersion = 1
    /// Bonjour service type the Mac advertises.
    public static let serviceType = "_silversync._tcp"
    /// Name of the hidden folder inside the Mac folder where the index lives.
    public static let indexFolder = ".silver"
    public static let chunkSize = 1 << 20

    // MARK: Messages

    public struct Message: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// iPhone → Mac, first: who is sending.
            case hello
            /// Mac → iPhone: what it already holds for this iPhone (entry → version).
            case inventory
            /// iPhone → Mac: a file follows, `size` raw bytes right after this message.
            case file
            /// iPhone → Mac, after a file's bytes: the SHA-256 they should have.
            case fileEnd
            /// Mac → iPhone: the file is kept, its SHA-256 checked.
            case stored
            /// Mac → iPhone: the file was not kept.
            case failed
            /// iPhone → Mac: nothing more to send.
            case done
        }
        public var kind: Kind
        public var protocolVersion: Int?
        public var deviceID: String?
        public var deviceName: String?
        public var entries: [String: String]?
        public var entry: String?
        public var version: String?
        public var path: String?
        public var size: Int64?
        public var sha256: String?
        public var reason: String?

        public init(kind: Kind, protocolVersion: Int? = nil, deviceID: String? = nil, deviceName: String? = nil,
                    entries: [String: String]? = nil, entry: String? = nil, version: String? = nil, path: String? = nil,
                    size: Int64? = nil, sha256: String? = nil, reason: String? = nil) {
            self.kind = kind; self.protocolVersion = protocolVersion; self.deviceID = deviceID; self.deviceName = deviceName
            self.entries = entries; self.entry = entry; self.version = version; self.path = path
            self.size = size; self.sha256 = sha256; self.reason = reason
        }

        public static func hello(deviceID: String, deviceName: String) -> Message {
            Message(kind: .hello, protocolVersion: MacSync.protocolVersion, deviceID: deviceID, deviceName: deviceName)
        }
    }

    /// Largest control message accepted; anything bigger is a broken or hostile stream.
    static let maxMessageBytes = 8 << 20

    /// A message on the wire: 4-byte big-endian length, then JSON.
    public static func frame(_ message: Message) -> Data {
        let body = (try? JSONEncoder().encode(message)) ?? Data()
        var n = UInt32(body.count).bigEndian
        var out = Data(bytes: &n, count: 4)
        out.append(body)
        return out
    }

    // MARK: Reading a stream

    public enum Event: Equatable {
        case message(Message)
        /// Raw bytes of the file announced by the last `.file` message.
        case bytes(Data)
    }

    public enum StreamError: Error, Equatable {
        case messageTooLarge
        case malformed
        case badSize
    }

    /// Splits an incoming byte stream into messages and file bytes, however the network cuts it up.
    public struct Reader {
        private var buffer = Data()
        private var rawRemaining: Int64 = 0

        public init() {}

        public mutating func feed(_ data: Data) throws -> [Event] {
            buffer.append(data)
            var events: [Event] = []
            while true {
                if rawRemaining > 0 {
                    guard !buffer.isEmpty else { break }
                    let n = Int(min(Int64(buffer.count), rawRemaining))
                    events.append(.bytes(Data(buffer.prefix(n))))
                    buffer.removeFirst(n)
                    rawRemaining -= Int64(n)
                    continue
                }
                guard buffer.count >= 4 else { break }
                let b = [UInt8](buffer.prefix(4))
                let length = Int(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
                guard length <= MacSync.maxMessageBytes else { throw StreamError.messageTooLarge }
                guard buffer.count >= 4 + length else { break }
                let body = buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length)
                buffer.removeFirst(4 + length)
                guard let message = try? JSONDecoder().decode(Message.self, from: body) else { throw StreamError.malformed }
                if message.kind == .file {
                    guard let size = message.size, size >= 0 else { throw StreamError.badSize }
                    rawRemaining = size
                }
                events.append(.message(message))
            }
            return events
        }
    }

    // MARK: What the iPhone sends

    /// One file belonging to one photograph.
    public struct Entry: Equatable, Sendable {
        /// Stable name: "<photo id>/original/1", "<photo id>/developed".
        public var id: String
        /// Changes when the file's content changes (the developed file after an edit).
        public var version: String
        /// Where it goes in the Mac folder, e.g. "2026/2026-12-14/SILVER_20261214_213005_1a2b3c4d.dng".
        public var path: String
        public var photoID: UUID

        public init(id: String, version: String, path: String, photoID: UUID) {
            self.id = id; self.version = version; self.path = path; self.photoID = photoID
        }
    }

    /// A photograph as far as the transfer is concerned.
    public struct PhotoFiles: Sendable {
        public var id: UUID
        public var capturedAt: Date
        /// File extensions of the originals, in order ("dng", "heic"…).
        public var originalExtensions: [String]
        /// Changes whenever the developed look changes; nil when no developed file is wanted.
        public var developedVersion: String?

        public init(id: UUID, capturedAt: Date, originalExtensions: [String], developedVersion: String?) {
            self.id = id; self.capturedAt = capturedAt; self.originalExtensions = originalExtensions; self.developedVersion = developedVersion
        }
    }

    /// The entries for a photograph, named and placed by date: "2026/2026-12-14/SILVER_20261214_213005_1a2b3c4d".
    public static func entries(for photo: PhotoFiles, timeZone: TimeZone = .current) -> [Entry] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone
        f.dateFormat = "yyyy"; let year = f.string(from: photo.capturedAt)
        f.dateFormat = "yyyy-MM-dd"; let day = f.string(from: photo.capturedAt)
        f.dateFormat = "yyyyMMdd_HHmmss"; let stamp = f.string(from: photo.capturedAt)
        let short = String(photo.id.uuidString.lowercased().prefix(8))
        let base = "\(year)/\(day)/SILVER_\(stamp)_\(short)"
        let pid = photo.id.uuidString.lowercased()
        var out: [Entry] = []
        let many = photo.originalExtensions.count > 1
        for (i, raw) in photo.originalExtensions.enumerated() {
            let ext = cleanExtension(raw, fallback: "dng")
            let name = many ? "\(base)_\(i + 1)" : base
            out.append(Entry(id: "\(pid)/original/\(i + 1)", version: "1", path: "\(name).\(ext)", photoID: photo.id))
        }
        if let v = photo.developedVersion {
            out.append(Entry(id: "\(pid)/developed", version: v, path: "\(base)_developed.tif", photoID: photo.id))
        }
        return out
    }

    static func cleanExtension(_ ext: String, fallback: String) -> String {
        let e = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        return e.isEmpty || e.count > 8 ? fallback : e
    }

    /// What still has to go: entries the Mac doesn't hold at this version.
    public static func plan(_ entries: [Entry], inventory: [String: String]) -> [Entry] {
        entries.filter { inventory[$0.id] != $0.version }
    }

    /// Photographs every one of whose files the Mac holds at the current version: safe to remove from the iPhone.
    public static func safeOnMac(_ entries: [Entry], inventory: [String: String]) -> Set<UUID> {
        var all: [UUID: Bool] = [:]
        for e in entries { all[e.photoID] = (all[e.photoID] ?? true) && inventory[e.id] == e.version }
        return Set(all.filter { $0.value }.map(\.key))
    }

    /// A relative path from the iPhone, made safe to use under the Mac folder: no "..", no absolute
    /// paths, no hidden or control-character names, at most four levels.
    public static func safeRelativePath(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.count <= 4, !path.hasPrefix("/") else { return nil }
        for p in parts {
            guard !p.isEmpty, p != ".", p != "..", !p.hasPrefix("."), p.count <= 120,
                  !p.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\\" || $0 == ":" }) else { return nil }
        }
        return parts.joined(separator: "/")
    }

    // MARK: The Mac's side

    /// What the Mac remembers: for each iPhone, each entry's version and where it was put.
    public struct Index: Codable, Equatable, Sendable {
        public struct Item: Codable, Equatable, Sendable {
            public var version: String
            public var path: String
            public var sha256: String
            public var size: Int64
        }
        public var devices: [String: [String: Item]] = [:]
        public var deviceNames: [String: String] = [:]
        public init() {}
    }

    /// Receives files from one iPhone into `folder`. Feed it the iPhone's messages and file bytes;
    /// it answers with messages to send back. Files are written to a temporary name and only moved into
    /// place once their size and SHA-256 match, so a cut connection never leaves a half file.
    public final class Receiver {
        public let folder: URL
        public private(set) var index: Index
        public private(set) var deviceID: String?
        public private(set) var lastStoredPath: String?
        public private(set) var storedCount = 0

        private let fm = FileManager.default
        private var current: Message?
        private var tempURL: URL?
        private var output: FileHandle?
        private var received: Int64 = 0
        private var hasher = StreamingSHA256()
        private let now: () -> Date

        public init(folder: URL, now: @escaping () -> Date = Date.init) {
            self.folder = folder
            self.now = now
            index = Self.loadIndex(folder)
        }

        static func indexURL(_ folder: URL) -> URL {
            folder.appendingPathComponent(MacSync.indexFolder).appendingPathComponent("index.json")
        }

        public static func loadIndex(_ folder: URL) -> Index {
            guard let data = try? Data(contentsOf: indexURL(folder)),
                  let index = try? JSONDecoder().decode(Index.self, from: data) else { return Index() }
            return index
        }

        private func saveIndex() throws {
            let url = Self.indexURL(folder)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            try enc.encode(index).write(to: url, options: .atomic)
        }

        /// What the Mac holds for this iPhone. A file deleted from the folder since is left out, so it is sent again.
        func inventory(for device: String) -> [String: String] {
            var out: [String: String] = [:]
            for (entry, item) in index.devices[device] ?? [:] {
                let url = folder.appendingPathComponent(item.path)
                if let attrs = try? fm.attributesOfItem(atPath: url.path),
                   (attrs[.size] as? NSNumber)?.int64Value == item.size {
                    out[entry] = item.version
                }
            }
            return out
        }

        public func handle(_ event: Event) throws -> [Message] {
            switch event {
            case .bytes(let data):
                guard let output else { return [] }
                output.write(data)
                hasher.update(data)
                received += Int64(data.count)
                return []
            case .message(let m):
                return try receive(m)
            }
        }

        private func receive(_ m: Message) throws -> [Message] {
            switch m.kind {
            case .hello:
                guard m.protocolVersion == MacSync.protocolVersion, let id = m.deviceID, !id.isEmpty, id.count <= 64 else {
                    return [Message(kind: .failed, reason: "This version of Silver for Mac can't talk to that iPhone. Update both.")]
                }
                deviceID = id
                if let name = m.deviceName { index.deviceNames[id] = String(name.prefix(80)) }
                return [Message(kind: .inventory, entries: inventory(for: id))]
            case .file:
                guard deviceID != nil else { return [Message(kind: .failed, entry: m.entry, reason: "No hello")] }
                discardPartial()
                try fm.createDirectory(at: folder.appendingPathComponent(MacSync.indexFolder), withIntermediateDirectories: true)
                let temp = folder.appendingPathComponent(MacSync.indexFolder).appendingPathComponent("incoming-\(UUID().uuidString).part")
                guard fm.createFile(atPath: temp.path, contents: nil), let h = try? FileHandle(forWritingTo: temp) else {
                    return [Message(kind: .failed, entry: m.entry, reason: "The Mac folder can't be written to.")]
                }
                current = m; tempURL = temp; output = h; received = 0; hasher = StreamingSHA256()
                return []
            case .fileEnd:
                return finishFile(expected: m.sha256)
            case .done:
                discardPartial()
                return []
            case .inventory, .stored, .failed:
                return []
            }
        }

        private func finishFile(expected: String?) -> [Message] {
            guard let m = current, let temp = tempURL, let device = deviceID else { return [] }
            try? output?.close()
            output = nil; current = nil; tempURL = nil
            let entry = m.entry ?? ""
            let digest = hasher.finish()
            func fail(_ reason: String) -> [Message] {
                try? fm.removeItem(at: temp)
                return [Message(kind: .failed, entry: entry, reason: reason)]
            }
            guard received == m.size else { return fail("The file arrived incomplete.") }
            guard let expected, expected.lowercased() == digest else { return fail("The file arrived damaged.") }
            guard !entry.isEmpty, entry.count <= 120, let version = m.version,
                  let rel = m.path.flatMap(MacSync.safeRelativePath) else { return fail("The file's name isn't allowed.") }
            let dst = folder.appendingPathComponent(rel)
            do {
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                // rename(2) puts the new file in place in one step, replacing an older developed file;
                // the temporary file is inside the same folder, so it never crosses volumes.
                guard rename(temp.path, dst.path) == 0 else {
                    throw CocoaError(.fileWriteUnknown)
                }
                var items = index.devices[device] ?? [:]
                items[entry] = Index.Item(version: version, path: rel, sha256: digest, size: received)
                index.devices[device] = items
                try saveIndex()
            } catch {
                return fail("The Mac couldn't save the file: \(error.localizedDescription)")
            }
            lastStoredPath = rel
            storedCount += 1
            return [Message(kind: .stored, entry: entry, version: version, sha256: digest)]
        }

        /// Drops a file whose bytes never finished arriving.
        public func discardPartial() {
            try? output?.close()
            output = nil
            if let t = tempURL { try? fm.removeItem(at: t) }
            tempURL = nil; current = nil
        }
    }

    // MARK: The iPhone's side

    /// Turns one file into what goes on the wire: its announcement, its bytes in chunks, then its SHA-256.
    public struct FileStream {
        public let entry: Entry
        public let size: Int64
        private let handle: FileHandle
        private var hasher = StreamingSHA256()
        private var state = 0

        public init(entry: Entry, url: URL) throws {
            self.entry = entry
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            handle = try FileHandle(forReadingFrom: url)
        }

        /// The next piece to send, or nil when the file is done.
        public mutating func next() -> Data? {
            switch state {
            case 0:
                state = 1
                return MacSync.frame(Message(kind: .file, entry: entry.id, version: entry.version, path: entry.path, size: size))
            case 1:
                let chunk = handle.readData(ofLength: MacSync.chunkSize)
                if !chunk.isEmpty { hasher.update(chunk); return chunk }
                state = 2
                try? handle.close()
                return MacSync.frame(Message(kind: .fileEnd, entry: entry.id, sha256: hasher.finish()))
            default:
                return nil
            }
        }
    }

    /// A pairing link the Mac shows as a QR code: the iPhone's Camera opens it in Silver.
    /// The key is 32 random bytes; it never leaves the two devices.
    public struct Pairing: Equatable, Sendable {
        public var macID: String
        public var macName: String
        public var key: Data

        public init(macID: String, macName: String, key: Data) {
            self.macID = macID; self.macName = macName; self.key = key
        }

        public var url: URL {
            var c = URLComponents()
            c.scheme = "cature"; c.host = "pair-mac"
            c.queryItems = [URLQueryItem(name: "id", value: macID), URLQueryItem(name: "name", value: macName),
                            URLQueryItem(name: "key", value: Self.base64url(key))]
            return c.url!
        }

        public init?(url: URL) {
            guard url.scheme?.lowercased() == "cature", url.host?.lowercased() == "pair-mac",
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let id = items.first(where: { $0.name == "id" })?.value, !id.isEmpty, id.count <= 64,
                  let k = items.first(where: { $0.name == "key" })?.value, let key = Self.data(base64url: k), key.count == 32
            else { return nil }
            let name = items.first(where: { $0.name == "name" })?.value ?? "Mac"
            self.init(macID: id, macName: String(name.prefix(80)), key: key)
        }

        static func base64url(_ d: Data) -> String {
            d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }

        static func data(base64url s: String) -> Data? {
            var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while t.count % 4 != 0 { t += "=" }
            return Data(base64Encoded: t)
        }
    }
}
