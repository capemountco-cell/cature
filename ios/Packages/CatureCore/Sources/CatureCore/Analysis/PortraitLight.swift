import Foundation

/// Reads how a face is lit, the way a portrait photographer would name it: flat, butterfly,
/// clamshell, loop, Rembrandt, split or split with fill, plus where it comes from, the lighting
/// ratio, broad or short, a rim light, and high or low key.
///
/// Everything is measured from the picture's own brightness at points placed from the face's
/// landmarks. Skin has much the same colour on both sides of a face, so the brightness ratio between
/// two patches of skin is the ratio of the light falling on them. Nothing is generated or changed.
///
/// Thresholds follow the lighting ratios photographers use: about 1:1 for flat light, 2:1 to 3:1 for
/// loop light (1 to 1.6 stops), 3:1 to 4:1 or more for Rembrandt with its lit triangle under the
/// shadow-side eye, and 8:1 (3 stops) or more for split light, where the shadow runs down the nose.
///
/// Checked against a reference sheet of six studio portraits (two Rembrandt, split, split with fill,
/// and a key softbox close and far, each a "loop or Rembrandt" setup): all six read as their setup.
/// Hard versus soft light did not separate reliably at that size, so it is not reported.
public enum PortraitLight {

    // MARK: Inputs

    /// A point in the picture: x to the right, y downwards, both 0...1 of the picture's size.
    public struct Point: Equatable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
        static func + (a: Point, b: Point) -> Point { Point(a.x + b.x, a.y + b.y) }
        static func * (a: Point, k: Double) -> Point { Point(a.x * k, a.y * k) }
        static func - (a: Point, b: Point) -> Point { Point(a.x - b.x, a.y - b.y) }
        var length: Double { (x * x + y * y).squareRoot() }
    }

    /// Where the face is, from on-device landmark detection. "Left" and "right" are as the picture
    /// shows them, not the subject's own left and right.
    public struct Face: Equatable, Sendable {
        public var leftEye: Point, rightEye: Point
        public var noseTip: Point
        public var mouth: Point
        public var chin: Point
        /// The outline's leftmost and rightmost x, at about cheek height.
        public var leftEdgeX: Double, rightEdgeX: Double

        public init(leftEye: Point, rightEye: Point, noseTip: Point, mouth: Point, chin: Point, leftEdgeX: Double, rightEdgeX: Double) {
            self.leftEye = leftEye; self.rightEye = rightEye; self.noseTip = noseTip
            self.mouth = mouth; self.chin = chin; self.leftEdgeX = leftEdgeX; self.rightEdgeX = rightEdgeX
        }
    }

    /// An 8-bit, display-encoded luma plane (the Y plane of a camera frame, or any grey picture).
    public struct Plane: Sendable {
        public let width: Int, height: Int
        public let bytes: [UInt8]
        public init(width: Int, height: Int, bytes: [UInt8]) {
            self.width = width; self.height = height; self.bytes = bytes
        }
        func value(_ x: Int, _ y: Int) -> UInt8 { bytes[y * width + x] }
    }

    /// Linear light measured in each part of the face (0...1, nil where the patch fell outside the picture).
    public struct Sample: Equatable, Sendable {
        public var leftCheek: Double, rightCheek: Double
        public var leftUnderEye: Double, rightUnderEye: Double
        public var leftBridge: Double, rightBridge: Double
        public var noseTip: Double, underNose: Double
        public var chin: Double, underChin: Double?
        public var forehead: Double
        public var leftEdge: Double, rightEdge: Double
        public var background: Double?
        /// How much wider the left half of the face looks than the right (1 = face on).
        public var leftToRightWidth: Double

        public init(leftCheek: Double, rightCheek: Double, leftUnderEye: Double, rightUnderEye: Double,
                    leftBridge: Double, rightBridge: Double,
                    noseTip: Double, underNose: Double, chin: Double, underChin: Double?, forehead: Double,
                    leftEdge: Double, rightEdge: Double, background: Double?, leftToRightWidth: Double) {
            self.leftCheek = leftCheek; self.rightCheek = rightCheek
            self.leftUnderEye = leftUnderEye; self.rightUnderEye = rightUnderEye
            self.leftBridge = leftBridge; self.rightBridge = rightBridge
            self.noseTip = noseTip; self.underNose = underNose
            self.chin = chin; self.underChin = underChin; self.forehead = forehead
            self.leftEdge = leftEdge; self.rightEdge = rightEdge; self.background = background
            self.leftToRightWidth = leftToRightWidth
        }
    }

    // MARK: Outputs

    public enum Pattern: String, CaseIterable, Sendable, Codable {
        case flat, butterfly, clamshell, loop, rembrandt, split, splitWithFill

        public var title: String {
            switch self {
            case .flat: return "Flat light"
            case .butterfly: return "Butterfly light"
            case .clamshell: return "Clamshell light"
            case .loop: return "Loop light"
            case .rembrandt: return "Rembrandt light"
            case .split: return "Split light"
            case .splitWithFill: return "Split with fill"
            }
        }

        /// One line on what makes the pattern, for VoiceOver and the photograph's details.
        public var explanation: String {
            switch self {
            case .flat: return "Light from the camera's direction: both sides of the face are lit evenly."
            case .butterfly: return "Light high and straight ahead: a small shadow sits under the nose."
            case .clamshell: return "Light high and ahead with fill from below: soft, even beauty light."
            case .loop: return "Light a little to the side: the nose's shadow falls toward the mouth without meeting the cheek's."
            case .rembrandt: return "Light high and to the side: a lit triangle sits on the shadowed cheek."
            case .split: return "Light from the side: one half of the face is lit, the other is in shadow."
            case .splitWithFill: return "Light from the side with fill: one half bright, the other half lifted."
            }
        }

        /// Patterns whose shadows are the point of the picture.
        public var isDramatic: Bool { self == .rembrandt || self == .split }
    }

    public enum Side: String, Sendable, Codable { case left, right, front, above }
    public enum Key: String, Sendable, Codable { case high, normal, low }

    public struct Reading: Equatable, Sendable {
        public var pattern: Pattern
        /// Lit cheek over shadowed cheek, in stops (0 = even).
        public var ratioStops: Double
        /// Where the main light comes from, as the picture shows it.
        public var side: Side
        /// Lit side is the side of the face turned toward the camera (true), away (false), or the face is square on (nil).
        public var broad: Bool?
        public var rimLight: Bool
        public var key: Key

        /// The lighting ratio as photographers write it, e.g. "1:4". Past 1:8 the shadow side is
        /// effectively black and the exact figure means nothing, so it reads "1:8+".
        public var ratioText: String {
            ratioStops > 3.2 ? "1:8+" : "1:\(max(1, Int((pow(2, ratioStops)).rounded())))"
        }

        public var title: String { pattern.title }

        /// A short line for the viewfinder: "From the left · 1:4 · short".
        public var detail: String {
            var parts: [String] = []
            switch side {
            case .left: parts.append("From the left")
            case .right: parts.append("From the right")
            case .front: parts.append("From the front")
            case .above: parts.append("From above")
            }
            if ratioStops >= 0.6 { parts.append(ratioText) }
            if let broad { parts.append(broad ? "broad" : "short") }
            if rimLight { parts.append("rim light") }
            if key == .high { parts.append("high key") }
            if key == .low { parts.append("low key") }
            return parts.joined(separator: " · ")
        }
    }

    // MARK: Measuring

    /// Measures the face in `plane`. Returns nil when the face is too small or too close to the edge to read.
    public static func sample(_ plane: Plane, face: Face) -> Sample? {
        let w = Double(plane.width), h = Double(plane.height)
        // Work in pixels so the face's axes are square.
        func px(_ p: Point) -> Point { Point(p.x * w, p.y * h) }
        let le = px(face.leftEye), re = px(face.rightEye)
        let across = re - le
        let d = across.length
        guard d >= 8 else { return nil }
        let u = across * (1 / d)
        var v = Point(-u.y, u.x)
        // v points from the eyes toward the mouth.
        let m = (le + re) * 0.5
        let toMouth = px(face.mouth) - m
        if v.x * toMouth.x + v.y * toMouth.y < 0 { v = v * -1 }
        // A place on the face: a across (eye spacings, + to the right) and b down from between the eyes.
        func at(_ a: Double, _ b: Double) -> Point { m + u * (a * d) + v * (b * d) }
        func disc(_ c: Point, _ r: Double) -> Double? { mean(plane, centre: c, radius: r * d) }
        func need(_ c: Point, _ r: Double) -> Double? { disc(c, r) }

        guard let lc = need(at(-0.55, 0.85), 0.16), let rc = need(at(0.55, 0.85), 0.16),
              let lu = need(at(-0.38, 0.45), 0.09), let ru = need(at(0.38, 0.45), 0.09),
              let lb = need(at(-0.13, 0.35), 0.06), let rb = need(at(0.13, 0.35), 0.06),
              let fh = need(at(0, -0.5), 0.2) else { return nil }
        let nosePx = px(face.noseTip), mouthPx = px(face.mouth), chinPx = px(face.chin)
        guard let nt = disc(nosePx + v * (-0.08 * d), 0.07),
              let un = disc(nosePx + (mouthPx - nosePx) * 0.55, 0.06),
              let ch = disc(chinPx + v * (-0.22 * d), 0.1) else { return nil }
        let uc = disc(chinPx + v * (0.3 * d), 0.12)

        // Edges of the face at cheek height, just inside the outline.
        let edgeY = at(0, 0.85).y
        let faceWidth = (face.rightEdgeX - face.leftEdgeX) * w
        guard faceWidth > d else { return nil }
        let inset = faceWidth * 0.06
        guard let ledge = disc(Point(face.leftEdgeX * w + inset, edgeY), 0.06),
              let redge = disc(Point(face.rightEdgeX * w - inset, edgeY), 0.06) else { return nil }
        let bgL = disc(Point(face.leftEdgeX * w - faceWidth * 0.3, at(0, 0).y), 0.2)
        let bgR = disc(Point(face.rightEdgeX * w + faceWidth * 0.3, at(0, 0).y), 0.2)
        let bgs = [bgL, bgR].compactMap { $0 }
        let background = bgs.isEmpty ? nil : bgs.reduce(0, +) / Double(bgs.count)

        let noseX = nosePx.x
        let leftHalf = max(1, noseX - face.leftEdgeX * w), rightHalf = max(1, face.rightEdgeX * w - noseX)

        return Sample(leftCheek: lc, rightCheek: rc, leftUnderEye: lu, rightUnderEye: ru, 
                      leftBridge: lb, rightBridge: rb, noseTip: nt, underNose: un, chin: ch, underChin: uc,
                      forehead: fh, leftEdge: ledge, rightEdge: redge, background: background,
                      leftToRightWidth: leftHalf / rightHalf)
    }

    /// Mean linear light in a disc; nil if the disc is not wholly inside the picture.
    static func mean(_ plane: Plane, centre c: Point, radius r: Double) -> Double? {
        let r = max(1, r)
        guard c.x - r >= 0, c.y - r >= 0, c.x + r < Double(plane.width), c.y + r < Double(plane.height) else { return nil }
        let step = max(1, Int(r / 4))
        let ri = Int(r)
        var sum = 0.0, n = 0
        var dy = -ri
        while dy <= ri {
            var dx = -ri
            while dx <= ri {
                if dx * dx + dy * dy <= ri * ri {
                    sum += linear[Int(plane.value(Int(c.x) + dx, Int(c.y) + dy))]
                    n += 1
                }
                dx += step
            }
            dy += step
        }
        return n > 0 ? sum / Double(n) : nil
    }

    /// sRGB-style decode of 8-bit values to linear light.
    static let linear: [Double] = (0..<256).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    // MARK: Naming the light

    /// Stops between two light levels, with a floor so black patches don't run away.
    static func stops(_ a: Double, _ b: Double) -> Double { log2(max(a, 0.002) / max(b, 0.002)) }

    /// Names the light on a measured face. Nil when the face is too dark or too bright to read.
    public static func read(_ s: Sample) -> Reading? {
        let face = [s.leftCheek, s.rightCheek, s.forehead, s.noseTip].reduce(0, +) / 4
        let brightest = max(s.leftCheek, s.rightCheek, s.forehead, s.noseTip)
        // Nothing to read in a face that is black, or blown out on the lit side.
        guard brightest > 0.012, min(s.leftCheek, s.rightCheek) < 0.92 else { return nil }

        let litIsLeft = s.leftCheek >= s.rightCheek
        let ratio = stops(max(s.leftCheek, s.rightCheek), min(s.leftCheek, s.rightCheek))
        let shadowUnderEye = litIsLeft ? s.rightUnderEye : s.leftUnderEye
        let shadowCheek = litIsLeft ? s.rightCheek : s.leftCheek
        // The Rembrandt triangle: under the shadow-side eye is lit while the cheek below it is not.
        let triangle = stops(shadowUnderEye, shadowCheek)
        // Split light puts the shadow line on the nose itself.
        let bridge = litIsLeft ? stops(s.leftBridge, s.rightBridge) : stops(s.rightBridge, s.leftBridge)
        let underNoseShadow = stops(s.noseTip, s.underNose)
        let underChinShadow = s.underChin.map { stops(s.chin, $0) }

        let pattern: Pattern
        if ratio < 0.6 {
            if underNoseShadow >= 0.7 {
                pattern = (underChinShadow ?? 0) < 0.6 ? .clamshell : .butterfly
            } else {
                pattern = .flat
            }
        } else if ratio >= 1.2 && triangle >= 0.8 {
            pattern = .rembrandt
        } else if ratio >= 1.2 && bridge >= 1.0 {
            pattern = ratio >= 2.5 ? .split : .splitWithFill
        } else {
            pattern = .loop
        }

        let side: Side
        if ratio >= 0.6 { side = litIsLeft ? .left : .right } else { side = pattern == .flat ? .front : .above }

        // Broad or short: which side of a turned face the light falls on.
        var broad: Bool?
        if ratio >= 0.6 {
            let w = s.leftToRightWidth
            if w >= 1.3 { broad = litIsLeft } else if w <= 1 / 1.3 { broad = !litIsLeft }
        }

        // A rim: the outline brighter than the cheek inside it, on the shadow side or both.
        let rimLeft = stops(s.leftEdge, s.leftCheek) >= 0.6
        let rimRight = stops(s.rightEdge, s.rightCheek) >= 0.6
        let rim = rimLeft || rimRight

        var key = Key.normal
        if let bg = s.background {
            let lift = stops(bg, face)
            if lift >= 0.8 && bg > 0.35 { key = .high } else if lift <= -2 && bg < 0.03 { key = .low }
        }

        return Reading(pattern: pattern, ratioStops: ratio, side: side, broad: broad, rimLight: rim, key: key)
    }

    // MARK: Look

    /// Small adjustments to the automatic portrait look so it keeps what the light is doing:
    /// dramatic light keeps its shadows dark instead of being opened up, flat light gets some shape.
    public static func edits(for reading: Reading) -> EditParameters {
        var e = EditParameters()
        switch reading.pattern {
        case .rembrandt, .split:
            e.shadows = -0.12
            e.contrast = 0.08
        case .splitWithFill, .loop:
            e.shadows = -0.04
        case .flat:
            e.contrast = 0.12
            e.shadows = -0.05
        case .butterfly, .clamshell:
            break
        }
        switch reading.key {
        case .low: e.blacks -= 0.06
        case .high: e.highlights -= 0.08
        case .normal: break
        }
        return e
    }
}

/// Holds a light reading steady: a new pattern has to be seen twice in a row before it replaces
/// the one on screen, and a frame without a readable face clears it only after two misses.
public struct PortraitLightFilter: Sendable {
    public private(set) var current: PortraitLight.Reading?
    private var candidate: PortraitLight.Pattern?
    private var misses = 0

    public init() {}

    /// Feeds one reading (nil = no readable face). Returns true when `current` changed.
    public mutating func update(_ r: PortraitLight.Reading?) -> Bool {
        guard let r else {
            misses += 1
            candidate = nil
            if misses >= 2, current != nil { current = nil; return true }
            return false
        }
        misses = 0
        if let c = current, c.pattern == r.pattern {
            candidate = nil
            let changed = c != r
            current = r
            return changed
        }
        if current == nil || candidate == r.pattern {
            current = r; candidate = nil
            return true
        }
        candidate = r.pattern
        return false
    }

    public mutating func reset() { current = nil; candidate = nil; misses = 0 }
}
