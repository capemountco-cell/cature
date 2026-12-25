import XCTest
@testable import CatureCore

final class PaintSelectionTests: XCTestCase {
    /// Six portrait photographs on a three-column board 390 points wide, 3 points apart.
    private func board(_ count: Int = 6) -> [(id: Int, frame: Masonry.Frame)] {
        let frames = Masonry.frames(aspects: Array(repeating: 0.75, count: count), count: 3, width: 390, gap: 3)
        return frames.enumerated().map { ($0.offset, $0.element) }
    }

    func testFramesMatchTheLibraryLayout() {
        let f = Masonry.frames(aspects: [0.75, 0.75, 0.75, 1.5], count: 3, width: 390, gap: 3)
        let w = (390.0 - 4 * 3) / 3
        XCTAssertEqual(f[0], Masonry.Frame(x: 3, y: 0, width: w, height: w / 0.75))
        XCTAssertEqual(f[1].x, 3 + w + 3, accuracy: 1e-9)
        XCTAssertEqual(f[2].maxX, 387, accuracy: 1e-9)
        // The fourth drops under the first column, below a 3 pt gap.
        XCTAssertEqual(f[3].x, 3)
        XCTAssertEqual(f[3].y, w / 0.75 + 3, accuracy: 1e-9)
        XCTAssertEqual(f[3].height, w / 1.5, accuracy: 1e-9)
    }

    func testReadingOrderGoesAcrossThenDown() {
        XCTAssertEqual(PaintSelection.readingOrder(board()), [0, 1, 2, 3, 4, 5])
    }

    func testDraggingAcrossARowPicksEachPhotograph() {
        let tiles = board()
        var p = PaintSelection(tiles: tiles, anchor: 0, selection: [])!
        XCTAssertEqual(p.mode, .pick)
        XCTAssertEqual(p.selection, [0])
        let mid = tiles[2].frame
        XCTAssertTrue(p.move(to: mid.x + 10, mid.y + 10))
        XCTAssertEqual(p.selection, [0, 1, 2])
    }

    func testDraggingDownPicksEverythingBetween() {
        let tiles = board()
        var p = PaintSelection(tiles: tiles, anchor: 1, selection: [])!
        let below = tiles[4].frame
        p.move(to: below.x + 5, below.y + 5)
        XCTAssertEqual(p.selection, [1, 2, 3, 4])
    }

    func testMovingBackRestoresWhatWasThereBefore() {
        let tiles = board()
        var p = PaintSelection(tiles: tiles, anchor: 0, selection: [5])!
        p.move(to: tiles[3].frame.x + 1, tiles[3].frame.y + 1)
        XCTAssertEqual(p.selection, [0, 1, 2, 3, 5])
        p.move(to: tiles[1].frame.x + 1, tiles[1].frame.y + 1)
        XCTAssertEqual(p.selection, [0, 1, 5])
    }

    func testStartingOnAPickedPhotographUnpicks() {
        let tiles = board()
        var p = PaintSelection(tiles: tiles, anchor: 0, selection: [0, 1, 2, 3])!
        XCTAssertEqual(p.mode, .unpick)
        p.move(to: tiles[1].frame.x + 1, tiles[1].frame.y + 1)
        XCTAssertEqual(p.selection, [2, 3])
    }

    func testHoldToStartAlwaysPicks() {
        let p = PaintSelection(tiles: board(), anchor: 0, selection: [0], mode: .pick)!
        XCTAssertEqual(p.mode, .pick)
        XCTAssertEqual(p.selection, [0])
    }

    func testAGapLeavesTheRangeAlone() {
        let tiles = board()
        var p = PaintSelection(tiles: tiles, anchor: 0, selection: [])!
        p.move(to: tiles[1].frame.x + 1, 1)
        // The 3 pt gap between columns one and two.
        XCTAssertFalse(p.move(to: tiles[1].frame.maxX + 1, 10))
        XCTAssertEqual(p.selection, [0, 1])
    }

    func testAnUnknownAnchorStartsNothing() {
        XCTAssertNil(PaintSelection(tiles: board(), anchor: 99, selection: []))
    }
}
