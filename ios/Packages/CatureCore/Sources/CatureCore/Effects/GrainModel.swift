import Foundation

/// Deterministic procedural film grain.
///
/// The same maths runs here (reference, unit-tested) and in the Metal kernel
/// (`Grain.ci.metal`). Grain is generated in *reference-frame coordinates* - pixel position
/// divided by `renderScale` - so a 1/4-size preview and the full-size export of one photo
/// show the same grain structure, and it is seeded per photograph so it never changes
/// between sessions.
public enum GrainModel {
    /// Long edge, in pixels, of the frame that `GrainParameters.size` is expressed in.
    public static let referenceLongEdge = 4032.0

    /// Scale factor from reference-frame units to the pixels of an image being rendered.
    public static func renderScale(longEdge: Double) -> Double { max(longEdge, 1) / referenceLongEdge }

    /// Three stable seeds in 0..<1024 derived from a photo identifier (FNV-1a).
    public static func seeds(for identifier: String) -> (Double, Double, Double) {
        var h: UInt64 = 0xcbf29ce484222325
        for b in identifier.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        func take(_ shift: UInt64) -> Double { Double((h >> shift) & 0xFFFFF) / Double(0x100000) * 1024 }
        return (take(0), take(20), take(40))
    }

    /// Integer lattice hash -> uniform 0..<1. Mirrors `hash21` in the Metal kernel.
    @inlinable public static func hash(_ x: Int32, _ y: Int32, _ seed: Int32) -> Double {
        var h = UInt32(bitPattern: x) &* 0x27d4eb2d
        h ^= UInt32(bitPattern: y) &* 0x85ebca6b
        h ^= UInt32(bitPattern: seed) &* 0xc2b2ae35
        h ^= h >> 15; h = h &* 0x2c1b3c6d
        h ^= h >> 12; h = h &* 0x297a2d39
        h ^= h >> 15
        return Double(h & 0xFFFFFF) / Double(0x1000000)
    }

    /// Smooth value noise in -1...1 at a reference-frame position.
    public static func valueNoise(_ px: Double, _ py: Double, seed: Int32) -> Double {
        let fx = floor(px), fy = floor(py)
        let ix = Int32(truncatingIfNeeded: Int(fx)), iy = Int32(truncatingIfNeeded: Int(fy))
        let tx = px - fx, ty = py - fy
        let ux = tx * tx * (3 - 2 * tx), uy = ty * ty * (3 - 2 * ty)
        let a = hash(ix, iy, seed), b = hash(ix &+ 1, iy, seed)
        let c = hash(ix, iy &+ 1, seed), d = hash(ix &+ 1, iy &+ 1, seed)
        return (lerp(lerp(a, b, ux), lerp(c, d, ux), uy)) * 2 - 1
    }

    /// One grain layer: fine clusters plus a coarser octave weighted by `roughness`.
    public static func layer(x: Double, y: Double, size: Double, roughness: Double, seed: Int32) -> Double {
        let s = max(size, 0.25)
        let fine = valueNoise(x / s, y / s, seed: seed)
        let coarse = valueNoise(x / (s * 2.7) + 17.3, y / (s * 2.7) - 9.1, seed: seed &+ 101)
        let micro = valueNoise(x / (s * 0.5) - 3.7, y / (s * 0.5) + 5.9, seed: seed &+ 211)
        let v = fine * (1 - 0.35 * roughness) + coarse * roughness * 0.9 + micro * 0.35
        return v / (1 + 0.55 * roughness)
    }

    /// How visible grain is at a given display-encoded luminance (0...1): strongest in the
    /// lower midtones, fading into clear highlights and solid blacks, like density-dependent
    /// granularity in a print.
    public static func amplitudeWeight(luma: Double, shadowBias: Double) -> Double {
        let l = clamp01(luma)
        let peak = lerp(0.5, 0.3, shadowBias)
        let w = l < peak ? smoothstep(-0.12, peak, l) : 1 - smoothstep(peak, 1.12, l) * 0.9
        return 0.25 + 0.75 * w
    }

    /// Reference grain offset (per channel, display-encoded units) for one pixel.
    public static func grain(xPixel: Double, yPixel: Double, luma: Double, parameters p: GrainParameters,
                             renderScale: Double, seeds: (Double, Double, Double)) -> Vec3 {
        guard p.amplitude > 0 else { return .zero }
        let x = xPixel / renderScale, y = yPixel / renderScale
        let s0 = Int32(seeds.0), s1 = Int32(seeds.1) &+ 4099, s2 = Int32(seeds.2) &+ 8209
        let shared = layer(x: x, y: y, size: p.size, roughness: p.roughness, seed: s0)
        let r = lerp(shared, layer(x: x, y: y, size: p.size, roughness: p.roughness, seed: s1), p.chroma)
        let b = lerp(shared, layer(x: x, y: y, size: p.size * 1.15, roughness: p.roughness, seed: s2), p.chroma)
        let w = amplitudeWeight(luma: luma, shadowBias: p.shadowBias) * p.amplitude
        return Vec3(r * w, shared * w, b * w)
    }
}
