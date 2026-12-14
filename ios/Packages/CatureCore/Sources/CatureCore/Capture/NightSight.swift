import Foundation

/// Decides how long the viewfinder may expose each frame when the scene is very dark.
///
/// A sensor at its highest ISO is noisy. Letting each frame gather light for longer is the
/// one way to get a brighter picture with less noise rather than more, at the cost of a
/// slower viewfinder. Levels: 0 is normal, 1 is dim, 2 is near darkness.
public enum NightSight {
    public static let maxLevel = 2

    /// Longest exposure per viewfinder frame at each level, in seconds. `nil` leaves the camera's default.
    public static func frameSeconds(level: Int) -> Double? {
        switch level {
        case 1: return 1.0 / 8.0
        case 2: return 1.0 / 3.0
        default: return nil
        }
    }

    /// How much of the previous viewfinder picture is kept when a new frame arrives.
    /// Averaging frames removes the remaining grain; slower levels keep less so movement doesn't smear for long.
    public static func frameBlend(level: Int) -> Double {
        switch level {
        case 1: return 0.6
        case 2: return 0.5
        default: return 0
        }
    }

    /// The level to use next. `isoFraction` is the current ISO as a fraction of the sensor's maximum.
    /// The step-down thresholds sit well below what stepping down would cause, so the level never flickers.
    public static func nextLevel(current: Int, isoFraction: Double) -> Int {
        let level = min(max(current, 0), maxLevel)
        if isoFraction >= 0.8 { return min(level + 1, maxLevel) }
        switch level {
        case 2: return isoFraction < 0.2 ? 1 : 2
        case 1: return isoFraction < 0.12 ? 0 : 1
        default: return 0
        }
    }
}
