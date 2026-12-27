import Foundation

/// The undertone presets offered in the Look panel.
public enum Undertone: String, Codable, Sendable, CaseIterable {
    case neutral, warm, cool, golden, rose

    /// OKLab a/b direction of the undertone.
    var ab: (Double, Double) {
        switch self {
        case .neutral: return (0, 0)
        case .warm: return (0.010, 0.022)
        case .cool: return (-0.008, -0.022)
        case .golden: return (0.002, 0.030)
        case .rose: return (0.024, 0.004)
        }
    }
}

/// A colour-grading wheel: hue angle (degrees, OKLab), strength 0...1 and a lightness offset.
public struct GradeWheel: Codable, Equatable, Sendable {
    public var hue: Double
    public var amount: Double
    public var luminance: Double
    public init(hue: Double = 0, amount: Double = 0, luminance: Double = 0) { self.hue = hue; self.amount = amount; self.luminance = luminance }
    public static let zero = GradeWheel()
    var isZero: Bool { amount == 0 && luminance == 0 }
}

public enum GrainStyle: String, Codable, Sendable, CaseIterable {
    case profile, fine, medium, coarse, color, mono, highISO

    public var title: String {
        switch self {
        case .profile: return "Film"
        case .fine: return "Fine"
        case .medium: return "Medium"
        case .coarse: return "Coarse"
        case .color: return "Colour"
        case .mono: return "Mono"
        case .highISO: return "High ISO"
        }
    }

    /// Preset grain structure. `nil` means "use the film profile's own grain".
    public var preset: GrainParameters? {
        switch self {
        case .profile: return nil
        case .fine: return GrainParameters(amplitude: 0.030, size: 1.0, roughness: 0.25, chroma: 0.4, shadowBias: 0.5)
        case .medium: return GrainParameters(amplitude: 0.045, size: 1.7, roughness: 0.45, chroma: 0.5, shadowBias: 0.5)
        case .coarse: return GrainParameters(amplitude: 0.065, size: 2.8, roughness: 0.7, chroma: 0.5, shadowBias: 0.55)
        case .color: return GrainParameters(amplitude: 0.045, size: 1.7, roughness: 0.5, chroma: 1.0, shadowBias: 0.5)
        case .mono: return GrainParameters(amplitude: 0.045, size: 1.7, roughness: 0.5, chroma: 0.0, shadowBias: 0.5)
        case .highISO: return GrainParameters(amplitude: 0.085, size: 2.2, roughness: 0.85, chroma: 0.75, shadowBias: 0.75)
        }
    }
}

public enum DateStampStyle: String, Codable, Sendable, CaseIterable { case off, classic, minimal }

/// Geometry edits. Coordinates are normalised to the uncropped, unrotated image.
public struct CropParameters: Codable, Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    /// Free rotation in degrees (-45...45) for straightening.
    public var straighten: Double
    /// Number of clockwise 90 degree turns (0...3).
    public var quarterTurns: Int
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    /// Keystone correction, -1...1.
    public var perspectiveH: Double
    public var perspectiveV: Double
    /// Locked aspect ratio (width / height) or nil for freeform.
    public var aspect: Double?

    public init(x: Double = 0, y: Double = 0, width: Double = 1, height: Double = 1, straighten: Double = 0, quarterTurns: Int = 0,
                flipHorizontal: Bool = false, flipVertical: Bool = false, perspectiveH: Double = 0, perspectiveV: Double = 0, aspect: Double? = nil) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.straighten = straighten; self.quarterTurns = quarterTurns
        self.flipHorizontal = flipHorizontal; self.flipVertical = flipVertical
        self.perspectiveH = perspectiveH; self.perspectiveV = perspectiveV; self.aspect = aspect
    }
    public static let identity = CropParameters()
    public var isIdentity: Bool { self == .identity }

    public var sanitized: CropParameters {
        var c = self
        c.width = clampD(width.isFinite ? width : 1, 0.05, 1); c.height = clampD(height.isFinite ? height : 1, 0.05, 1)
        c.x = clampD(x.isFinite ? x : 0, 0, 1 - c.width); c.y = clampD(y.isFinite ? y : 0, 0, 1 - c.height)
        c.straighten = clampD(straighten.isFinite ? straighten : 0, -45, 45)
        c.quarterTurns = ((quarterTurns % 4) + 4) % 4
        c.perspectiveH = clampD(perspectiveH.isFinite ? perspectiveH : 0, -1, 1); c.perspectiveV = clampD(perspectiveV.isFinite ? perspectiveV : 0, -1, 1)
        if let a = aspect { c.aspect = (a.isFinite && a > 0.1 && a < 10) ? a : nil }
        return c
    }
}

