import Foundation

/// The figure's build. Only the drawing changes; matching uses limb directions alone.
public enum FigureBuild: String, Codable, CaseIterable, Sendable {
    case women, men
    public var title: String { self == .women ? "Women" : "Men" }
}

/// A smooth, shaded artist's mannequin built around a skeleton: tapered limbs with calves and
/// forearms, a torso with shoulders, waist and hips, an egg-shaped head, hands and feet. Each part
/// is a closed outline in pose space, drawn back to front, so the app only has to fill them.
public enum Mannequin {
    public enum Part: String, Sendable {
        case leftThigh, rightThigh, leftShin, rightShin, leftFoot, rightFoot
        case torso, neck, head
        case leftUpperArm, rightUpperArm, leftForearm, rightForearm, leftHand, rightHand

        /// The limb this part belongs to, for colouring the one to move.
        public var limb: Limb? {
            switch self {
            case .leftThigh: return .leftThigh
            case .rightThigh: return .rightThigh
            case .leftShin, .leftFoot: return .leftShin
            case .rightShin, .rightFoot: return .rightShin
            case .leftUpperArm: return .leftUpperArm
            case .rightUpperArm: return .rightUpperArm
            case .leftForearm, .leftHand: return .leftForearm
            case .rightForearm, .rightHand: return .rightForearm
            case .torso: return .torso
            case .neck, .head: return nil
            }
        }
    }

    public struct Piece: Sendable {
        public var part: Part
        /// Closed outline; the last point joins the first.
        public var outline: [BodyPoint]
    }

    /// Height of one "head" (an eighth of standing height) for this skeleton, from its spine.
    public static func unit(_ s: Skeleton) -> Double {
        guard let n = s[.neck], let h = s.hipCentre else { return 0.1 }
        return max(0.012, hypot(n.x - h.x, n.y - h.y) / 2.6)
    }

    public static func pieces(_ s: Skeleton, build: FigureBuild = .women) -> [Piece] {
        let u = unit(s)
        let m = build == .men ? 1.2 : 0.94
        var out: [Piece] = []
        func add(_ part: Part, _ outline: [BodyPoint]?) { if let o = outline, o.count >= 3 { out.append(Piece(part: part, outline: o)) } }

        // Legs first, so the torso and arms sit in front of them.
        let thighTop = build == .women ? 0.5 : 0.46
        add(.leftThigh, limb(s[.leftHip], s[.leftKnee], r0: thighTop * u, r1: 0.26 * u, bulge: 0.05 * u))
        add(.rightThigh, limb(s[.rightHip], s[.rightKnee], r0: thighTop * u, r1: 0.26 * u, bulge: 0.05 * u))
        add(.leftShin, limb(s[.leftKnee], s[.leftAnkle], r0: 0.25 * u, r1: 0.13 * u, bulge: 0.07 * u, peak: 0.3))
        add(.rightShin, limb(s[.rightKnee], s[.rightAnkle], r0: 0.25 * u, r1: 0.13 * u, bulge: 0.07 * u, peak: 0.3))
        add(.leftFoot, foot(s[.leftKnee], s[.leftAnkle], u: u))
        add(.rightFoot, foot(s[.rightKnee], s[.rightAnkle], u: u))
        add(.torso, torso(s, u: u, build: build))
        if let n = s[.neck], let h = s[.head] {
            add(.neck, limb(n, lerp(n, h, 0.55), r0: 0.18 * u * m, r1: 0.15 * u * m, bulge: 0))
            add(.head, egg(centre: h, from: n, halfLength: 0.5 * u, halfWidth: 0.37 * u))
        }
        add(.leftUpperArm, limb(s[.leftShoulder], s[.leftElbow], r0: 0.25 * u * m, r1: 0.17 * u * m, bulge: 0.04 * u * m, peak: 0.25))
        add(.rightUpperArm, limb(s[.rightShoulder], s[.rightElbow], r0: 0.25 * u * m, r1: 0.17 * u * m, bulge: 0.04 * u * m, peak: 0.25))
        add(.leftForearm, limb(s[.leftElbow], s[.leftWrist], r0: 0.17 * u * m, r1: 0.11 * u * m, bulge: 0.035 * u * m, peak: 0.25))
        add(.rightForearm, limb(s[.rightElbow], s[.rightWrist], r0: 0.17 * u * m, r1: 0.11 * u * m, bulge: 0.035 * u * m, peak: 0.25))
        add(.leftHand, hand(s[.leftElbow], s[.leftWrist], u: u * m))
        add(.rightHand, hand(s[.rightElbow], s[.rightWrist], u: u * m))
        return out
    }

