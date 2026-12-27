import CoreImage
import Vision
import CatureCore

/// Cinematic Fusion: aligns and merges a bracket of RAW frames in scene-linear light.
///
/// Frame acquisition lives in `CameraEngine`; the weighting maths is `CatureCore.FusionMath`
/// (unit-tested on the CPU) and runs here as the `catureFuse2/3` Metal kernels.
enum FusionEngine {
    struct Result {
        var image: CIImage
        var decision: FusionMath.Decision
    }

    /// - Parameter frames: decoded scene-linear frames with their exposure bias; the first is the reference.
    static func fuse(_ frames: [(image: CIImage, bias: Double)], align: Bool = true) -> Result {
        guard let reference = frames.first else {
            return Result(image: CIImage.empty(), decision: .init(outcome: .fallbackSingleFrame, reason: "No frames."))
        }
        let ref = reference.image.atOrigin
        let extent = ref.extent
        let others = Array(frames.dropFirst().prefix(2))
        guard !others.isEmpty, Kernels.fuse2 != nil, Kernels.fuse3 != nil else {
            return Result(image: ref, decision: FusionMath.decide(frameCount: 1, maxAlignmentShift: 0, longEdge: Double(ref.longEdge), ghostFraction: 0))
        }

        // Normalise every frame to the reference exposure, then register it to the reference.
        var maxShift = 0.0
        var aligned: [(CIImage, Double)] = []
        for f in others {
            var img = f.image.atOrigin
            let gain = CGFloat(FusionMath.Frame(bias: f.bias).normalizationGain)
            img = img.gained(gain, gain, gain)
            if align, let t = translation(from: img, to: ref) {
                maxShift = max(maxShift, Double(hypot(t.tx, t.ty)))
                img = img.transformed(by: t)
            }
            aligned.append((img.clampedToExtent().cropped(to: extent), f.bias))
        }

        // The brightest value in the reference stands in for the sensor's clipping level.
        let peak = RenderContext.shared.average(ref.fitted(longEdge: 512), maximum: true)
        let white = Double(max(0.5, max(peak.x, max(peak.y, peak.z))))

        // How much of the frame moved?
        var ghost = 0.0
        if let k = Kernels.ghostMask {
            for (img, bias) in aligned {
                if let mask = k.apply(extent: extent, arguments: [ref, img, bias, white]) {
                    ghost = max(ghost, Double(RenderContext.shared.average(mask.fitted(longEdge: 512)).x))
                }
            }
        }

        let decision = FusionMath.decide(frameCount: aligned.count + 1, maxAlignmentShift: maxShift, longEdge: Double(ref.longEdge), ghostFraction: ghost)
        guard decision.outcome == .fuse else { return Result(image: ref, decision: decision) }

        let merged: CIImage?
        if aligned.count >= 2 {
            merged = Kernels.fuse3?.apply(extent: extent, arguments: [ref, aligned[0].0, aligned[1].0, CIVector(x: aligned[0].1, y: aligned[1].1), white])
        } else {
            merged = Kernels.fuse2?.apply(extent: extent, arguments: [ref, aligned[0].0, aligned[0].1, white])
        }
        guard let out = merged else {
            return Result(image: ref, decision: .init(outcome: .fallbackSingleFrame, reason: "The merge kernel was unavailable."))
        }
        return Result(image: out, decision: decision)
    }

    /// Translational registration of `image` onto `reference` using Vision, measured on
    /// tone-compressed thumbnails so differently exposed frames still correlate.
    static func translation(from image: CIImage, to reference: CIImage) -> CGAffineTransform? {
        let target: CGFloat = 1024
        let s = min(1, target / reference.longEdge)
        func prep(_ i: CIImage) -> CIImage {
            i.scaled(by: s)
                .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1), "inputMaxComponents": CIVector(x: 4, y: 4, z: 4, w: 1)])
                .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.4])
        }
        let request = VNTranslationalImageRegistrationRequest(targetedCIImage: prep(image), options: [:])
        let handler = VNImageRequestHandler(ciImage: prep(reference), options: [:])
        do {
            try handler.perform([request])
            guard let obs = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
            let t = obs.alignmentTransform
            return CGAffineTransform(translationX: t.tx / s, y: t.ty / s)
        } catch {
            return nil
        }
    }
}
