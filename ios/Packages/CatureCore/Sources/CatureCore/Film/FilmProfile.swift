import Foundation

public enum ProfileFamily: String, Codable, Sendable, CaseIterable {
    case colorNegative, cinema, monochrome, cature, custom

    public var title: String {
        switch self {
        case .colorNegative: return "Colour Negative"
        case .cinema: return "Cinema"
        case .monochrome: return "Black & White"
        case .cature: return "Silver"
        case .custom: return "Custom"
        }
    }
}

/// The eight hue bands used by profile colour response and by the editor's HSL panel.
public enum HueBand: Int, Codable, Sendable, CaseIterable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    /// Band centre as an OKLab hue angle in degrees (measured on sRGB primaries/secondaries).
    public var centerDegrees: Double {
        switch self {
        case .red: return 29
        case .orange: return 62
        case .yellow: return 105
        case .green: return 142
        case .aqua: return 195
        case .blue: return 262
        case .purple: return 305
        case .magenta: return 345
        }
    }

    public var title: String { String(describing: self).capitalized }
}

/// Per-band colour response: hue rotation in degrees, chroma scale and lightness scale.
public struct BandAdjustment: Codable, Equatable, Sendable {
    public var hue: Double
    public var saturation: Double
    public var luminance: Double
    public init(hue: Double = 0, saturation: Double = 0, luminance: Double = 0) {
        self.hue = hue; self.saturation = saturation; self.luminance = luminance
    }
    public static let zero = BandAdjustment()
    public var isZero: Bool { hue == 0 && saturation == 0 && luminance == 0 }
    var sanitized: BandAdjustment {
        BandAdjustment(hue: clampD(hue, -60, 60), saturation: clampD(saturation, -1, 1), luminance: clampD(luminance, -1, 1))
    }
}

public struct GrainParameters: Codable, Equatable, Sendable {
    /// Peak deviation in display-encoded units at mid density (0 = none, ~0.08 = heavy).
    public var amplitude: Double
    /// Grain cluster size in pixels at the 12 MP reference frame (4032 px long edge).
    public var size: Double
    /// 0 = smooth, even grain; 1 = clumpy grain with a wide size distribution.
    public var roughness: Double
    /// 0 = monochromatic grain; 1 = fully independent dye-layer (colour) grain.
    public var chroma: Double
    /// How strongly grain concentrates in shadows and midtones rather than highlights.
    public var shadowBias: Double

    public init(amplitude: Double = 0, size: Double = 1.6, roughness: Double = 0.5, chroma: Double = 0.5, shadowBias: Double = 0.5) {
        self.amplitude = amplitude; self.size = size; self.roughness = roughness; self.chroma = chroma; self.shadowBias = shadowBias
    }
    public static let none = GrainParameters()

    public var sanitized: GrainParameters {
        GrainParameters(amplitude: clampD(amplitude, 0, 0.25), size: clampD(size, 0.5, 8), roughness: clamp01(roughness),
                        chroma: clamp01(chroma), shadowBias: clamp01(shadowBias))
    }
}

public struct HalationParameters: Codable, Equatable, Sendable {
    public var intensity: Double
    /// Scatter radius as a fraction of the frame's long edge.
    public var radius: Double
    /// Scene-linear level (18% grey = 0.18) above which light starts to scatter.
    public var threshold: Double
    /// Width of the soft knee above the threshold, in stops.
    public var falloff: Double
    /// Relative response of the red and orange (red+green) components of the scattered light.
    public var red: Double
    public var orange: Double

    public init(intensity: Double = 0, radius: Double = 0.012, threshold: Double = 1.0, falloff: Double = 1.5, red: Double = 1, orange: Double = 0.35) {
        self.intensity = intensity; self.radius = radius; self.threshold = threshold; self.falloff = falloff; self.red = red; self.orange = orange
    }
    public static let none = HalationParameters()

    public var sanitized: HalationParameters {
        HalationParameters(intensity: clampD(intensity, 0, 2), radius: clampD(radius, 0.001, 0.08), threshold: clampD(threshold, 0.1, 8),
                           falloff: clampD(falloff, 0.1, 6), red: clampD(red, 0, 2), orange: clampD(orange, 0, 2))
    }
}

/// Monochrome conversion: spectral-style channel weights plus an optional print tone.
public struct MonochromeParameters: Codable, Equatable, Sendable {
    /// Scene-linear channel weights (normalised internally). Emulates filtration / emulsion sensitivity.
    public var weights: Vec3
    /// OKLab a/b offset used to tone the print (e.g. selenium, sepia). Zero = neutral silver.
    public var toneA: Double
    public var toneB: Double
    public init(weights: Vec3 = Vec3(0.26, 0.68, 0.06), toneA: Double = 0, toneB: Double = 0) {
        self.weights = weights; self.toneA = toneA; self.toneB = toneB
    }
}