/// Every non-destructive adjustment the editor exposes.
///
/// All fields default to "no change", so an empty `EditParameters` renders the film profile
/// untouched. Effect fields that are `nil` inherit the profile's own value; setting them
/// overrides it. Sliders are stored in editor units (mostly -1...1) and mapped to engine
/// quantities in `ResolvedLook`.
public struct EditParameters: Codable, Equatable, Sendable {
    // Look
    public var intensity: Double = 1
    /// Two-dimensional look pad: x = cool(-1)...warm(+1) undertone, y = soft(-1)...punchy(+1) tone.
    public var padX: Double = 0
    public var padY: Double = 0
    public var undertone: Undertone = .neutral
    public var undertoneAmount: Double = 0.5

    // Light
    public var exposure: Double = 0          // stops, -4...4
    public var brightness: Double = 0
    public var contrast: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    public var whites: Double = 0
    public var blacks: Double = 0
    public var blackPoint: Double = 0
    public var highlightRollOff: Double = 0
    public var shadowDensity: Double = 0
    public var dynamicRange: Double = 0
    public var midtoneContrast: Double = 0
    public var curveLuma: CurvePoints = .identity
    public var curveRed: CurvePoints = .identity
    public var curveGreen: CurvePoints = .identity
    public var curveBlue: CurvePoints = .identity

    // Colour
    public var temperature: Double = 0       // -100...100 (cool...warm)
    public var tint: Double = 0              // -100...100 (green...magenta)
    public var saturation: Double = 0
    public var vibrance: Double = 0
    public var colorDensity: Double = 0
    public var hue: Double = 0               // degrees, -180...180
    public var hsl: [BandAdjustment] = Array(repeating: .zero, count: 8)
    public var gradeShadows: GradeWheel = .zero
    public var gradeMidtones: GradeWheel = .zero
    public var gradeHighlights: GradeWheel = .zero
    public var gradeBalance: Double = 0
    public var skinHue: Double = 0
    public var skinSaturation: Double = 0
    public var skinLuminance: Double = 0
    public var skinProtection: Double = 0

    // Effects (nil = inherit from the film profile)
    public var grainStyle: GrainStyle = .profile
    public var grainAmount: Double? = nil
    public var grainSize: Double? = nil
    public var grainRoughness: Double? = nil
    public var grainColor: Double? = nil
    public var halationIntensity: Double? = nil
    public var halationRadius: Double? = nil
    public var halationThreshold: Double? = nil
    public var bloom: Double? = nil
    public var diffusion: Double? = nil
    public var softFocus: Double = 0
    public var lensSoftness: Double = 0
    public var sharpness: Double? = nil
    public var clarity: Double = 0
    public var texture: Double = 0
    public var vignette: Double? = nil
    public var chromaticAberration: Double = 0
    public var fade: Double = 0
    public var dust: Double = 0
    public var scratches: Double = 0
    public var lightLeak: Double = 0
    public var dateStamp: DateStampStyle = .off
    public var noiseReduction: Double = 0.35

    // Geometry
    public var crop: CropParameters = .identity

    public init() {}

    public static let neutral = EditParameters()

