import CoreImage
import ImageIO
import CatureCore

/// A picture ready to enter the look pipeline.
struct SceneImage {
    /// Scene-linear (RAW) or display-linear (processed) pixels in the working space, extent at the origin.
    var image: CIImage
    var kind: SourceKind
    /// Size of the full-resolution, uncropped frame this image was derived from.
    var fullSize: CGSize

    /// Ratio of this image to the 12 MP reference frame; keeps grain and optics resolution independent.
    var renderScale: Double { GrainModel.renderScale(longEdge: Double(image.longEdge)) }
}

/// What is stored on disk for one photograph.
enum DevelopSource: Equatable {
    case raw(URL)
    case bracket([URL], biases: [Double])
    case processed(URL)

    var urls: [URL] {
        switch self {
        case .raw(let u), .processed(let u): return [u]
        case .bracket(let u, _): return u
        }
    }
}

/// RAW development front end.
///
/// **Handled by Apple's RAW decoder (`CIRAWFilter`)**: black-level subtraction, sensor
/// normalisation and linearisation, demosaicing, lens shading / distortion correction (from DNG
/// opcodes), the camera-to-XYZ colour matrices with as-shot white balance, baseline exposure,
/// and noise reduction at the amounts Cature requests.
///
/// **Deliberately switched off**: the decoder's tone curve (`boostAmount = 0`), shadow boost,
/// gamut mapping, sharpening and - for ProRAW - Apple's local tone map. The output is therefore
/// scene-linear data with highlights preserved above 1.0.
///
/// **Everything after this point is Cature's own**: chromatic adaptation, exposure, film colour
/// response, density, tone curve, gamut compression, grain, halation and output sharpening.
enum RAWDecoder {
    struct Options {
        /// Decode at a fraction of native size (previews); 1 = full resolution.
        var scale: CGFloat = 1
        var draft: Bool = false
        /// 0...1 from the editor's noise reduction slider.
        var noiseReduction: Double = 0.35
    }

    static func isRAW(_ url: URL) -> Bool { ["dng", "raw", "arw", "cr2", "cr3", "nef", "raf", "orf", "rw2"].contains(url.pathExtension.lowercased()) }

    static func decode(_ url: URL, options: Options = Options()) -> CIImage? {
        guard let filter = CIRAWFilter(imageURL: url) else { return nil }
        return configure(filter, options: options)
    }

    static func decode(data: Data, options: Options = Options()) -> CIImage? {
        guard let filter = CIRAWFilter(imageData: data, identifierHint: "com.adobe.raw-image") else { return nil }
        return configure(filter, options: options)
    }

    private static func configure(_ f: CIRAWFilter, options: Options) -> CIImage? {
        // Linear, un-toned output.
        f.boostAmount = 0
        f.boostShadowAmount = 0
        f.isGamutMappingEnabled = false
        f.extendedDynamicRangeAmount = 2
        // Texture is Cature's job: no decoder sharpening, restrained noise reduction.
        if f.isSharpnessSupported { f.sharpnessAmount = 0 }
        if f.isLuminanceNoiseReductionSupported { f.luminanceNoiseReductionAmount = Float(options.noiseReduction * 0.6) }
        if f.isColorNoiseReductionSupported { f.colorNoiseReductionAmount = Float(min(1, 0.35 + options.noiseReduction * 0.65)) }
        if f.isLocalToneMapSupported { f.localToneMapAmount = 0 }
        if f.isLensCorrectionSupported { f.isLensCorrectionEnabled = true }
        f.isDraftModeEnabled = options.draft
        if options.scale < 1 { f.scaleFactor = Float(max(0.05, options.scale)) }
        return f.outputImage?.atOrigin
    }

    /// Native (orientation-corrected) pixel size without decoding.
    static func nativeSize(_ url: URL) -> CGSize? {
        if let f = CIRAWFilter(imageURL: url) {
            let s = f.nativeSize
            let swap = [CGImagePropertyOrientation.left, .right, .leftMirrored, .rightMirrored].contains(f.orientation)
            return swap ? CGSize(width: s.height, height: s.width) : s
        }
        return nil
    }

    static func imageProperties(_ url: URL) -> [String: Any] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else { return [:] }
        return props
    }

    /// Loads an already-rendered picture (HEIC/JPEG/TIFF/PNG) as display-linear data.
    static func loadProcessed(_ url: URL, maxLongEdge: CGFloat? = nil) -> CIImage? {
        guard var image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        image = image.atOrigin
        if let m = maxLongEdge { image = image.fitted(longEdge: m) }
        return image
    }
}
