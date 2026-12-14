import XCTest
@testable import CatureCore

final class PortraitLightTests: XCTestCase {
    typealias PL = PortraitLight

    /// A measured face; `lit` and `shadow` are the left and right cheeks, everything else even unless given.
    func sample(left: Double, right: Double, leftUnderEye: Double? = nil, rightUnderEye: Double? = nil,
                leftBridge: Double? = nil, rightBridge: Double? = nil, noseTip: Double = 0.3, underNose: Double = 0.3,
                chin: Double = 0.3, underChin: Double? = 0.3, leftEdge: Double? = nil, rightEdge: Double? = nil,
                background: Double? = 0.1, width: Double = 1) -> PL.Sample {
        PL.Sample(leftCheek: left, rightCheek: right,
                  leftUnderEye: leftUnderEye ?? left, rightUnderEye: rightUnderEye ?? right,
                  leftBridge: leftBridge ?? left, rightBridge: rightBridge ?? right,
                  noseTip: noseTip, underNose: underNose, chin: chin, underChin: underChin, forehead: max(left, right),
                  leftEdge: leftEdge ?? left, rightEdge: rightEdge ?? right, background: background, leftToRightWidth: width)
    }

    func testEvenLightIsFlat() {
        let r = PL.read(sample(left: 0.3, right: 0.28))
        XCTAssertEqual(r?.pattern, .flat)
        XCTAssertEqual(r?.side, .front)
    }

    func testHighFrontLightWithAShadowUnderTheNoseIsButterfly() {
        let r = PL.read(sample(left: 0.3, right: 0.3, noseTip: 0.4, underNose: 0.1, chin: 0.3, underChin: 0.05))
        XCTAssertEqual(r?.pattern, .butterfly)
        XCTAssertEqual(r?.side, .above)
    }

    func testButterflyWithFillFromBelowIsClamshell() {
        let r = PL.read(sample(left: 0.3, right: 0.3, noseTip: 0.4, underNose: 0.1, chin: 0.3, underChin: 0.25))
        XCTAssertEqual(r?.pattern, .clamshell)
    }

    func testOneToTwoStopsWithoutATriangleOrNoseShadowIsLoop() {
        // About 2:1, the bridge of the nose lit on both sides.
        let r = PL.read(sample(left: 0.4, right: 0.19, leftBridge: 0.4, rightBridge: 0.35))
        XCTAssertEqual(r?.pattern, .loop)
        XCTAssertEqual(r?.side, .left)
        XCTAssertEqual(r?.ratioText, "1:2")
    }

    func testALitTriangleUnderTheShadowEyeIsRembrandt() {
        let r = PL.read(sample(left: 0.4, right: 0.08, rightUnderEye: 0.25, leftBridge: 0.4, rightBridge: 0.05))
        XCTAssertEqual(r?.pattern, .rembrandt)
        XCTAssertEqual(r?.ratioText, "1:5")
    }

    func testShadowDownTheNoseWithNoTriangleIsSplit() {
        let r = PL.read(sample(left: 0.4, right: 0.02, leftBridge: 0.4, rightBridge: 0.02))
        XCTAssertEqual(r?.pattern, .split)
        XCTAssertEqual(r?.ratioText, "1:8+")
        XCTAssertEqual(r?.side, .left)
    }

    func testSplitWithTheShadowSideLiftedIsSplitWithFill() {
        let r = PL.read(sample(left: 0.4, right: 0.13, leftBridge: 0.4, rightBridge: 0.13))
        XCTAssertEqual(r?.pattern, .splitWithFill)
    }

    func testMirroredLightReadsTheSamePatternFromTheOtherSide() {
        let a = PL.read(sample(left: 0.4, right: 0.08, rightUnderEye: 0.25, leftBridge: 0.4, rightBridge: 0.05))
        let b = PL.read(sample(left: 0.08, right: 0.4, leftUnderEye: 0.25, leftBridge: 0.05, rightBridge: 0.4))
        XCTAssertEqual(a?.pattern, b?.pattern)
        XCTAssertEqual(b?.side, .right)
    }

    func testBroadAndShortFollowWhichSideOfATurnedFaceIsLit() {
        // The left half looks wider: that side faces the camera.
        let broad = PL.read(sample(left: 0.4, right: 0.19, leftBridge: 0.4, rightBridge: 0.35, width: 1.5))
        let short = PL.read(sample(left: 0.19, right: 0.4, leftBridge: 0.35, rightBridge: 0.4, width: 1.5))
        let square = PL.read(sample(left: 0.4, right: 0.19, leftBridge: 0.4, rightBridge: 0.35, width: 1.1))
        XCTAssertEqual(broad?.broad, true)
        XCTAssertEqual(short?.broad, false)
        XCTAssertNil(square?.broad)
        XCTAssertTrue(short?.detail.contains("short") ?? false)
    }

    func testABrightOutlineIsARimLight() {
        let r = PL.read(sample(left: 0.4, right: 0.05, leftBridge: 0.4, rightBridge: 0.05, rightEdge: 0.3))
        XCTAssertEqual(r?.rimLight, true)
        XCTAssertEqual(PL.read(sample(left: 0.4, right: 0.05))?.rimLight, false)
    }

