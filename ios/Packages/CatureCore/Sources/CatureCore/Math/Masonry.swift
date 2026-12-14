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
}
