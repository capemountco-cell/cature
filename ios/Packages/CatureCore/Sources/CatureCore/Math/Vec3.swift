import Foundation

/// Minimal 3-component vector. CatureCore avoids `simd` so the engine's reference
/// maths compiles and is unit-tested on every platform (iOS, macOS and Linux CI).
public struct Vec3: Equatable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double

    @inlinable public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    @inlinable public init(_ v: Double) { x = v; y = v; z = v }

    public static let zero = Vec3(0)
    public static let one = Vec3(1)

    @inlinable public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    @inlinable public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    @inlinable public static func * (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x * b.x, a.y * b.y, a.z * b.z) }
    @inlinable public static func / (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x / b.x, a.y / b.y, a.z / b.z) }
    @inlinable public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    @inlinable public static func * (s: Double, a: Vec3) -> Vec3 { a * s }
    @inlinable public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    @inlinable public static func + (a: Vec3, s: Double) -> Vec3 { Vec3(a.x + s, a.y + s, a.z + s) }
    @inlinable public static func - (a: Vec3, s: Double) -> Vec3 { Vec3(a.x - s, a.y - s, a.z - s) }

    @inlinable public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    @inlinable public func map(_ f: (Double) -> Double) -> Vec3 { Vec3(f(x), f(y), f(z)) }
    @inlinable public var maxComponent: Double { Swift.max(x, Swift.max(y, z)) }
    /// Smooth maximum (Lehmer mean, p = 4) for non-negative vectors. Unlike a true max it has no
    /// creases where two channels are equal, which keeps the baked look interpolation-friendly.
    @inlinable public var smoothMax: Double {
        let a = x * x * x, b = y * y * y, c = z * z * z
        let d = a + b + c
        return d > 1e-18 ? (a * x + b * y + c * z) / d : maxComponent
    }
    @inlinable public var minComponent: Double { Swift.min(x, Swift.min(y, z)) }
    @inlinable public func clamped(_ lo: Double, _ hi: Double) -> Vec3 {
        Vec3(Swift.min(Swift.max(x, lo), hi), Swift.min(Swift.max(y, lo), hi), Swift.min(Swift.max(z, lo), hi))
    }
    @inlinable public static func mix(_ a: Vec3, _ b: Vec3, _ t: Double) -> Vec3 { a + (b - a) * t }
    @inlinable public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

/// Row-major 3x3 matrix.
public struct Mat3: Equatable, Sendable {
    public var m: [Double] // 9 values, row-major

    public init(_ m: [Double]) { precondition(m.count == 9); self.m = m }
    public init(rows r0: Vec3, _ r1: Vec3, _ r2: Vec3) { m = [r0.x, r0.y, r0.z, r1.x, r1.y, r1.z, r2.x, r2.y, r2.z] }

    public static let identity = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])
    public static func diagonal(_ v: Vec3) -> Mat3 { Mat3([v.x, 0, 0, 0, v.y, 0, 0, 0, v.z]) }

    @inlinable public static func * (a: Mat3, v: Vec3) -> Vec3 {
        Vec3(a.m[0] * v.x + a.m[1] * v.y + a.m[2] * v.z,
             a.m[3] * v.x + a.m[4] * v.y + a.m[5] * v.z,
             a.m[6] * v.x + a.m[7] * v.y + a.m[8] * v.z)
    }

    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 {
            var s = 0.0
            for k in 0..<3 { s += a.m[i * 3 + k] * b.m[k * 3 + j] }
            r[i * 3 + j] = s
        } }
        return Mat3(r)
    }

    public var determinant: Double {
        m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6])
    }

    public var inverse: Mat3 {
        let d = determinant
        precondition(abs(d) > 1e-12, "singular matrix")
        let i = 1 / d
        return Mat3([
            (m[4] * m[8] - m[5] * m[7]) * i, (m[2] * m[7] - m[1] * m[8]) * i, (m[1] * m[5] - m[2] * m[4]) * i,
            (m[5] * m[6] - m[3] * m[8]) * i, (m[0] * m[8] - m[2] * m[6]) * i, (m[2] * m[3] - m[0] * m[5]) * i,
            (m[3] * m[7] - m[4] * m[6]) * i, (m[1] * m[6] - m[0] * m[7]) * i, (m[0] * m[4] - m[1] * m[3]) * i,
        ])
    }

    /// Linear interpolation towards another matrix (used for profile intensity).
    public func mixed(with o: Mat3, _ t: Double) -> Mat3 { Mat3(zip(m, o.m).map { $0 + ($1 - $0) * t }) }
}

@inlinable public func clamp01(_ v: Double) -> Double { v < 0 ? 0 : (v > 1 ? 1 : v) }
@inlinable public func clampD(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v < lo ? lo : (v > hi ? hi : v) }
@inlinable public func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inlinable public func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = clamp01((x - e0) / (e1 - e0)); return t * t * (3 - 2 * t)
}
