import Foundation

/// Version of the rendering maths. Stored with every photo and recipe so that a later engine
/// can keep rendering old edits exactly as they were, or offer to re-develop them.
public enum RenderEngine {
    public static let version = 1
    public static let supportedVersions: ClosedRange<Int> = 1...1
}

/// Where the pixels came from, which decides how they enter the scene-linear pipeline.
public enum SourceKind: String, Codable, Sendable {
    /// Scene-linear data decoded from RAW (Bayer RAW, ProRAW or a Cature fusion merge).
    case sceneLinear
    /// An already tone-mapped picture (HEIC/JPEG or a video frame). It is un-rendered through
    /// the inverse of the neutral curve first; an approximation, and labelled as such in the UI.
    case displayReferred
}

/// Spatial (non-pointwise) effects after profile + edits have been combined.
public struct EffectsPlan: Equatable, Sendable {
    public var grain: GrainParameters
    public var halation: HalationParameters
    public var bloom: Double
    public var diffusion: Double
    public var softFocus: Double
    public var lensSoftness: Double
    public var sharpness: Double
    public var clarity: Double
    public var texture: Double
    public var vignette: Double
    public var chromaticAberration: Double
    public var dust: Double
    public var scratches: Double
    public var lightLeak: Double
    public var dateStamp: DateStampStyle
    public var noiseReduction: Double
}

/// A film profile and a set of edits flattened into the exact quantities the engine renders with.
public struct ResolvedLook: Sendable {
    public let profile: FilmProfile
    public let edits: EditParameters
    public let effects: EffectsPlan

    /// Linear pre-transform (exposure gain x white balance) applied before any spatial effect.
    public let preMatrix: Mat3
    public let exposureGain: Double

    // Pointwise state
    let mix1: Mat3
    let monoWeights: Vec3
    let monoAmount: Double
    let curveR: ToneCurve, curveG: ToneCurve, curveB: ToneCurve, curveN: ToneCurve
    let perChannelMix: Double
    let density: Double
    let shadows: Double, highlights: Double, dynamicRange: Double
    let saturation: Double, vibrance: Double, highlightDesat: Double
    let bands: [BandAdjustment]
    let hasBands: Bool
    let hueRotate: Double
    let shadowTint: (Double, Double), highlightTint: (Double, Double), overallTint: (Double, Double)
    let monoTone: (Double, Double)
    let gradeS: GradeWheel, gradeM: GradeWheel, gradeH: GradeWheel
    let gradeBalance: Double
    let hasGrade: Bool
    let skinHue: Double, skinSat: Double, skinLum: Double, skinProtect: Double
    let midContrast: Double
    let whites: Double, blacks: Double, blackPoint: Double
    let lumaCurve: CurveEvaluator, redCurve: CurveEvaluator, greenCurve: CurveEvaluator, blueCurve: CurveEvaluator
    let hasCurves: Bool