    func testBackgroundDecidesHighAndLowKey() {
        XCTAssertEqual(PL.read(sample(left: 0.3, right: 0.3, background: 0.8))?.key, .high)
        XCTAssertEqual(PL.read(sample(left: 0.3, right: 0.3, background: 0.01))?.key, .low)
        XCTAssertEqual(PL.read(sample(left: 0.3, right: 0.3, background: 0.2))?.key, .normal)
        XCTAssertEqual(PL.read(sample(left: 0.3, right: 0.3, background: nil))?.key, .normal)
    }

    func testABlackOrBlownFaceIsNotRead() {
        XCTAssertNil(PL.read(sample(left: 0.002, right: 0.001, noseTip: 0.001, underNose: 0.001)))
        XCTAssertNil(PL.read(sample(left: 0.99, right: 0.98, noseTip: 0.99)))
    }

    func testDramaticLightKeepsItsShadowsAndFlatLightGetsShape() {
        let rembrandt = PL.Reading(pattern: .rembrandt, ratioStops: 2, side: .left, broad: nil, rimLight: false, key: .normal)
        let flat = PL.Reading(pattern: .flat, ratioStops: 0.1, side: .front, broad: nil, rimLight: false, key: .normal)
        let clam = PL.Reading(pattern: .clamshell, ratioStops: 0.1, side: .above, broad: nil, rimLight: false, key: .normal)
        XCTAssertLessThan(PL.edits(for: rembrandt).shadows, 0)
        XCTAssertGreaterThan(PL.edits(for: flat).contrast, 0)
        XCTAssertEqual(PL.edits(for: clam), EditParameters())
        // Every adjustment stays small: the film decides the look.
        for p in PL.Pattern.allCases {
            let e = PL.edits(for: PL.Reading(pattern: p, ratioStops: 1, side: .left, broad: nil, rimLight: false, key: .low))
            XCTAssertLessThanOrEqual(abs(e.shadows) + abs(e.contrast) + abs(e.blacks) + abs(e.highlights), 0.3)
        }
    }

    // MARK: Measuring a picture

    /// A grey picture with a face: eyes at (80,100) and (120,100) in a 200×260 frame.
    let face = PL.Face(leftEye: PL.Point(0.4, 100.0 / 260), rightEye: PL.Point(0.6, 100.0 / 260),
                       noseTip: PL.Point(0.5, 130.0 / 260), mouth: PL.Point(0.5, 150.0 / 260),
                       chin: PL.Point(0.5, 180.0 / 260), leftEdgeX: 0.32, rightEdgeX: 0.68)

    func plane(_ value: (Int, Int) -> UInt8) -> PL.Plane {
        var bytes = [UInt8](repeating: 0, count: 200 * 260)
        for y in 0..<260 { for x in 0..<200 { bytes[y * 200 + x] = value(x, y) } }
        return PL.Plane(width: 200, height: 260, bytes: bytes)
    }

    func testAPictureLitFromTheLeftWithTheShadowDownTheNoseReadsAsSplit() throws {
        let p = plane { x, _ in x < 100 ? 200 : 25 }
        let s = try XCTUnwrap(PL.sample(p, face: face))
        XCTAssertGreaterThan(s.leftCheek, s.rightCheek * 8)
        XCTAssertEqual(PL.read(s)?.pattern, .split)
        XCTAssertEqual(PL.read(s)?.side, .left)
    }

    func testAPictureWithALitPatchUnderTheShadowEyeReadsAsRembrandt() throws {
        // Shadow side dark, but a bright patch on the cheekbone just under the right eye.
        let p = plane { x, y in
            if x < 100 { return 200 }
            let dx = x - 115, dy = y - 118
            return dx * dx + dy * dy <= 36 ? 170 : 25
        }
        let s = try XCTUnwrap(PL.sample(p, face: face))
        XCTAssertEqual(PL.read(s)?.pattern, .rembrandt)
    }

    func testAnEvenlyLitPictureReadsAsFlat() throws {
        let s = try XCTUnwrap(PL.sample(plane { _, _ in 150 }, face: face))
        XCTAssertEqual(PL.read(s)?.pattern, .flat)
    }

    func testAFaceTooSmallOrOffThePictureIsNotMeasured() {
        let tiny = PL.Face(leftEye: PL.Point(0.5, 0.5), rightEye: PL.Point(0.51, 0.5), noseTip: PL.Point(0.505, 0.51),
                           mouth: PL.Point(0.505, 0.52), chin: PL.Point(0.505, 0.53), leftEdgeX: 0.49, rightEdgeX: 0.52)
        XCTAssertNil(PL.sample(plane { _, _ in 150 }, face: tiny))
        var edge = face
        edge.leftEye.y = 0.02; edge.rightEye.y = 0.02
        XCTAssertNil(PL.sample(plane { _, _ in 150 }, face: edge))
    }

    // MARK: Steadiness

    func testANewPatternMustBeSeenTwiceAndAMissedFaceClearsAfterTwo() {
        var f = PortraitLightFilter()
        let loop = PL.Reading(pattern: .loop, ratioStops: 1, side: .left, broad: nil, rimLight: false, key: .normal)
        let split = PL.Reading(pattern: .split, ratioStops: 3, side: .left, broad: nil, rimLight: false, key: .normal)
        XCTAssertTrue(f.update(loop))
        XCTAssertFalse(f.update(split))
        XCTAssertEqual(f.current?.pattern, .loop)
        XCTAssertTrue(f.update(split))
        XCTAssertEqual(f.current?.pattern, .split)
        XCTAssertFalse(f.update(nil))
        XCTAssertNotNil(f.current)
        XCTAssertTrue(f.update(nil))
        XCTAssertNil(f.current)
    }
}