    // MARK: Shapes

    static func lerp(_ a: BodyPoint, _ b: BodyPoint, _ t: Double) -> BodyPoint {
        BodyPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    }

    /// A limb from `a` to `b`: round at both ends, radius running from `r0` to `r1` with a swell
    /// (`bulge`) peaking at `peak` along its length, like a calf or a forearm.
    static func limb(_ a: BodyPoint?, _ b: BodyPoint?, r0: Double, r1: Double, bulge: Double, peak: Double = 0.5) -> [BodyPoint]? {
        guard let a, let b else { return nil }
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 1e-6 else { return circle(a, r0) }
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        func r(_ t: Double) -> Double {
            // Swell shaped so it peaks at `peak`.
            let w = t < peak ? t / peak * 0.5 : 0.5 + (t - peak) / (1 - peak) * 0.5
            return r0 + (r1 - r0) * t + bulge * sin(.pi * w)
        }
        let n = 12
        var left: [BodyPoint] = [], right: [BodyPoint] = []
        for i in 0...n {
            let t = Double(i) / Double(n)
            let cx = a.x + dx * t, cy = a.y + dy * t, rr = r(t)
            left.append(BodyPoint(cx + nx * rr, cy + ny * rr))
            right.append(BodyPoint(cx - nx * rr, cy - ny * rr))
        }
        var out = left
        out += arc(centre: b, radius: r1, from: atan2(ny, nx), sweep: -.pi, steps: 8)
        out += right.reversed()
        out += arc(centre: a, radius: r0, from: atan2(-ny, -nx), sweep: -.pi, steps: 8)
        return out
    }

    static func arc(centre c: BodyPoint, radius: Double, from start: Double, sweep: Double, steps: Int) -> [BodyPoint] {
        (1..<steps).map { i in
            let a = start + sweep * Double(i) / Double(steps)
            return BodyPoint(c.x + cos(a) * radius, c.y + sin(a) * radius)
        }
    }

    static func circle(_ c: BodyPoint, _ r: Double) -> [BodyPoint] {
        (0..<16).map { i in let a = Double(i) / 16 * 2 * .pi; return BodyPoint(c.x + cos(a) * r, c.y + sin(a) * r) }
    }

    /// An ellipse along the direction `from` → `centre`, slightly fuller at the top, like a head.
    static func egg(centre c: BodyPoint, from f: BodyPoint, halfLength: Double, halfWidth: Double) -> [BodyPoint] {
        let dx = c.x - f.x, dy = c.y - f.y
        let len = max(hypot(dx, dy), 1e-6)
        let ux = dx / len, uy = dy / len       // towards the crown
        let nx = -uy, ny = ux
        return (0..<24).map { i in
            let a = Double(i) / 24 * 2 * .pi
            let along = cos(a) * halfLength
            // Fuller crown, narrower chin.
            let across = sin(a) * halfWidth * (cos(a) > 0 ? 1.0 : 0.86)
            return BodyPoint(c.x + ux * along + nx * across, c.y + uy * along + ny * across)
        }
    }

    static func hand(_ elbow: BodyPoint?, _ wrist: BodyPoint?, u: Double) -> [BodyPoint]? {
        guard let e = elbow, let w = wrist else { return nil }
        let dx = w.x - e.x, dy = w.y - e.y, len = max(hypot(dx, dy), 1e-6)
        let tip = BodyPoint(w.x + dx / len * 0.62 * u, w.y + dy / len * 0.62 * u)
        return limb(BodyPoint(w.x + dx / len * 0.08 * u, w.y + dy / len * 0.08 * u), tip, r0: 0.12 * u, r1: 0.08 * u, bulge: 0.03 * u, peak: 0.45)
    }

    /// A foot seen mostly from the front: short, below the ankle, turned slightly outwards.
    static func foot(_ knee: BodyPoint?, _ ankle: BodyPoint?, u: Double) -> [BodyPoint]? {
        guard let k = knee, let a = ankle else { return nil }
        let dx = a.x - k.x, dy = a.y - k.y, len = max(hypot(dx, dy), 1e-6)
        let tip = BodyPoint(a.x + dx / len * 0.42 * u, a.y + dy / len * 0.42 * u)
        return limb(a, tip, r0: 0.13 * u, r1: 0.11 * u, bulge: 0.02 * u)
    }