/// A film profile: the complete, versioned description of one photographic look.
///
/// A profile is data, not code. The engine interprets it, so profiles can be added,
/// updated and versioned (bundled, imported or synced) without touching the renderer.
public struct FilmProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var family: ProfileFamily
    public var summary: String
    /// What the look was studied from. Informational only - never an "official" emulation claim.
    public var inspiration: String?
    public var version: Int

    // Tone
    public var tone: ToneParameters
    /// Per-channel contrast multipliers. Mismatched channel gammas are what give film its colour crossover.
    public var channelContrast: Vec3
    /// Scene-linear print balance (applied as gains, normalised to keep luminance).
    public var printBalance: Vec3
    /// 0 = hue-preserving tone mapping, 1 = fully per-channel (filmic highlight desaturation and skews).
    public var perChannelMix: Double
    /// Exposure bias in stops (some stocks are rated to be overexposed).
    public var exposureBias: Double

    // Colour
    /// Neutral-preserving inter-layer mixing. Six off-diagonal coefficients: rg, rb, gr, gb, br, bg.
    public var crosstalk: [Double]
    public var saturation: Double
    /// Subtractive saturation: >0 makes saturated colours denser (darker and richer), like dye layers.
    public var density: Double
    /// How strongly chroma is rolled off as tones approach white.
    public var highlightDesaturation: Double
    public var bands: [BandAdjustment]
    /// OKLab a/b tints applied to shadows and highlights.
    public var shadowTint: [Double]
    public var highlightTint: [Double]
    /// Warm/cool bias in mired and tint bias, relative to the neutral balance.
    public var warmth: Double
    public var tintBias: Double
    public var monochrome: MonochromeParameters?

    // Texture and optics
    public var grain: GrainParameters
    public var halation: HalationParameters
    public var bloom: Double
    public var diffusion: Double
    public var vignette: Double
    public var sharpness: Double

    public init(id: String, name: String, family: ProfileFamily, summary: String, inspiration: String? = nil, version: Int = 1,
                tone: ToneParameters = .neutral, channelContrast: Vec3 = .one, printBalance: Vec3 = .one,
                perChannelMix: Double = 0.6, exposureBias: Double = 0,
                crosstalk: [Double] = [0, 0, 0, 0, 0, 0], saturation: Double = 1, density: Double = 0,
                highlightDesaturation: Double = 0.5, bands: [BandAdjustment] = [],
                shadowTint: [Double] = [0, 0], highlightTint: [Double] = [0, 0], warmth: Double = 0, tintBias: Double = 0,
                monochrome: MonochromeParameters? = nil,
                grain: GrainParameters = .none, halation: HalationParameters = .none,
                bloom: Double = 0, diffusion: Double = 0, vignette: Double = 0, sharpness: Double = 0.25) {
        self.id = id; self.name = name; self.family = family; self.summary = summary; self.inspiration = inspiration; self.version = version
        self.tone = tone; self.channelContrast = channelContrast; self.printBalance = printBalance
        self.perChannelMix = perChannelMix; self.exposureBias = exposureBias
        self.crosstalk = crosstalk; self.saturation = saturation; self.density = density
        self.highlightDesaturation = highlightDesaturation; self.bands = bands
        self.shadowTint = shadowTint; self.highlightTint = highlightTint; self.warmth = warmth; self.tintBias = tintBias
        self.monochrome = monochrome; self.grain = grain; self.halation = halation
        self.bloom = bloom; self.diffusion = diffusion; self.vignette = vignette; self.sharpness = sharpness
    }

    /// The reference rendering every profile is blended against when its intensity is below 100%.
    public static let neutral = FilmProfile(id: "cature.neutral", name: "Neutral", family: .cature,
                                            summary: "Silver's uncoloured base rendering.", perChannelMix: 0.5)

    public func band(_ b: HueBand) -> BandAdjustment { b.rawValue < bands.count ? bands[b.rawValue] : .zero }

    /// Neutral-preserving 3x3 mixing matrix built from the crosstalk coefficients.
    public var crosstalkMatrix: Mat3 {
        let c = crosstalk.count == 6 ? crosstalk : [0, 0, 0, 0, 0, 0]
        return Mat3([1 - c[0] - c[1], c[0], c[1],
                     c[2], 1 - c[2] - c[3], c[3],
                     c[4], c[5], 1 - c[4] - c[5]])
    }

    /// Clamps every field into its valid range. Applied to anything imported or synced.
    public var sanitized: FilmProfile {
        var p = self
        p.name = String(name.prefix(60))
        p.summary = String(summary.prefix(280))
        p.tone = tone.sanitized
        p.channelContrast = channelContrast.clamped(0.7, 1.4)
        p.printBalance = printBalance.clamped(0.5, 2)
        p.perChannelMix = clamp01(perChannelMix)
        p.exposureBias = clampD(exposureBias, -2, 2)
        p.crosstalk = (crosstalk.count == 6 ? crosstalk : [0, 0, 0, 0, 0, 0]).map { clampD($0.isFinite ? $0 : 0, -0.4, 0.4) }
        p.saturation = clampD(saturation, 0, 2)
        p.density = clampD(density, -0.5, 1)
        p.highlightDesaturation = clamp01(highlightDesaturation)
        var b = bands.prefix(HueBand.allCases.count).map(\.sanitized)
        while b.count < HueBand.allCases.count { b.append(.zero) }
        p.bands = b
        func ab(_ v: [Double]) -> [Double] { v.count == 2 ? v.map { clampD($0.isFinite ? $0 : 0, -0.1, 0.1) } : [0, 0] }
        p.shadowTint = ab(shadowTint); p.highlightTint = ab(highlightTint)
        p.warmth = clampD(warmth, -120, 120); p.tintBias = clampD(tintBias, -60, 60)
        if let m = monochrome {
            p.monochrome = MonochromeParameters(weights: m.weights.clamped(-0.5, 1.5), toneA: clampD(m.toneA, -0.08, 0.08), toneB: clampD(m.toneB, -0.08, 0.08))
        }
        p.grain = grain.sanitized; p.halation = halation.sanitized
        p.bloom = clamp01(bloom); p.diffusion = clamp01(diffusion); p.vignette = clampD(vignette, -1, 1); p.sharpness = clamp01(sharpness)
        return p
    }
}
