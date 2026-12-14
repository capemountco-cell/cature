import XCTest
import SwiftData
import UIKit
import CatureCore
@testable import Cature

/// Library behaviour: originals are kept, film rolls hide and reveal frames, recipes round-trip.
@MainActor
final class LibraryTests: XCTestCase {
    private var root: URL!
    private var darkroom: Darkroom!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("cature-tests-\(UUID().uuidString)")
        darkroom = Darkroom(container: CatureSchema.makeContainer(inMemory: true), store: PhotoStore(root: root))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func jpeg() throws -> Data {
        // Scale 1 so the file is 64 x 48 pixels whatever the simulator's screen scale is.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format)
        let image = renderer.image { ctx in
            UIColor.orange.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
    }

    private func capture() throws -> CaptureResult {
        CaptureResult(frames: [CapturedFrame(data: try jpeg(), isRAW: false, bias: 0)], format: .processedHEIC, mode: .standard)
    }

    func testBackgroundIngestKeepsTheOriginalByteForByte() async throws {
        let c = try capture()
        let photo = try await darkroom.ingestInBackground(c, profile: ProfileLibrary.defaultProfile, edits: EditParameters(), roll: nil)
        let stored = try Data(contentsOf: darkroom.store.originalURL(photo.originals[0]))
        XCTAssertEqual(stored, c.frames[0].data)
        XCTAssertEqual(photo.captureFormat, .processedHEIC)
    }

    func testIngestKeepsTheOriginalByteForByte() throws {
        let c = try capture()
        let photo = try darkroom.ingest(c, profile: ProfileLibrary.defaultProfile, edits: EditParameters(), roll: nil)
        let stored = try Data(contentsOf: darkroom.store.originalURL(photo.originals[0]))
        XCTAssertEqual(stored, c.frames[0].data)
        XCTAssertTrue(photo.isDeveloped())
        XCTAssertEqual(photo.captureFormat, .processedHEIC)
    }

    func testEditingNeverTouchesTheOriginalAndBumpsTheRenderVersion() throws {
        let photo = try darkroom.ingest(try capture(), profile: ProfileLibrary.defaultProfile, edits: EditParameters(), roll: nil)
        let url = darkroom.store.originalURL(photo.originals[0])
        let before = try Data(contentsOf: url)
        var edits = EditParameters(); edits.exposure = 1
        let other = try XCTUnwrap(ProfileLibrary.profile(id: "bw.press400"))
        darkroom.apply(edits: edits, profile: other, to: photo)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(photo.renderVersion, 2)
        XCTAssertEqual(photo.profile.id, "bw.press400")
        XCTAssertEqual(photo.edits.exposure, 1)
        darkroom.revertToOriginal(photo)
        XCTAssertEqual(photo.profile.id, ProfileLibrary.defaultProfileID)
        XCTAssertEqual(photo.edits.exposure, 0)
    }

    func testRenderFilesWritesPreviewAndThumbnail() throws {
        let photo = try darkroom.ingest(try capture(), profile: ProfileLibrary.defaultProfile, edits: EditParameters(), roll: nil)
        let outcome = Darkroom.renderFiles(darkroom.snapshot(photo), store: darkroom.store)
        XCTAssertNotNil(outcome)
        XCTAssertEqual(outcome?.fullSize.0, 64); XCTAssertEqual(outcome?.fullSize.1, 48)
        XCTAssertTrue(darkroom.store.exists(darkroom.previewURL(photo)))
        XCTAssertTrue(darkroom.store.exists(darkroom.thumbURL(photo)))
    }

    func testOriginalLookDropsTheFilmAndEditsButKeepsTheFraming() throws {
        var edits = EditParameters()
        edits.exposure = 1.5
        edits.crop = CropParameters(x: 0.25, y: 0, width: 0.5, height: 1)
        let photo = try darkroom.ingest(try capture(), profile: ProfileLibrary.defaultProfile, edits: edits, roll: nil)
        let plain = Darkroom.originalLookSnapshot(darkroom.snapshot(photo))
        XCTAssertEqual(plain.profile.id, FilmProfile.neutral.id)
        XCTAssertEqual(plain.edits.exposure, 0)
        XCTAssertEqual(plain.edits.crop, edits.crop.sanitized)

        XCTAssertTrue(Darkroom.renderOriginalLook(darkroom.snapshot(photo), store: darkroom.store))
        let preview = darkroom.originalLookURL(photo, thumb: false)
        XCTAssertTrue(darkroom.store.exists(preview))
        XCTAssertTrue(darkroom.store.exists(darkroom.originalLookURL(photo, thumb: true)))
        XCTAssertNotEqual(preview, darkroom.previewURL(photo))
        let image = try XCTUnwrap(UIImage(contentsOfFile: preview.path))
        XCTAssertEqual(image.size.width * image.scale, 32, accuracy: 1)   // half of the 64 px wide capture

        // A different framing gets its own file; deleting the photograph removes them all.
        XCTAssertNotEqual(Darkroom.originalLookKey(edits.crop), Darkroom.originalLookKey(.identity))
        darkroom.delete([photo])
        XCTAssertFalse(darkroom.store.exists(preview))
    }

    func testCornerDialGeometry() {
        // Right-handed: the corner is bottom-right; a thumb moving up the rim increases the angle.
        let corner = CGPoint(x: 390, y: 844)
        let low = DialMath.angle(of: CGPoint(x: 150, y: 820), corner: corner, leading: false)
        let high = DialMath.angle(of: CGPoint(x: 360, y: 600), corner: corner, leading: false)
        XCTAssertLessThan(low, high)
        // Left-handed mirrors it.
        let mirrored = DialMath.angle(of: CGPoint(x: 240, y: 820), corner: CGPoint(x: 0, y: 844), leading: true)
        XCTAssertEqual(low, mirrored, accuracy: 0.0001)
        XCTAssertGreaterThan(DialMath.advance(0.5, from: low, to: high), 0.5)
        XCTAssertEqual(DialMath.advance(0.95, from: 0, to: 1.5), 1)
        XCTAssertEqual(DialMath.advance(0.05, from: 1.5, to: 0), 0)
        XCTAssertEqual(DialMath.index(for: 0, count: 52), 0)
        XCTAssertEqual(DialMath.spread(index: 0, count: 4, from: 18, to: 80), 18)
        XCTAssertEqual(DialMath.spread(index: 3, count: 4, from: 18, to: 80), 80)
        XCTAssertEqual(DialMath.spread(index: 0, count: 1, from: 14, to: 80), 47)
        XCTAssertEqual(DialMath.index(for: 1, count: 52), 51)
        XCTAssertEqual(DialMath.index(for: DialMath.position(forIndex: 17, count: 52), count: 52), 17)
    }

    func testRollHidesFramesUntilItIsFinished() throws {
        let roll = FilmRollRecord(name: "Test", profileID: "neg.portrait400", length: .twelve, policy: .whenRollCompletes)
        darkroom.context.insert(roll)
        darkroom.load(roll)
        XCTAssertEqual(darkroom.activeRoll?.id, roll.id)
        let photo = try darkroom.ingest(try capture(), profile: roll.profile, edits: roll.edits, roll: roll)
        XCTAssertEqual(roll.exposuresTaken, 1)
        XCTAssertFalse(photo.isDeveloped())
        darkroom.finish(roll)
        XCTAssertTrue(photo.isDeveloped())
        XCTAssertNil(darkroom.activeRoll)
    }

    func testRollFinishesItselfOnTheLastFrameAndDelayedDevelopment() throws {
        let roll = FilmRollRecord(name: "Delay", profileID: "neg.portrait400", length: .twelve, policy: .afterDelay(seconds: 3600))
        darkroom.context.insert(roll)
        darkroom.load(roll)
        var last: PhotoRecord?
        for _ in 0..<12 { last = try darkroom.ingest(try capture(), profile: roll.profile, edits: roll.edits, roll: roll) }
        XCTAssertNotNil(roll.finishedAt)
        XCTAssertFalse(roll.state.canExpose)
        let photo = try XCTUnwrap(last)
        XCTAssertFalse(photo.isDeveloped())
        XCTAssertTrue(photo.isDeveloped(now: Date().addingTimeInterval(3601)))
    }

    func testDeleteRemovesOriginalsFromDisk() throws {
        let photo = try darkroom.ingest(try capture(), profile: ProfileLibrary.defaultProfile, edits: EditParameters(), roll: nil)
        let url = darkroom.store.originalURL(photo.originals[0])
        darkroom.delete([photo])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testRecipeSaveIsIdempotentPerIdentifier() throws {
        var recipe = RecipeLibrary.bundled[0]
        darkroom.save(recipe: recipe)
        recipe.name = "Renamed"
        let record = darkroom.save(recipe: recipe)
        XCTAssertEqual(record.recipe?.name, "Renamed")
        XCTAssertEqual(try darkroom.context.fetch(FetchDescriptor<RecipeRecord>()).count, 1)
    }

    func testImportRejectsFilesThatAreNotImages() {
        XCTAssertThrowsError(try darkroom.importImage(data: Data("not an image".utf8), fileExtension: "jpg", profile: ProfileLibrary.defaultProfile))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: darkroom.store.originals.path))?.count, 0)
    }

    func testCameraRollIsOptIn() {
        let defaults = UserDefaults(suiteName: "cature.tests.\(UUID().uuidString)")!
        XCTAssertFalse(AppSettings(defaults: defaults).saveToPhotosAutomatically, "Photographs must stay inside Silver unless the user opts in")
    }

    func testVolumeButtonShutterSettingPersists() {
        let defaults = UserDefaults(suiteName: "cature.tests.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.volumeButtonsCapture)
        settings.volumeButtonsCapture = false
        XCTAssertFalse(AppSettings(defaults: defaults).volumeButtonsCapture)
    }
}