    /// The torso, from the neck to below the hips, with shoulders, chest, waist and hips. It
    /// narrows as the body turns side-on (the shoulders come closer together).
    static func torso(_ s: Skeleton, u: Double, build: FigureBuild) -> [BodyPoint]? {
        guard let neck = s[.neck], let hip = s.hipCentre else { return nil }
        var ux = neck.x - hip.x, uy = neck.y - hip.y
        let spine = max(hypot(ux, uy), 1e-6)
        ux /= spine; uy /= spine                     // up the spine
        // Across: towards the figure's left shoulder, kept square to the spine.
        var ax = uy, ay = -ux
        if let l = s[.leftShoulder], let r = s[.rightShoulder], (l.x - r.x) * ax + (l.y - r.y) * ay < 0 { ax = -ax; ay = -ay }
        let shoulderHalf: Double = {
            if let l = s[.leftShoulder], let r = s[.rightShoulder] { return hypot(l.x - r.x, l.y - r.y) / 2 }
            return 0.9 * u
        }()
        let turn = min(1, max(0.3, shoulderHalf / (0.9 * u)))
        let crotchDrop = 0.55 * u
        let total = spine + crotchDrop
        // Stations from the crotch (0) to the neck (1): (position along, half-width).
        let v: (Double) -> Double = { d in (d + crotchDrop) / total }   // d: distance above the hip line
        let sh = shoulderHalf + (build == .women ? 0.12 : 0.3) * u * turn
        let w: [(Double, Double)] = build == .women
            ? [(0, 0.22 * u), (v(-0.32 * u), 0.92 * u * turn), (v(0.05 * u), 1.04 * u * turn), (v(0.95 * u), 0.55 * u * turn),
               (v(1.5 * u), 0.66 * u * turn), (v(2.05 * u), 0.78 * u * turn), (v(spine - 0.28 * u), sh), (v(spine - 0.1 * u), sh * 0.8), (1, 0.17 * u)]
            : [(0, 0.3 * u), (v(-0.32 * u), 0.78 * u * turn), (v(0.05 * u), 0.82 * u * turn), (v(0.95 * u), 0.8 * u * turn),
               (v(1.5 * u), 0.95 * u * turn), (v(2.05 * u), 1.06 * u * turn), (v(spine - 0.28 * u), sh), (v(spine - 0.1 * u), sh * 0.88), (1, 0.25 * u)]
        let base = BodyPoint(hip.x - ux * crotchDrop, hip.y - uy * crotchDrop)
        func point(_ along: Double, _ side: Double) -> BodyPoint {
            BodyPoint(base.x + ux * along * total + ax * side, base.y + uy * along * total + ay * side)
        }
        let left = smooth(w.map { point($0.0, $0.1) })
        let right = smooth(w.map { point($0.0, -$0.1) })
        return left + right.reversed()
    }

    /// Catmull-Rom through the points, a few samples per span, ends kept.
    static func smooth(_ p: [BodyPoint], samples: Int = 5) -> [BodyPoint] {
        guard p.count > 2 else { return p }
        var out: [BodyPoint] = []
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            for k in 0..<samples {
                let t = Double(k) / Double(samples), t2 = t * t, t3 = t2 * t
                func c(_ a: Double, _ b: Double, _ cc: Double, _ d: Double) -> Double {
                    0.5 * (2 * b + (-a + cc) * t + (2 * a - 5 * b + 4 * cc - d) * t2 + (-a + 3 * b - 3 * cc + d) * t3)
                }
                out.append(BodyPoint(c(p0.x, p1.x, p2.x, p3.x), c(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// The figure as SVG paths, for previews and design work.
    public static func svg(_ figures: [Skeleton], build: FigureBuild, size: Double, width: Double = Pose.frameWidth) -> String {
        var paths = ""
        for s in figures {
            for piece in pieces(s, build: build) {
                let d = piece.outline.enumerated().map { i, p in "\(i == 0 ? "M" : "L")\(String(format: "%.2f", p.x * size)) \(String(format: "%.2f", p.y * size))" }.joined(separator: " ") + " Z"
                paths += "<path d=\"\(d)\"/>"
            }
        }
        return paths
    }
}
