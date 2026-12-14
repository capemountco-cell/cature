import Foundation

/// Reference maths for Cinematic Fusion, Cature's own bracketed-RAW merge.
///
/// Every frame is first normalised to the reference exposure (divided by 2^bias), so all
/// frames describe the same scene radiance and differ only in noise and clipping. The merge
/// is then a per-pixel weighted mean in scene-linear light, which is why the result needs no
/// "HDR look" tone mapping: it is simply a cleaner, less clipped negative.
public enum FusionMath {
    public struct Frame: Equatable, Sendable {
        /// Exposure bias in stops relative to the reference frame.
        public var bias: Double
        public init(bias: Double) { self.bias = bias }
        /// Multiplier that converts this frame's values to reference exposure.
        public var normalizationGain: Double { pow(2, -bias) }
    }

    /// Sensor-referred level (in the frame's own, un-normalised units) where clipping begins.
    public static let clipStart = 0.80
    public static let clipEnd = 0.98

    /// Confidence that a pixel value is not clipped. `raw` is the frame's own maximum channel, 0...1 of sensor range.
    public static func clipWeight(raw: Double) -> Double { 1 - smoothstep(clipStart, clipEnd, raw) }

    /// Relative signal-to-noise weight. Photon shot noise makes variance proportional to signal,
    /// so after normalisation a frame exposed 2^bias longer has 2^bias less variance.
    public static func noiseWeight(bias: Double) -> Double { pow(2, bias) }

    /// Ghost rejection: how far a normalised frame may differ from the reference before it is
    /// treated as subject motion. The tolerance follows the expected noise (shot + read).
    public static func ghostWeight(reference: Double, candidate: Double, bias: Double, sensitivity: Double = 1) -> Double {
        let sigma = 0.02 + 0.12 * max(reference, 0) * max(1, pow(2, -bias * 0.5))
        let d = abs(candidate - reference) / (sigma / max(sensitivity, 0.1))
        return 1 - smoothstep(2.0, 4.0, d)
    }

    /// Merges normalised samples of one pixel. `samples[i]` is the scene-linear value from
    /// `frames[i]` (already multiplied by its normalisation gain); `frames[referenceIndex]`
    /// anchors ghost detection and is always kept unless it is clipped.
    public static func merge(samples: [Vec3], frames: [Frame], referenceIndex: Int, sensorWhite: Double = 1) -> Vec3 {
        precondition(samples.count == frames.count && !samples.isEmpty)
        let ref = samples[referenceIndex]
        let refLuma = ref.maxComponent
        let refClip = clipWeight(raw: refLuma / sensorWhite)
        var acc = Vec3.zero, total = 0.0
        for (i, f) in frames.enumerated() {
            let raw = samples[i].maxComponent / f.normalizationGain / sensorWhite
            var w = clipWeight(raw: raw) * noiseWeight(bias: f.bias)
            if i != referenceIndex {
                // Where the reference itself is clipped it can't judge motion, so trust the darker frame.
                let g = ghostWeight(reference: refLuma, candidate: samples[i].maxComponent, bias: f.bias)
                w *= lerp(1, g, refClip)
            }
            acc = acc + samples[i] * w; total += w
        }
        if total < 1e-6 {
            // Everything clipped: fall back to the darkest frame, which holds the most highlight detail.
            let darkest = frames.indices.min { frames[$0].bias < frames[$1].bias }!
            return samples[darkest]
        }
        return acc / total
    }

    /// Decides whether a bracket is safe to fuse. Large global motion or too much rejected
    /// area means a single frame gives the better photograph.
    public struct Decision: Equatable, Sendable {
        public enum Outcome: String, Sendable { case fuse, fallbackSingleFrame }
        public var outcome: Outcome
        public var reason: String

        public init(outcome: Outcome, reason: String) {
            self.outcome = outcome
            self.reason = reason
        }
    }

    public static func decide(frameCount: Int, maxAlignmentShift: Double, longEdge: Double, ghostFraction: Double) -> Decision {
        if frameCount < 2 { return Decision(outcome: .fallbackSingleFrame, reason: "Only one frame was captured.") }
        if maxAlignmentShift > longEdge * 0.04 {
            return Decision(outcome: .fallbackSingleFrame, reason: "The camera moved too much between exposures.")
        }
        if ghostFraction > 0.35 {
            return Decision(outcome: .fallbackSingleFrame, reason: "Too much of the scene moved between exposures.")
        }
        return Decision(outcome: .fuse, reason: "Merged \(frameCount) exposures.")
    }

    /// Exposure biases for a bracket of `count` frames, reference first.
    public static func bracketBiases(count: Int, lowLight: Bool) -> [Double] {
        switch count {
        case ..<2: return [0]
        case 2: return lowLight ? [0, 1.5] : [0, -2]
        default: return lowLight ? [0, -1.5, 1.5] : [0, -2, 1.5]
        }
    }
}
