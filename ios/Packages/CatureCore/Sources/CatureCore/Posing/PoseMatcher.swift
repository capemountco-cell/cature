import Foundation

/// How closely a person (or a group) matches a pose, and the one thing to change first.
///
/// Matching compares the direction of each limb, so it doesn't matter where in the picture you
/// stand or how far from the camera you are. Limbs the camera can't see are left out.
public enum PoseMatcher {
    public struct Match: Equatable, Sendable {
        /// 0 (nothing like it) to 1 (spot on).
        public var score: Double
        /// Each measured limb's score.
        public var limbs: [Limb: Double]
        /// The limb furthest off, when it is worth mentioning.
        public var worst: Limb?
        /// One plain instruction, such as "Raise your left arm".
        public var hint: String?
    }

    public enum Result: Equatable, Sendable {
        /// Fewer people in view than the pose needs (or nobody, or too little of them visible).
        case waiting(have: Int, need: Int)
        /// Overall match, per-person matches left to right, and the hint for the person furthest off.
        case matched(score: Double, people: [Match], hint: String?)

        public var score: Double? { if case .matched(let s, _, _) = self { return s }; return nil }
    }

    /// Degrees of error that still count as a perfect limb, and the error at which a limb scores 0.
    static let tolerance = 8.0, limit = 48.0
    /// A limb scoring below this is worth a hint.
    static let hintBelow = 0.72
    /// At least this many limbs must be visible to judge a person.
    static let minimumLimbs = 5

    private static let weights: [Limb: Double] = [
        .torso: 1.2, .leftUpperArm: 1, .rightUpperArm: 1, .leftForearm: 0.8, .rightForearm: 0.8,
        .leftThigh: 1, .rightThigh: 1, .leftShin: 0.7, .rightShin: 0.7,
    ]

