import Foundation

/// A pinboard layout: photographs keep their own shape and drop into whichever column is shortest,
/// so columns end close to level and nothing is cropped to fit a grid.
public enum Masonry {
    /// The shape used for a photograph whose size is not known yet (portrait 3:4).
    public static let fallbackAspect = 0.75
    /// Shapes outside this range (long panoramas, slivers) are shown at the limit and filled.
    public static let aspectRange: ClosedRange<Double> = 0.5...2.0

    /// Width / height for a tile, from a photograph's pixel size.
    public static func aspect(width: Int, height: Int) -> Double {
        guard width > 0, height > 0 else { return fallbackAspect }
        let a = Double(width) / Double(height)
        return min(max(a, aspectRange.lowerBound), aspectRange.upperBound)
    }

    /// Assigns items, in order, to `columns` columns. Each item's height is `1 / aspect` of a
    /// column's width; `gap` is in column widths. Returns the item indices for each column, in order.
    public static func columns(aspects: [Double], count: Int, gap: Double = 0) -> [[Int]] {
        let n = max(1, count)
        var result = Array(repeating: [Int](), count: n)
        var heights = Array(repeating: 0.0, count: n)
        for (i, raw) in aspects.enumerated() {
            let a = raw.isFinite && raw > 0 ? min(max(raw, aspectRange.lowerBound), aspectRange.upperBound) : fallbackAspect
            // The first shortest column wins ties, so a fresh board fills left to right.
            var c = 0
            for k in 1..<n where heights[k] < heights[c] - 1e-9 { c = k }
            result[c].append(i)
            heights[c] += 1 / a + gap
        }
        return result
    }

    /// A tile's place on the board, in points.
    public struct Frame: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
        public var maxX: Double { x + width }
        public var maxY: Double { y + height }
        public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px < maxX && py >= y && py < maxY }
    }

    /// Where each item sits on a board `width` points wide, with `gap` points between and around the
    /// columns and between tiles: the same placement as `columns` with no gap, as the library draws it.
    /// Indexed like `aspects`.
    public static func frames(aspects: [Double], count: Int, width: Double, gap: Double) -> [Frame] {
        let n = max(1, count)
        let lanes = columns(aspects: aspects, count: n)
        let columnWidth = max(0, (width - Double(n + 1) * gap) / Double(n))
        var out = Array(repeating: Frame(x: 0, y: 0, width: 0, height: 0), count: aspects.count)
        for (lane, items) in lanes.enumerated() {
            var y = 0.0
            let x = gap + Double(lane) * (columnWidth + gap)
            for i in items {
                let raw = aspects[i]
                let a = raw.isFinite && raw > 0 ? min(max(raw, aspectRange.lowerBound), aspectRange.upperBound) : fallbackAspect
                let h = columnWidth / a
                out[i] = Frame(x: x, y: y, width: columnWidth, height: h)
                y += h + gap
            }
        }
        return out
    }
}
