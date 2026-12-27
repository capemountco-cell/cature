import XCTest
@testable import Cature

/// Capture must never end the app: refused camera calls are caught and zoom stays in range.
final class CaptureSafetyTests: XCTestCase {
    func testObjectiveCExceptionsAreCaughtInsteadOfCrashing() {
        let e = ObjC.attempt { NSException(name: .invalidArgumentException, reason: "refused", userInfo: nil).raise() }
        XCTAssertEqual(e?.name, .invalidArgumentException)
        XCTAssertEqual(e?.reason, "refused")
        var ran = false
        XCTAssertNil(ObjC.attempt { ran = true })
        XCTAssertTrue(ran)
    }

    func testAnAVFoundationRangeErrorIsCaught() {
        // The same kind of exception AVFoundation raises for an out-of-range request.
        let e = ObjC.attempt { _ = (NSArray() as NSArray).object(at: 3) }
        XCTAssertEqual(e?.name, .rangeException)
    }

    func testZoomIsAlwaysInsideTheCamerasRange() {
        XCTAssertEqual(CameraEngine.clampZoom(8, min: 1, max: 5), 5)
        XCTAssertEqual(CameraEngine.clampZoom(0.2, min: 1, max: 5), 1)
        XCTAssertEqual(CameraEngine.clampZoom(2.5, min: 1, max: 5), 2.5)
        XCTAssertEqual(CameraEngine.clampZoom(.nan, min: 1, max: 5), 1)
        XCTAssertEqual(CameraEngine.clampZoom(.infinity, min: 1, max: 5), 1)
        // A stale or broken range never produces a value the device would reject.
        XCTAssertEqual(CameraEngine.clampZoom(3, min: 2, max: 1), 2)
        XCTAssertEqual(CameraEngine.clampZoom(3, min: 0, max: .nan), 1)
    }
}
