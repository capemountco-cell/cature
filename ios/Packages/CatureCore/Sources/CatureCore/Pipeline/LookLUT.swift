import Foundation

/// Maps the engine's unbounded scene-linear range onto the 0...1 domain of a 3D LUT.
///
/// A power-law shaper is used because it is exactly reproducible on the GPU with stock
/// Core Image filters (a scale followed by a gamma), so the essential render path never
/// depends on custom shaders.
public struct LUTShaper: Equatable, Sendable {
    /// Scene-linear value mapped to 1.0. 32 = ~7.5 stops above mid-grey, enough for fused brackets.
    public let maximum: Double
    public let power: Double

    public init(maximum: Double, power: Double) { self.maximum = maximum; self.power = power }

    public static let scene = LUTShaper(maximum: 32, power: 5)
    public static let display = LUTShaper(maximum: 1, power: 2.2)

    @inlinable public func encode(_ x: Double) -> Double { pow(clampD(x, 0, maximum) / maximum, 1 / power) }
    @inlinable public func decode(_ s: Double) -> Double { pow(clamp01(s), power) * maximum }
}

/// A baked look: Cature's colour pipeline sampled on a cube for per-pixel application on the GPU.
public struct LookLUT: Sendable {
    public let size: Int
    public let shaper: LUTShaper
    public let source: SourceKind
    /// RGBA float32, red fastest, then green, then blue - the layout `CIColorCube` expects.
    public let data: [Float]

    public init(size: Int, shaper: LUTShaper, source: SourceKind, data: [Float]) {
        self.size = size; self.shaper = shaper; self.source = source; self.data = data
    }

    /// Evaluates the look at every cube node. Slices are computed in parallel.
    public static func bake(_ look: ResolvedLook, source: SourceKind = .sceneLinear, size: Int = 40,
                            gamut: ResolvedLook.OutputGamut = .displayP3, shaper customShaper: LUTShaper? = nil) -> LookLUT {
        let n = max(2, min(size, 64))
        let shaper: LUTShaper = customShaper ?? (source == .sceneLinear ? .scene : .display)
        let inverse = InverseDisplayTransform.standard
        var axis = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let v = shaper.decode(Double(i) / Double(n - 1))
            axis[i] = source == .sceneLinear ? v : inverse(v)
        }
        let pre = look.preMatrix
        var data = [Float](repeating: 1, count: n * n * n * 4)
        data.withUnsafeMutableBufferPointer { buf in
            let base = UnsafeMutablePointer<Float>(buf.baseAddress!)
            let ptr = SendablePointer(base)
            DispatchQueue.concurrentPerform(iterations: n) { b in
                var o = b * n * n * 4
                for g in 0..<n {
                    for r in 0..<n {
                        var input = Vec3(axis[r], axis[g], axis[b])
                        // Display-referred sources never went through the linear pre-pass on the GPU.
                        if source == .displayReferred { input = pre * input }
                        let out = look.applyLook(input, gamut: gamut)
                        ptr.p[o] = Float(out.x); ptr.p[o + 1] = Float(out.y); ptr.p[o + 2] = Float(out.z); ptr.p[o + 3] = 1
                        o += 4
                    }
                }
            }
        }
        return LookLUT(size: n, shaper: shaper, source: source, data: data)
    }

    /// Trilinear lookup, mirroring what the GPU does. `input` is the value that reaches the LUT stage:
    /// scene-linear after `preMatrix` for RAW sources, display-linear for processed sources.
    public func sample(_ input: Vec3) -> Vec3 {
        let n = size
        func pos(_ v: Double) -> (Int, Double) {
            let f = shaper.encode(v) * Double(n - 1)
            let i = min(Int(f), n - 2)
            return (i, f - Double(i))
        }
        let (r0, rf) = pos(input.x), (g0, gf) = pos(input.y), (b0, bf) = pos(input.z)
        func at(_ r: Int, _ g: Int, _ b: Int) -> Vec3 {
            let o = ((b * n + g) * n + r) * 4
            return Vec3(Double(data[o]), Double(data[o + 1]), Double(data[o + 2]))
        }
        let c00 = Vec3.mix(at(r0, g0, b0), at(r0 + 1, g0, b0), rf)
        let c10 = Vec3.mix(at(r0, g0 + 1, b0), at(r0 + 1, g0 + 1, b0), rf)
        let c01 = Vec3.mix(at(r0, g0, b0 + 1), at(r0 + 1, g0, b0 + 1), rf)
        let c11 = Vec3.mix(at(r0, g0 + 1, b0 + 1), at(r0 + 1, g0 + 1, b0 + 1), rf)
        return Vec3.mix(Vec3.mix(c00, c10, gf), Vec3.mix(c01, c11, gf), bf)
    }
}

struct SendablePointer: @unchecked Sendable {
    let p: UnsafeMutablePointer<Float>
    init(_ p: UnsafeMutablePointer<Float>) { self.p = p }
}