    /// Signed difference between two directions, in -180...180.
    static func difference(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    static func limbScore(error: Double) -> Double {
        min(1, max(0, 1 - (abs(error) - tolerance) / (limit - tolerance)))
    }

    /// One person against one figure.
    public static func match(target: Skeleton, actual: Skeleton) -> Match? {
        var limbs: [Limb: Double] = [:]
        var total = 0.0, weight = 0.0
        for limb in Limb.allCases {
            guard let t = limb.angle(in: target), let a = limb.angle(in: actual) else { continue }
            let s = limbScore(error: difference(t, a))
            limbs[limb] = s
            let w = weights[limb] ?? 1
            total += s * w; weight += w
        }
        guard limbs.count >= minimumLimbs, weight > 0 else { return nil }
        // The limb furthest off. A hand or foot only wins when it is clearly worse than the arm or leg
        // it hangs from: fixing the upper arm usually brings the hand with it.
        var worst: (limb: Limb, score: Double)?
        for limb in Limb.allCases {
            guard let s = limbs[limb] else { continue }
            let key = s + (limb.isOuter ? 0.08 : 0)
            if worst == nil || key < worst!.score { worst = (limb, key) }
        }
        let hint = worst.flatMap { w in (limbs[w.limb] ?? 1) < hintBelow ? self.hint(for: w.limb, target: target, actual: actual) : nil }
        return Match(score: total / weight, limbs: limbs, worst: hint == nil ? nil : worst?.limb, hint: hint)
    }

    /// Everyone in view against every figure of a pose. People and figures are paired left to right;
    /// with more people than figures, the largest (nearest) are used.
    public static func match(pose figures: [Skeleton], people: [Skeleton]) -> Result {
        let need = figures.count
        let visible = people.filter { $0.hipCentre != nil && $0[.neck] != nil }
        guard visible.count >= need, need > 0 else { return .waiting(have: visible.count, need: need) }
        func size(_ s: Skeleton) -> Double { s.bounds.map { $0.maxY - $0.minY } ?? 0 }
        let chosen = visible.sorted { size($0) > size($1) }.prefix(need).sorted { $0.hipCentre!.x < $1.hipCentre!.x }
        let targets = figures.sorted { ($0.hipCentre?.x ?? 0) < ($1.hipCentre?.x ?? 0) }
        var matches: [Match] = []
        for (t, p) in zip(targets, chosen) {
            guard let m = match(target: t, actual: p) else { return .waiting(have: matches.count, need: need) }
            matches.append(m)
        }
        let score = matches.map(\.score).reduce(0, +) / Double(matches.count)
        let worstIndex = matches.indices.min { matches[$0].score < matches[$1].score }
        var hint = worstIndex.flatMap { matches[$0].hint }
        if let h = hint, let i = worstIndex, need > 1 { hint = "\(position(i, of: need)): \(h.prefix(1).lowercased())\(h.dropFirst())" }
        return .matched(score: score, people: matches, hint: hint)
    }

    /// "On the left", "In the middle", "Second from the left"… as seen in the picture.
    static func position(_ i: Int, of n: Int) -> String {
        if i == 0 { return "On the left" }
        if i == n - 1 { return "On the right" }
        if n == 3 { return "In the middle" }
        return i < n / 2 ? "Second from the left" : (n - 1 - i == 1 ? "Second from the right" : "In the middle")
    }

    // MARK: Hints

    /// The plain words for what to change on one limb.
    static func hint(for limb: Limb, target: Skeleton, actual: Skeleton) -> String? {
        guard let t = limb.angle(in: target), let a = limb.angle(in: actual) else { return nil }
        // "Up" is how much a limb points up the picture; "out" how much it points away from the body's middle.
        func up(_ deg: Double) -> Double { -cos(deg * .pi / 180) }
        func across(_ deg: Double) -> Double { sin(deg * .pi / 180) }
        // Which way is "out" for this side, from where the target's shoulders are.
        let leftIsRight: Bool = {
            if let l = target[.leftShoulder], let r = target[.rightShoulder] { return l.x >= r.x }
            if let l = target[.leftHip], let r = target[.rightHip] { return l.x >= r.x }
            return true
        }()
        let side: String
        let outSign: Double
        switch limb {
        case .leftUpperArm, .leftForearm, .leftThigh, .leftShin: side = "left"; outSign = leftIsRight ? 1 : -1
        case .rightUpperArm, .rightForearm, .rightThigh, .rightShin: side = "right"; outSign = leftIsRight ? -1 : 1
        case .torso:
            // Leaning towards the person's left is towards their left shoulder's side of the picture.
            let d = difference(t, a)   // positive: target turned further towards the right of the picture
            let towardsRightOfPicture = d < 0
            return (towardsRightOfPicture == leftIsRight) ? "Lean to your left" : "Lean to your right"
        }
        let dUp = up(t) - up(a), dOut = (across(t) - across(a)) * outSign
        guard let part = BodyPart(limb) else { return nil }
        let move: Move = abs(dUp) >= abs(dOut) ? (dUp > 0 ? .up : .down) : (dOut > 0 ? .out : .in)
        return phrase(part, side: side, move)
    }

    enum BodyPart: CaseIterable {
        case arm, hand, knee, foot
        init?(_ limb: Limb) {
            switch limb {
            case .leftUpperArm, .rightUpperArm: self = .arm
            case .leftForearm, .rightForearm: self = .hand
            case .leftThigh, .rightThigh: self = .knee
            case .leftShin, .rightShin: self = .foot
            case .torso: return nil
            }
        }
    }

    enum Move: CaseIterable { case up, down, out, `in` }

    /// The words for every hint, in one place, so each can be recorded for the voice guide.
    static func phrase(_ part: BodyPart, side: String, _ move: Move) -> String {
        switch (part, move) {
        case (.arm, .up): return "Raise your \(side) arm"
        case (.arm, .down): return "Lower your \(side) arm"
        case (.arm, .out): return "Move your \(side) elbow out"
        case (.arm, .in): return "Bring your \(side) elbow in"
        case (.hand, .up): return "Raise your \(side) hand"
        case (.hand, .down): return "Lower your \(side) hand"
        case (.hand, .out): return "Move your \(side) hand out"
        case (.hand, .in): return "Bring your \(side) hand in"
        case (.knee, .up): return "Lift your \(side) knee"
        case (.knee, .down): return "Lower your \(side) knee"
        case (.knee, .out): return "Move your \(side) knee out"
        case (.knee, .in): return "Bring your \(side) knee in"
        case (.foot, .up): return "Lift your \(side) foot"
        case (.foot, .down): return "Put your \(side) foot down"
        case (.foot, .out): return "Move your \(side) foot out"
        case (.foot, .in): return "Bring your \(side) foot in"
        }
    }

    /// Every single-person hint the matcher can give.
    public static var allHints: [String] {
        var out = ["Lean to your left", "Lean to your right"]
        for part in BodyPart.allCases { for side in ["left", "right"] { for m in Move.allCases { out.append(phrase(part, side: side, m)) } } }
        return out
    }

    /// Every "who" a group hint can start with.
    public static let allPositions = ["On the left", "On the right", "In the middle", "Second from the left", "Second from the right"]
}
