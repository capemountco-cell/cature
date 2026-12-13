import Foundation

/// Parameters of Cature's sensitometric tone curve.
///
/// The curve is defined on scene-linear exposure relative to 18% grey and returns
/// display-linear output. It is built from two analytic branches that meet at mid-grey with
/// matching value and slope:
///
///  * **Shoulder** (`t >= 1`): a Naka-Rushton style saturation, the same shape as the
///    upper part of a film characteristic curve. It approaches `whiteLevel` asymptotically,
///    so highlights roll off instead of clipping.
///  * **Toe** (`t < 1`): a power law whose exponent grows towards black, which is how a
///    print's shadows gain density faster than its midtones.
public struct ToneParameters: Codable, Equatable, Sendable {
    /// Log-log slope at mid-grey (photographic gamma). 1.0 is a straight reproduction.
    public var contrast: Double
    /// Shoulder exponent. Lower values give a longer, softer highlight roll-off.
    public var shoulder: Double
    /// Extra slope gained towards black. 0 is a pure power-law toe.
    public var toe: Double
    /// Display-linear value that scene 18% grey is mapped to.
    public var midGrey: Double
    /// Display-linear black level (base density / fade).
    public var blackLift: Double
    /// Display-linear ceiling that highlights approach.
    public var whiteLevel: Double

    public init(contrast: Double = 1.25, shoulder: Double = 1.4, toe: Double = 0.35,
                midGrey: Double = 0.18, blackLift: Double = 0, whiteLevel: Double = 1) {
        self.contrast = contrast; self.shoulder = shoulder; self.toe = toe
        self.midGrey = midGrey; self.blackLift = blackLift; self.whiteLevel = whiteLevel
    }

    public static let neutral = ToneParameters()

    public func mixed(with o: ToneParameters, _ t: Double) -> ToneParameters {
        ToneParameters(contrast: lerp(contrast, o.contrast, t), shoulder: lerp(shoulder, o.shoulder, t),
                       toe: lerp(toe, o.toe, t), midGrey: lerp(midGrey, o.midGrey, t),
                       blackLift: lerp(blackLift, o.blackLift, t), whiteLevel: lerp(whiteLevel, o.whiteLevel, t))
    }

    public var sanitized: ToneParameters {
        ToneParameters(contrast: clampD(contrast, 0.5, 3), shoulder: clampD(shoulder, 0.4, 4),
                       toe: clampD(toe, 0, 2), midGrey: clampD(midGrey, 0.05, 0.5),
                       blackLift: clampD(blackLift, 0, 0.2), whiteLevel: clampD(whiteLevel, 0.6, 1))
    }
}

/// Evaluator for `ToneParameters`, with constants precomputed for per-pixel use.
public struct ToneCurve: Sendable {
    public static let sceneGrey = 0.18

    public let p: ToneParameters
    @usableFromInline let a: Double
    @usableFromInline let range: Double
    @usableFromInline let m: Double

    public init(_ parameters: ToneParameters) {
        let p = parameters.sanitized
        self.p = p
        // Normalised mid-grey inside the [0, 1] curve, before black lift / white level scaling.
        range = p.whiteLevel - p.blackLift
        m = clampD((p.midGrey - p.blackLift) / range, 0.02, 0.9)
        // Chosen so the shoulder's slope at t = 1 equals the toe's slope (m * contrast).
        a = m * p.contrast / ((1 - m) * p.shoulder)
    }

    /// Scene-linear exposure -> display-linear output. Monotonic for all inputs >= 0.
    @inlinable public func callAsFunction(_ x: Double) -> Double {
        let t = (x > 0 ? x : 0) / ToneCurve.sceneGrey
        let y: Double
        if t >= 1 {
            let u = (pow(t, p.shoulder) - 1) * a
            y = m + (1 - m) * (u / (u + 1))
        } else if t <= 0 {
            y = 0
        } else {
            y = m * pow(t, p.contrast + p.toe * (1 - t))
        }
        return p.blackLift + range * y
    }

    /// Numerical inverse (display-linear -> scene-linear) by bisection.
    public func inverse(_ y: Double) -> Double {
        let lo0 = self(0), hi0 = self(64)
        if y <= lo0 { return 0 }
        if y >= hi0 { return 64 }
        var lo = 0.0, hi = 64.0
        for _ in 0..<48 {
            let mid = 0.5 * (lo + hi)
            if self(mid) < y { lo = mid } else { hi = mid }
        }
        return 0.5 * (lo + hi)
    }
}

/// A user tone curve defined by control points in an encoded 0...1 domain,
/// interpolated with a monotone cubic (Fritsch-Carlson) so it can never overshoot or fold back.
public struct CurvePoints: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }
    public var points: [Point]

    public init(_ points: [Point] = [Point(0, 0), Point(1, 1)]) { self.points = points }
    public static let identity = CurvePoints()

    public var isIdentity: Bool {
        points.allSatisfy { abs($0.x - $0.y) < 1e-6 }
    }

    public var sanitized: CurvePoints {
        var pts = points.filter { $0.x.isFinite && $0.y.isFinite }
            .map { Point(clamp01($0.x), clamp01($0.y)) }
            .sorted { $0.x < $1.x }
        var out: [Point] = []
        for p in pts where out.last.map({ p.x - $0.x > 1e-4 }) ?? true { out.append(p) }
        pts = out
        if pts.count < 2 { return .identity }
        return CurvePoints(Array(pts.prefix(16)))
    }
}

public struct CurveEvaluator: Sendable {
    let xs: [Double], ys: [Double], ms: [Double]
    public let isIdentity: Bool

    public init(_ curve: CurvePoints) {
        let c = curve.sanitized
        isIdentity = c.isIdentity
        xs = c.points.map(\.x); ys = c.points.map(\.y)
        let n = xs.count
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]; m[n - 1] = d[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : 0.5 * (d[i - 1] + d[i]) } }
        for i in 0..<(n - 1) {
            if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i]
            let s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        ms = m
    }

    public func callAsFunction(_ x: Double) -> Double {
        if isIdentity { return x }
        if x <= xs[0] { return ys[0] }
        let n = xs.count
        if x >= xs[n - 1] { return ys[n - 1] }
        var i = 0
        while i < n - 2 && x > xs[i + 1] { i += 1 }
        let h = xs[i + 1] - xs[i], t = (x - xs[i]) / h
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * ms[i]
            + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h * ms[i + 1]
    }
}