    public init(profile rawProfile: FilmProfile, edits rawEdits: EditParameters) {
        let p = rawProfile.sanitized
        let e = rawEdits.sanitized
        let n = FilmProfile.neutral.sanitized
        let i = e.intensity
        profile = p; edits = e

        // --- Linear pre-transform -------------------------------------------------------
        let gain = pow(2, e.exposure + p.exposureBias * i)
        exposureGain = gain
        let mired = p.warmth * i + e.temperature * 1.5 + e.padX * 40
        let tint = p.tintBias * i + e.tint * 0.5
        let sceneMired = clampD(1e6 / 6504 - mired, 1e6 / 15000, 1e6 / 1800)
        var wb = ChromaticAdaptation.rgbMatrix(sceneKelvin: mired == 0 ? 6504 : 1e6 / sceneMired, tint: tint, in: .rec2020)
        // Keep 18% grey at the same luminance so white balance never changes exposure.
        let lw = RGBSpace.rec2020.luminanceWeights
        let greyY = lw.dot(wb * Vec3(1))
        wb = Mat3(wb.m.map { $0 / greyY })
        preMatrix = Mat3(wb.m.map { $0 * gain })

        // --- Scene-referred colour ------------------------------------------------------
        let balance = Vec3.mix(.one, p.printBalance, i)
        let balanceNorm = balance / lw.dot(balance)
        mix1 = Mat3.identity.mixed(with: p.crosstalkMatrix, i) * Mat3.diagonal(balanceNorm)
        if let m = p.monochrome {
            let s = m.weights.x + m.weights.y + m.weights.z
            monoWeights = abs(s) > 1e-6 ? m.weights / s : lw
            monoAmount = i
            monoTone = (m.toneA * i, m.toneB * i)
        } else {
            monoWeights = lw; monoAmount = 0; monoTone = (0, 0)
        }
        density = lerp(n.density, p.density, i) + e.colorDensity * 0.5
        shadows = e.shadows * 1.6
        highlights = e.highlights * 1.6
        dynamicRange = e.dynamicRange * 0.3

        // --- Tone -----------------------------------------------------------------------
        var tone = n.tone.mixed(with: p.tone, i)
        tone.contrast *= pow(2, e.contrast * 0.6 + e.padY * 0.3)
        tone.shoulder *= pow(2, -e.highlightRollOff * 0.8)
        tone.toe += e.shadowDensity * 0.7 + max(0, e.padY) * 0.15
        tone.midGrey *= pow(2, e.brightness * 0.9)
        tone.blackLift += e.fade * 0.09
        tone.whiteLevel -= e.fade * 0.07
        let cc = Vec3.mix(.one, p.channelContrast, i)
        curveR = Self.channelCurve(tone, cc.x); curveG = Self.channelCurve(tone, cc.y)
        curveB = Self.channelCurve(tone, cc.z); curveN = ToneCurve(tone)
        perChannelMix = lerp(n.perChannelMix, p.perChannelMix, i)

        // --- Perceptual colour ----------------------------------------------------------
        saturation = max(0, lerp(n.saturation, p.saturation, i) * (1 + e.saturation))
        vibrance = e.vibrance
        highlightDesat = lerp(n.highlightDesaturation, p.highlightDesaturation, i)
        var b: [BandAdjustment] = []
        for band in HueBand.allCases {
            let pb = p.band(band), ub = e.hsl[band.rawValue]
            b.append(BandAdjustment(hue: pb.hue * i + ub.hue * 30, saturation: pb.saturation * i + ub.saturation, luminance: pb.luminance * i + ub.luminance))
        }
        bands = b
        hasBands = b.contains { !$0.isZero }
        hueRotate = e.hue * .pi / 180
        shadowTint = (p.shadowTint[0] * i, p.shadowTint[1] * i)
        highlightTint = (p.highlightTint[0] * i, p.highlightTint[1] * i)
        let ut = e.undertone.ab
        overallTint = (ut.0 * e.undertoneAmount, ut.1 * e.undertoneAmount)
        gradeS = e.gradeShadows; gradeM = e.gradeMidtones; gradeH = e.gradeHighlights
        gradeBalance = e.gradeBalance
        hasGrade = !(gradeS.isZero && gradeM.isZero && gradeH.isZero)
        skinHue = e.skinHue * 15 * .pi / 180; skinSat = e.skinSaturation * 0.5; skinLum = e.skinLuminance * 0.08
        skinProtect = e.skinProtection
        midContrast = e.midtoneContrast * 0.45
        whites = e.whites * 0.3; blacks = e.blacks * 0.1; blackPoint = e.blackPoint * 0.06
        lumaCurve = CurveEvaluator(e.curveLuma); redCurve = CurveEvaluator(e.curveRed)
        greenCurve = CurveEvaluator(e.curveGreen); blueCurve = CurveEvaluator(e.curveBlue)
        hasCurves = !(lumaCurve.isIdentity && redCurve.isIdentity && greenCurve.isIdentity && blueCurve.isIdentity)

        // --- Spatial effects ------------------------------------------------------------
        var grain: GrainParameters
        if let preset = e.grainStyle.preset {
            grain = preset
        } else {
            grain = p.grain; grain.amplitude *= i
        }
        grain.amplitude *= e.grainAmount ?? 1
        grain.size *= e.grainSize ?? 1
        if let r = e.grainRoughness { grain.roughness = r }
        if let c = e.grainColor { grain.chroma = c }
        if p.monochrome != nil && i > 0.5 && e.grainColor == nil { grain.chroma = 0 }

        var hal = p.halation
        hal.intensity = e.halationIntensity ?? (p.halation.intensity * i)
        hal.radius *= e.halationRadius ?? 1
        if let t = e.halationThreshold { hal.threshold = t }

        effects = EffectsPlan(grain: grain.sanitized, halation: hal.sanitized,
                              bloom: e.bloom ?? p.bloom * i, diffusion: e.diffusion ?? p.diffusion * i,
                              softFocus: e.softFocus, lensSoftness: e.lensSoftness,
                              sharpness: e.sharpness ?? p.sharpness, clarity: e.clarity, texture: e.texture,
                              vignette: e.vignette ?? p.vignette * i, chromaticAberration: e.chromaticAberration,
                              dust: e.dust, scratches: e.scratches, lightLeak: e.lightLeak, dateStamp: e.dateStamp,
                              noiseReduction: e.noiseReduction)
    }

    private static func channelCurve(_ tone: ToneParameters, _ k: Double) -> ToneCurve {
        var t = tone; t.contrast *= k; return ToneCurve(t)
    }
}
