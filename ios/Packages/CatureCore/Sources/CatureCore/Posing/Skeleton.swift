import Foundation

/// The joints a pose is made of. Left and right are the person's own, not the screen's.
public enum BodyJoint: String, CaseIterable, Codable, Sendable {
    case head, neck
    case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

    /// The same joint on the other side of the body.
    public var opposite: BodyJoint {
        switch self {
        case .head: return .head
        case .neck: return .neck
        case .leftShoulder: return .rightShoulder
        case .rightShoulder: return .leftShoulder
        case .leftElbow: return .rightElbow
        case .rightElbow: return .leftElbow
        case .leftWrist: return .rightWrist
        case .rightWrist: return .leftWrist
        case .leftHip: return .rightHip
        case .rightHip: return .leftHip
        case .leftKnee: return .rightKnee
        case .rightKnee: return .leftKnee
        case .leftAnkle: return .rightAnkle
        case .rightAnkle: return .leftAnkle
        }
    }
}

/// A point in pose space: y runs down from 0 at the top of the frame to 1 at the bottom, and x uses
/// the same unit, so angles and lengths mean the same across and down. For a built-in pose the frame
/// is a portrait 3:4 picture, x from 0 to 0.75.
public struct BodyPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// One person's pose: where each joint is. A joint the camera can't see is simply absent.
public struct Skeleton: Codable, Equatable, Sendable {
    public var joints: [BodyJoint: BodyPoint]

    public init(_ joints: [BodyJoint: BodyPoint]) { self.joints = joints }

    public subscript(_ j: BodyJoint) -> BodyPoint? { joints[j] }

    /// The middle of the hips, or of whichever hip is visible.
    public var hipCentre: BodyPoint? {
        switch (joints[.leftHip], joints[.rightHip]) {
        case let (l?, r?): return BodyPoint((l.x + r.x) / 2, (l.y + r.y) / 2)
        case let (l?, nil): return l
        case let (nil, r?): return r
        default: return nil
        }
    }

    /// The pose seen in a mirror: reflected across `axis` (x = axis stays put). The joints keep their
    /// names, so a raised left arm is still the left arm, now on the other side of the picture.
    public func mirrored(around axis: Double) -> Skeleton {
        Skeleton(joints.mapValues { BodyPoint(2 * axis - $0.x, $0.y) })
    }

    /// Left and right labels swapped, points unchanged. A body detector reading a mirrored picture
    /// names the sides as if it were a direct view; this puts the person's own sides back.
    public func swappingSides() -> Skeleton {
        var out: [BodyJoint: BodyPoint] = [:]
        for (j, p) in joints { out[j.opposite] = p }
        return Skeleton(out)
    }

    /// Smallest box around every joint.
    public var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        guard !joints.isEmpty else { return nil }
        let xs = joints.values.map(\.x), ys = joints.values.map(\.y)
        return (xs.min()!, ys.min()!, xs.max()!, ys.max()!)
    }

    /// Moved and scaled so the whole body fits a box of `width` × 1 with a margin, standing on the
    /// same spot it stood in the original. Used for poses made from photographs.
    public func fitted(width: Double, margin: Double = 0.06) -> Skeleton {
        guard let b = bounds else { return self }
        let w = max(b.maxX - b.minX, 1e-6), h = max(b.maxY - b.minY, 1e-6)
        let s = min((width - 2 * margin) / w, (1 - 2 * margin) / h)
        let ox = (width - w * s) / 2 - b.minX * s
        let oy = (1 - margin) - b.maxY * s
        return Skeleton(joints.mapValues { BodyPoint($0.x * s + ox, $0.y * s + oy) })
    }
}

/// The limbs compared when matching a pose: each runs from one joint to another.
public enum Limb: String, CaseIterable, Codable, Sendable {
    case torso
    case leftUpperArm, leftForearm, rightUpperArm, rightForearm
    case leftThigh, leftShin, rightThigh, rightShin

    public var joints: (BodyJoint, BodyJoint) {
        switch self {
        case .torso: return (.neck, .neck)   // special: neck to the middle of the hips
        case .leftUpperArm: return (.leftShoulder, .leftElbow)
        case .leftForearm: return (.leftElbow, .leftWrist)
        case .rightUpperArm: return (.rightShoulder, .rightElbow)
        case .rightForearm: return (.rightElbow, .rightWrist)
        case .leftThigh: return (.leftHip, .leftKnee)
        case .leftShin: return (.leftKnee, .leftAnkle)
        case .rightThigh: return (.rightHip, .rightKnee)
        case .rightShin: return (.rightKnee, .rightAnkle)
        }
    }

    /// A forearm or shin: the part further from the body.
    public var isOuter: Bool {
        switch self {
        case .leftForearm, .rightForearm, .leftShin, .rightShin: return true
        default: return false
        }
    }

    /// Direction of the limb in degrees: 0 points straight down the picture, 90 to the right,
    /// 180 straight up, -90 to the left.
    public func angle(in s: Skeleton) -> Double? {
        let a: BodyPoint?, b: BodyPoint?
        if self == .torso { a = s.hipCentre; b = s[.neck] } else { a = s[joints.0]; b = s[joints.1] }
        guard let p = a, let q = b else { return nil }
        let dx = q.x - p.x, dy = q.y - p.y
        guard dx * dx + dy * dy > 1e-10 else { return nil }
        return atan2(dx, dy) * 180 / .pi
    }
}