    /// Copy with every value forced into its legal range (used for imports and before rendering).
    public var sanitized: EditParameters {
        var e = self
        func u(_ v: Double) -> Double { clampD(v.isFinite ? v : 0, -1, 1) }
        func p(_ v: Double) -> Double { clamp01(v.isFinite ? v : 0) }
        func o(_ v: Double?, _ lo: Double, _ hi: Double) -> Double? { v.flatMap { $0.isFinite ? clampD($0, lo, hi) : nil } }
        e.intensity = p(intensity); e.padX = u(padX); e.padY = u(padY); e.undertoneAmount = p(undertoneAmount)
        e.exposure = clampD(exposure.isFinite ? exposure : 0, -4, 4)
        e.brightness = u(brightness); e.contrast = u(contrast); e.highlights = u(highlights); e.shadows = u(shadows)
        e.whites = u(whites); e.blacks = u(blacks); e.blackPoint = u(blackPoint); e.highlightRollOff = u(highlightRollOff)
        e.shadowDensity = u(shadowDensity); e.dynamicRange = u(dynamicRange); e.midtoneContrast = u(midtoneContrast)
        e.curveLuma = curveLuma.sanitized; e.curveRed = curveRed.sanitized; e.curveGreen = curveGreen.sanitized; e.curveBlue = curveBlue.sanitized
        e.temperature = clampD(temperature.isFinite ? temperature : 0, -100, 100); e.tint = clampD(tint.isFinite ? tint : 0, -100, 100)
        e.saturation = u(saturation); e.vibrance = u(vibrance); e.colorDensity = u(colorDensity)
        e.hue = clampD(hue.isFinite ? hue : 0, -180, 180)
        var bands = hsl.prefix(8).map(\.sanitized)
        while bands.count < 8 { bands.append(.zero) }
        e.hsl = bands
        func w(_ g: GradeWheel) -> GradeWheel {
            GradeWheel(hue: g.hue.isFinite ? g.hue.truncatingRemainder(dividingBy: 360) : 0, amount: p(g.amount), luminance: u(g.luminance))
        }
        e.gradeShadows = w(gradeShadows); e.gradeMidtones = w(gradeMidtones); e.gradeHighlights = w(gradeHighlights)
        e.gradeBalance = u(gradeBalance)
        e.skinHue = u(skinHue); e.skinSaturation = u(skinSaturation); e.skinLuminance = u(skinLuminance); e.skinProtection = p(skinProtection)
        e.grainAmount = o(grainAmount, 0, 2); e.grainSize = o(grainSize, 0.25, 4); e.grainRoughness = o(grainRoughness, 0, 1); e.grainColor = o(grainColor, 0, 1)
        e.halationIntensity = o(halationIntensity, 0, 2); e.halationRadius = o(halationRadius, 0.25, 4); e.halationThreshold = o(halationThreshold, 0.1, 8)
        e.bloom = o(bloom, 0, 1); e.diffusion = o(diffusion, 0, 1)
        e.softFocus = p(softFocus); e.lensSoftness = p(lensSoftness); e.sharpness = o(sharpness, 0, 1)
        e.clarity = u(clarity); e.texture = u(texture); e.vignette = o(vignette, -1, 1)
        e.chromaticAberration = p(chromaticAberration); e.fade = p(fade); e.dust = p(dust); e.scratches = p(scratches); e.lightLeak = p(lightLeak)
        e.noiseReduction = p(noiseReduction)
        e.crop = crop.sanitized
        return e
    }

    /// True when only geometry differs from neutral (lets the renderer reuse a cached look).
    public var colorKey: EditParameters { var e = self; e.crop = .identity; return e }
}

// Tolerant decoding: unknown keys are ignored and missing keys fall back to defaults,
// so recipes written by older or newer app versions still open.
extension EditParameters {
    private struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: AnyKey.self)
        func k(_ s: String) -> AnyKey { AnyKey(stringValue: s)! }
        func d(_ s: String, _ v: inout Double) { if let x = try? c.decode(Double.self, forKey: k(s)) { v = x } }
        func od(_ s: String, _ v: inout Double?) { if let x = try? c.decode(Double.self, forKey: k(s)) { v = x } }
        func g<T: Decodable>(_ s: String, _ v: inout T) { if let x = try? c.decode(T.self, forKey: k(s)) { v = x } }
        d("intensity", &intensity); d("padX", &padX); d("padY", &padY); g("undertone", &undertone); d("undertoneAmount", &undertoneAmount)
        d("exposure", &exposure); d("brightness", &brightness); d("contrast", &contrast); d("highlights", &highlights); d("shadows", &shadows)
        d("whites", &whites); d("blacks", &blacks); d("blackPoint", &blackPoint); d("highlightRollOff", &highlightRollOff)
        d("shadowDensity", &shadowDensity); d("dynamicRange", &dynamicRange); d("midtoneContrast", &midtoneContrast)
        g("curveLuma", &curveLuma); g("curveRed", &curveRed); g("curveGreen", &curveGreen); g("curveBlue", &curveBlue)
        d("temperature", &temperature); d("tint", &tint); d("saturation", &saturation); d("vibrance", &vibrance)
        d("colorDensity", &colorDensity); d("hue", &hue); g("hsl", &hsl)
        g("gradeShadows", &gradeShadows); g("gradeMidtones", &gradeMidtones); g("gradeHighlights", &gradeHighlights); d("gradeBalance", &gradeBalance)
        d("skinHue", &skinHue); d("skinSaturation", &skinSaturation); d("skinLuminance", &skinLuminance); d("skinProtection", &skinProtection)
        g("grainStyle", &grainStyle); od("grainAmount", &grainAmount); od("grainSize", &grainSize); od("grainRoughness", &grainRoughness); od("grainColor", &grainColor)
        od("halationIntensity", &halationIntensity); od("halationRadius", &halationRadius); od("halationThreshold", &halationThreshold)
        od("bloom", &bloom); od("diffusion", &diffusion); d("softFocus", &softFocus); d("lensSoftness", &lensSoftness); od("sharpness", &sharpness)
        d("clarity", &clarity); d("texture", &texture); od("vignette", &vignette); d("chromaticAberration", &chromaticAberration)
        d("fade", &fade); d("dust", &dust); d("scratches", &scratches); d("lightLeak", &lightLeak); g("dateStamp", &dateStamp)
        d("noiseReduction", &noiseReduction); g("crop", &crop)
    }
}
