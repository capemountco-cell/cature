import Foundation

/// Picking photographs by dragging a finger across them, as in Photos.
///
/// The drag starts on one tile (the anchor) and is now over another. Every tile between the two, in
/// reading order (top to bottom, then left to right), takes the drag's mode: picked, or unpicked if the
/// drag began on a photograph that was already picked. Tiles that fall out of the range as the finger
/// moves back return to how they were before the drag.
public struct PaintSelection<ID: Hashable> {
    public enum Mode: Sendable { case pick, unpick }

    public let mode: Mode
    /// Tiles in reading order.
    public let order: [ID]
    private let frames: [ID: Masonry.Frame]
    private let before: Set<ID>
    private let anchor: Int
    public private(set) var current: Int

    /// - Parameters:
    ///   - tiles: every tile on the board with its frame.
    ///   - anchor: the tile the drag began on.
    ///   - selection: what was picked before the drag.
    ///   - mode: forced mode; by default the opposite of the anchor's state.
    public init?(tiles: [(id: ID, frame: Masonry.Frame)], anchor: ID, selection: Set<ID>, mode: Mode? = nil) {
        let sorted = Self.readingOrder(tiles)
        guard let a = sorted.firstIndex(of: anchor) else { return nil }
        order = sorted
        frames = Dictionary(tiles.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        before = selection
        self.anchor = a
        current = a
        self.mode = mode ?? (selection.contains(anchor) ? .unpick : .pick)
    }

    /// Top to bottom, then left to right. Tiles whose tops are within a few points share a row.
    public static func readingOrder(_ tiles: [(id: ID, frame: Masonry.Frame)]) -> [ID] {
        tiles.sorted { l, r in
            if abs(l.frame.y - r.frame.y) > 4 { return l.frame.y < r.frame.y }
            return l.frame.x < r.frame.x
        }.map(\.id)
    }

    /// The tile under a point, if any.
    public func tile(at x: Double, _ y: Double) -> ID? {
        frames.first { $0.value.contains(x, y) }?.key
    }

    /// Moves the drag's end to the tile under the point. Returns true when the range changed.
    /// A point over a gap leaves the range as it was.
    @discardableResult
    public mutating func move(to x: Double, _ y: Double) -> Bool {
        guard let id = tile(at: x, y), let i = order.firstIndex(of: id), i != current else { return false }
        current = i
        return true
    }

    /// The tiles the drag covers now, anchor and end included.
    public var range: ClosedRange<Int> { min(anchor, current)...max(anchor, current) }

    /// The selection as it stands with the drag where it is.
    public var selection: Set<ID> {
        var out = before
        let covered = order[range]
        switch mode {
        case .pick: out.formUnion(covered)
        case .unpick: out.subtract(covered)
        }
        return out
    }
}
