import XCTest
@testable import CatureCore

final class MasonryTests: XCTestCase {
    func testEveryPhotographAppearsOnceInOrderWithinItsColumn() {
        let aspects = [0.75, 1.333, 0.75, 0.5625, 1, 0.75, 1.333, 0.75, 1.778, 1]
        let cols = Masonry.columns(aspects: aspects, count: 2, gap: 0.02)
        XCTAssertEqual(cols.flatMap { $0 }.sorted(), Array(0..<aspects.count))
        for c in cols { XCTAssertEqual(c, c.sorted()) }
    }

    func testThreePhotographsSitSideBySideInOneRow() {
        // The library's layout: three columns, so the first three portraits fill one row.
        XCTAssertEqual(Masonry.columns(aspects: [0.75, 0.75, 0.75], count: 3, gap: 0.02), [[0], [1], [2]])
        XCTAssertEqual(Masonry.columns(aspects: [0.75, 0.75, 0.75, 0.75], count: 3), [[0, 3], [1], [2]])
    }

    func testShortestColumnTakesTheNextPhotograph() {
        // A tall portrait on the left leaves the right shorter, so the next two go right.
        let cols = Masonry.columns(aspects: [0.5, 2, 2], count: 2)
        XCTAssertEqual(cols, [[0], [1, 2]])
    }

    func testColumnsEndCloseToLevel() {
        let aspects = (0..<60).map { [0.75, 1.333, 1, 0.5625][$0 % 4] }
        let cols = Masonry.columns(aspects: aspects, count: 2)
        let h = cols.map { $0.reduce(0.0) { $0 + 1 / aspects[$1] } }
        XCTAssertLessThanOrEqual(abs(h[0] - h[1]), 1 / 0.5625)
    }

    func testUnknownAndExtremeShapesAreHeldToSensibleTiles() {
        XCTAssertEqual(Masonry.aspect(width: 0, height: 0), Masonry.fallbackAspect)
        XCTAssertEqual(Masonry.aspect(width: 4000, height: 3000), 4000.0 / 3000.0, accuracy: 1e-9)
        XCTAssertEqual(Masonry.aspect(width: 12000, height: 2000), 2.0)
        XCTAssertEqual(Masonry.aspect(width: 500, height: 4000), 0.5)
        XCTAssertEqual(Masonry.columns(aspects: [.nan, 0, -1], count: 2).flatMap { $0 }.count, 3)
        XCTAssertEqual(Masonry.columns(aspects: [], count: 2), [[], []])
        XCTAssertEqual(Masonry.columns(aspects: [1, 1], count: 0), [[0, 1]])
    }
}
