import Foundation

/// A figure drawn from a few angles, like an artist's wooden mannequin.
///
/// Angles are in degrees from straight down the picture; positive turns towards the right of the
/// picture. The figure faces the camera, so its left side is on the right of the picture: an arm
/// hanging at the left side is a small positive angle, raised straight up is 180, across the body is
/// negative. `torso` leans the spine (positive: shoulders to the right of the hips), `head` tilts it.
/// Length factors foreshorten a limb that points towards the camera (a seated thigh), and `turn`
/// narrows the shoulders and hips as the body turns side-on (1 faces the camera, 0 is a profile).
public struct PoseFigure: Codable, Equatable, Sendable {
    public var x = 0.375        // middle of the hips, across the 0.75-wide frame
    public var floor = 0.94     // where the feet would be if the figure stood straight
    public var height = 0.8     // full standing height
    public var torso = 0.0, head = 0.0
    public var leftUpperArm = 8.0, leftForearm = 4.0, rightUpperArm = -8.0, rightForearm = -4.0
    public var leftThigh = 3.0, leftShin = 0.0, rightThigh = -3.0, rightShin = 0.0
    public var leftThighLength = 1.0, leftShinLength = 1.0, rightThighLength = 1.0, rightShinLength = 1.0
    public var turn = 1.0
    /// Seated or crouched: the hips drop by this fraction of the height.
    public var drop = 0.0

    public init() {}

    /// Proportions in eighths of the figure's height (one "head").
    private enum P {
        static let hipFromTop = 4.0, spine = 2.6, neckToHead = 0.75
        static let shoulderHalf = 0.9, shoulderDrop = 0.25, hipHalf = 0.5
        static let upperArm = 1.45, forearm = 1.3, thigh = 1.9, shin = 1.85
    }

    public var skeleton: Skeleton {
        let u = height / 8
        func go(_ p: BodyPoint, _ deg: Double, _ len: Double) -> BodyPoint {
            let r = deg * .pi / 180
            return BodyPoint(p.x + sin(r) * len, p.y + cos(r) * len)
        }
        let top = floor - height
        let hip = BodyPoint(x, top + u * P.hipFromTop + height * drop)
        // 180 points straight up; leaning right turns the spine towards 90.
        let neck = go(hip, 180 - torso, u * P.spine)
        let headP = go(neck, 180 - torso - head, u * P.neckToHead)
        // Shoulders and hips sit square to the spine.
        let across = torso * .pi / 180
        let ax = cos(across), ay = sin(across)
        let sw = u * P.shoulderHalf * turn, hw = u * P.hipHalf * turn
        let lsh = BodyPoint(neck.x + ax * sw, neck.y + ay * sw + u * P.shoulderDrop)
        let rsh = BodyPoint(neck.x - ax * sw, neck.y - ay * sw + u * P.shoulderDrop)
        let lhp = BodyPoint(hip.x + ax * hw, hip.y + ay * hw)
        let rhp = BodyPoint(hip.x - ax * hw, hip.y - ay * hw)
        let lel = go(lsh, leftUpperArm, u * P.upperArm), lwr = go(lel, leftForearm, u * P.forearm)
        let rel = go(rsh, rightUpperArm, u * P.upperArm), rwr = go(rel, rightForearm, u * P.forearm)
        let lkn = go(lhp, leftThigh, u * P.thigh * leftThighLength), lan = go(lkn, leftShin, u * P.shin * leftShinLength)
        let rkn = go(rhp, rightThigh, u * P.thigh * rightThighLength), ran = go(rkn, rightShin, u * P.shin * rightShinLength)
        return Skeleton([
            .head: headP, .neck: neck,
            .leftShoulder: lsh, .rightShoulder: rsh, .leftElbow: lel, .rightElbow: rel, .leftWrist: lwr, .rightWrist: rwr,
            .leftHip: lhp, .rightHip: rhp, .leftKnee: lkn, .rightKnee: rkn, .leftAnkle: lan, .rightAnkle: ran,
        ])
    }
}
