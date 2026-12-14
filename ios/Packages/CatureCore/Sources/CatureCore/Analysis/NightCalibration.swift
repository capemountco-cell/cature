import Foundation

/// How auto look adapts a film to a night scene.
///
/// Film stocks are built for normally exposed pictures: their toe deepens everything below
/// mid-grey. A night photograph is almost all below mid-grey, so the unadapted film pushes most
/// of it to black. Measured on public low-light photographs (Tools/NightBench), the night film
/// on its own turned 62% of pixels pure black (36% in the input) and kept a quarter of the tonal
/// steps in the shadows. These edits keep the film's colour and character while giving the
/// shadows back; they scale with how dark the scene is, so a lit street changes less than a
/// dark room.
public struct NightCalibration: Equatable, Sendable {
    /// Lifts the darkest stops (EditParameters.shadows).
    public var shadows: Double
    /// Negative eases the film's toe (EditParameters.shadowDensity).
    public var shadowDensity: Double
    /// Overall contrast change (EditParameters.contrast).
    public var contrast: Double
    /// Strength of the film itself (EditParameters.intensity).
    public var intensity: Double
    /// Mid-tone brightness (EditParameters.brightness).
    public var brightness: Double
    /// Mean display luma at and above which no adaptation is applied, and at and below which all of it is.
    public var lightLuma: Double
    public var darkLuma: Double

    public init(shadows: Double, shadowDensity: Double, contrast: Double, intensity: Double, brightness: Double,
                lightLuma: Double = 0.22, darkLuma: Double = 0.06) {
        self.shadows = shadows; self.shadowDensity = shadowDensity; self.contrast = contrast
        self.intensity = intensity; self.brightness = brightness
        self.lightLuma = lightLuma; self.darkLuma = darkLuma
    }

    public static let standard = NightCalibration(shadows: 0.35, shadowDensity: -0.5, contrast: -0.15, intensity: 0.85, brightness: 0)

    /// 0 for a normally lit frame, 1 for a very dark one.
    public func strength(meanLuma: Double) -> Double {
        guard lightLuma > darkLuma else { return 1 }
        return 1 - smoothstep(darkLuma, lightLuma, meanLuma)
    }

    /// The edits auto look applies on top of the film it picked for a night scene.
    public func edits(meanLuma: Double) -> EditParameters {
        let k = strength(meanLuma: meanLuma)
        var e = EditParameters()
        e.shadows = shadows * k
        e.shadowDensity = shadowDensity * k
        e.contrast = contrast * k
        e.intensity = 1 - (1 - intensity) * k
        e.brightness = brightness * k
        return e
    }
}

public extension SceneIntelligence {
    /// Edits auto look applies with the film it picks. Only night scenes are adapted.
    static func autoEdits(for scene: SceneKind, histogram: Histogram, calibration: NightCalibration = .standard) -> EditParameters {
        guard scene == .night, histogram.sampleCount > 0 else { return EditParameters() }
        return calibration.edits(meanLuma: histogram.meanLuma)
    }
}
