import XCTest
@testable import CatureCore

final class MacSyncTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("macsync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: SHA-256

    func testSHA256MatchesTheStandardVectors() {
        XCTAssertEqual(StreamingSHA256.hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(StreamingSHA256.hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(StreamingSHA256.hex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        // The same bytes fed in uneven pieces give the same digest.
        let big = Data((0..<200_003).map { UInt8($0 % 251) })
        var h = StreamingSHA256()
        var i = 0
        for n in [1, 63, 64, 65, 4096, 100_000] { h.update(big.subdata(in: i..<(i + n))); i += n }
        h.update(big.subdata(in: i..<big.count))
        XCTAssertEqual(h.finish(), StreamingSHA256.hex(big))
    }

    // MARK: Naming

    func testPhotographsAreFiledByDateWithOriginalsAndADevelopedTIFF() {
        let id = UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000001")!
        let date = Date(timeIntervalSince1970: 1_797_283_805) // 2026-12-14 21:30:05 UTC
        let utc = TimeZone(identifier: "UTC")!
        let single = MacSync.entries(for: .init(id: id, capturedAt: date, originalExtensions: ["DNG"], developedVersion: "7"), timeZone: utc)
        XCTAssertEqual(single.map(\.path), ["2026/2026-12-14/SILVER_20261214_213005_1a2b3c4d.dng",
                                            "2026/2026-12-14/SILVER_20261214_213005_1a2b3c4d_developed.tif"])
        let bracket = MacSync.entries(for: .init(id: id, capturedAt: date, originalExtensions: ["dng", "dng", "dng"], developedVersion: nil), timeZone: utc)
        XCTAssertEqual(bracket.map(\.path).last, "2026/2026-12-14/SILVER_20261214_213005_1a2b3c4d_3.dng")
        XCTAssertEqual(Set(bracket.map(\.id)).count, 3)
        for e in single + bracket { XCTAssertNotNil(MacSync.safeRelativePath(e.path)) }
    }

    func testPathsFromTheIPhoneCannotLeaveTheFolder() {
        for bad in ["../x.dng", "/etc/passwd", "a/../../b", ".silver/index.json", "a/.hidden", "a//b", "a/b/c/d/e.dng", "a\\b", "x:y", ""] {
            XCTAssertNil(MacSync.safeRelativePath(bad), bad)
        }
        XCTAssertEqual(MacSync.safeRelativePath("2026/2026-12-14/a.dng"), "2026/2026-12-14/a.dng")
    }

    func testOnlyMissingOrChangedFilesAreSentAndOnlyWholePhotographsAreSafe() {
        let a = UUID(), b = UUID()
        let entries = MacSync.entries(for: .init(id: a, capturedAt: Date(), originalExtensions: ["dng"], developedVersion: "2"))
            + MacSync.entries(for: .init(id: b, capturedAt: Date(), originalExtensions: ["heic"], developedVersion: "1"))
        var inventory: [String: String] = [:]
        for e in entries where e.photoID == a { inventory[e.id] = e.version }
        inventory[entries[2].id] = "1"           // b's original
        inventory[entries[3].id] = "0"           // b's developed file, an older look
        XCTAssertEqual(MacSync.plan(entries, inventory: inventory).map(\.id), [entries[3].id])
        XCTAssertEqual(MacSync.safeOnMac(entries, inventory: inventory), [a])
    }

    // MARK: Transfer

    /// Sends files through the protocol, the byte stream cut into awkward pieces, as a network would.
    func transfer(_ files: [(MacSync.Entry, URL)], to receiver: MacSync.Receiver, deviceID: String = "phone-1",
                  tamper: ((inout Data) -> Void)? = nil) throws -> [MacSync.Message] {
        var wire = MacSync.frame(.hello(deviceID: deviceID, deviceName: "Test iPhone"))
        for (entry, url) in files {
            var s = try MacSync.FileStream(entry: entry, url: url)
            while let piece = s.next() { wire.append(piece) }
        }
        wire.append(MacSync.frame(MacSync.Message(kind: .done)))
        tamper?(&wire)
        var reader = MacSync.Reader()
        var replies: [MacSync.Message] = []
        var i = 0, cut = 1
        while i < wire.count {
            let n = min(cut, wire.count - i)
            for event in try reader.feed(wire.subdata(in: i..<(i + n))) { replies += try receiver.handle(event) }
            i += n
            cut = cut * 3 % 7919 + 1
        }
        return replies
    }

    func makeFile(_ name: String, bytes: Int, seed: UInt8) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) ^ seed }).write(to: url)
        return url
    }

    func testFilesArriveByteForByteAndAreConfirmedWithTheirHash() throws {
        let folder = root.appendingPathComponent("Mac")
        let id = UUID()
        let entries = MacSync.entries(for: .init(id: id, capturedAt: Date(), originalExtensions: ["dng"], developedVersion: "3"))
        let raw = try makeFile("raw.dng", bytes: 3 * MacSync.chunkSize + 12_345, seed: 7)
        let tif = try makeFile("dev.tif", bytes: 777_777, seed: 99)
        let receiver = MacSync.Receiver(folder: folder)
        let replies = try transfer([(entries[0], raw), (entries[1], tif)], to: receiver)

        XCTAssertEqual(replies.first?.kind, .inventory)
        XCTAssertEqual(replies.first?.entries, [:])
        let stored = replies.filter { $0.kind == .stored }
        XCTAssertEqual(stored.map(\.entry), entries.map(\.id))
        for (entry, src) in zip(entries, [raw, tif]) {
            let dst = folder.appendingPathComponent(entry.path)
            XCTAssertEqual(try Data(contentsOf: dst), try Data(contentsOf: src), "byte for byte")
            XCTAssertEqual(stored.first { $0.entry == entry.id }?.sha256, StreamingSHA256.hex(try Data(contentsOf: src)))
        }
        // No temporary files are left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(".silver").path)
        XCTAssertEqual(leftovers, ["index.json"])

        // A fresh connection is told what is already there, so nothing is sent twice.
        let again = MacSync.Receiver(folder: folder)
        let hello = try again.handle(.message(.hello(deviceID: "phone-1", deviceName: "Test iPhone")))
        let inventory = try XCTUnwrap(hello.first?.entries)
        XCTAssertTrue(MacSync.plan(entries, inventory: inventory).isEmpty)
        XCTAssertEqual(MacSync.safeOnMac(entries, inventory: inventory), [id])
        // Another iPhone has nothing there yet.
        XCTAssertEqual(try again.handle(.message(.hello(deviceID: "phone-2", deviceName: "Other"))).first?.entries, [:])
    }

    func testADamagedFileIsRefusedAndNothingIsKept() throws {
        let folder = root.appendingPathComponent("Mac")
        let entries = MacSync.entries(for: .init(id: UUID(), capturedAt: Date(), originalExtensions: ["heic"], developedVersion: nil))
        let src = try makeFile("a.heic", bytes: 50_000, seed: 3)
        let replies = try transfer([(entries[0], src)], to: MacSync.Receiver(folder: folder)) { wire in
            // Flip one byte in the middle of the file's data.
            wire[wire.count / 2] ^= 0xFF
        }
        XCTAssertEqual(replies.last?.kind, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(entries[0].path).path))
        XCTAssertTrue(MacSync.Receiver.loadIndex(folder).devices.isEmpty)
    }

    func testAChangedLookReplacesTheDevelopedFile() throws {
        let folder = root.appendingPathComponent("Mac")
        let id = UUID(), date = Date()
        let v1 = MacSync.entries(for: .init(id: id, capturedAt: date, originalExtensions: [], developedVersion: "1"))[0]
        let v2 = MacSync.entries(for: .init(id: id, capturedAt: date, originalExtensions: [], developedVersion: "2"))[0]
        _ = try transfer([(v1, try makeFile("one.tif", bytes: 1000, seed: 1))], to: MacSync.Receiver(folder: folder))
        let second = try makeFile("two.tif", bytes: 2000, seed: 2)
        let replies = try transfer([(v2, second)], to: MacSync.Receiver(folder: folder))
        XCTAssertEqual(replies.last?.kind, .stored)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(v2.path)), try Data(contentsOf: second))
        XCTAssertEqual(MacSync.Receiver.loadIndex(folder).devices["phone-1"]?[v2.id]?.version, "2")
    }

    func testAFileDeletedOnTheMacIsSentAgain() throws {
        let folder = root.appendingPathComponent("Mac")
        let entry = MacSync.entries(for: .init(id: UUID(), capturedAt: Date(), originalExtensions: ["dng"], developedVersion: nil))[0]
        _ = try transfer([(entry, try makeFile("a.dng", bytes: 4000, seed: 5))], to: MacSync.Receiver(folder: folder))
        try FileManager.default.removeItem(at: folder.appendingPathComponent(entry.path))
        let inv = try MacSync.Receiver(folder: folder).handle(.message(.hello(deviceID: "phone-1", deviceName: "x"))).first?.entries ?? ["?": "?"]
        XCTAssertEqual(MacSync.plan([entry], inventory: inv), [entry])
    }

    func testAPathOutsideTheFolderIsRefused() throws {
        let folder = root.appendingPathComponent("Mac")
        let bad = MacSync.Entry(id: "x/original/1", version: "1", path: "../escape.dng", photoID: UUID())
        let replies = try transfer([(bad, try makeFile("e.dng", bytes: 100, seed: 1))], to: MacSync.Receiver(folder: folder))
        XCTAssertEqual(replies.last?.kind, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.dng").path))
    }

    func testAnOldOrStrangeIPhoneIsTurnedAway() throws {
        let r = MacSync.Receiver(folder: root)
        var old = MacSync.Message.hello(deviceID: "p", deviceName: "x")
        old.protocolVersion = 0
        XCTAssertEqual(try r.handle(.message(old)).first?.kind, .failed)
        XCTAssertEqual(try r.handle(.message(MacSync.Message(kind: .file, entry: "e", version: "1", path: "a.dng", size: 1))).first?.kind, .failed)
        var reader = MacSync.Reader()
        XCTAssertThrowsError(try reader.feed(Data([0x7f, 0xff, 0xff, 0xff])))
        var reader2 = MacSync.Reader()
        XCTAssertThrowsError(try reader2.feed(Data([0, 0, 0, 2]) + Data("{x".utf8)))
    }

    // MARK: Pairing

    func testPairingLinkRoundTripsAndRejectsWeakKeys() throws {
        let key = Data((0..<32).map { UInt8($0 * 7 % 256) })
        let p = MacSync.Pairing(macID: "mac-123", macName: "Studio Mac", key: key)
        XCTAssertEqual(p.url.scheme, "cature")
        XCTAssertEqual(MacSync.Pairing(url: p.url), p)
        XCTAssertNil(MacSync.Pairing(url: URL(string: "cature://pair-mac?id=m&key=AAAA")!))
        XCTAssertNil(MacSync.Pairing(url: URL(string: "cature://camera")!))
    }
}
