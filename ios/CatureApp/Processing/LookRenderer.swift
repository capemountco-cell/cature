import CoreImage
import CoreGraphics
import CatureCore

/// Applies a `ResolvedLook` to a `SceneImage` on the GPU.
///
/// Order of operations (see Documentation/PhotographicPipeline.md):
///   1. linear pre-transform: exposure x chromatic adaptation          (CIColorMatrix)
///   2. lens softness, chromatic aberration                             (blur / Metal kernel)
///   3. halation, bloom, diffusion - light scattering, scene-linear    (Metal kernel + blur)
///   4. the look: shaper -> 3D LUT baked from CatureCore.ColorPipeline (CIColorCube)
///   5. clarity, texture, output sharpening                             (unsharp mask)
///   6. vignette, dust, scratches, light leak                           (Metal kernels)
///   7. film grain                                                      (Metal kernel)
///   8. geometry: orientation, straighten, perspective, crop
///   9. date stamp
final class LookRenderer {
    static let shared = LookRenderer()

    struct Options {
        /// LUT resolution: 33 while a slider is moving, 64 for settled previews and exports.
        var lutSize: Int = 64
        var gamut: ResolvedLook.OutputGamut = .displayP3
        /// Stable identifier of the photograph; seeds grain, dust and leaks.
        var seedID: String = "cature"
        var applyGeometry: Bool = true
        var dateStamp: Date? = nil
        /// Skip texture stages (used by the live viewfinder, where they would only shimmer).
        var includeTexture: Bool = true
    }

    // MARK: LUT cache

    private struct LUTKey: Hashable {
        let look: Data
        let source: SourceKind
        let size: Int
        let gamut: ResolvedLook.OutputGamut
    }

    private var cache: [LUTKey: Data] = [:]
    private var cacheOrder: [LUTKey] = []
    private let lock = NSLock()
    private let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }()

    /// Bakes (or fetches) the look LUT as `CIColorCube` data.
    func cubeData(for look: ResolvedLook, source: SourceKind, size: Int, gamut: ResolvedLook.OutputGamut) -> Data {
        var keyData = (try? encoder.encode(look.profile)) ?? Data()
        keyData.append((try? encoder.encode(look.edits.colorKey)) ?? Data())
        let key = LUTKey(look: keyData, source: source, size: size, gamut: gamut)
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let lut = LookLUT.bake(look, source: source, size: size, gamut: gamut)
        let data = lut.data.withUnsafeBufferPointer { Data(buffer: $0) }
        lock.lock()
        cache[key] = data; cacheOrder.append(key)
        while cacheOrder.count > 6 { cache.removeValue(forKey: cacheOrder.removeFirst()) }
        lock.unlock()
        return data
    }

    // MARK: Render

    func render(_ scene: SceneImage, look: ResolvedLook, options: Options = Options()) -> CIImage {
        let fx = look.effects
        let extent = scene.image.extent
        let longEdge = scene.image.longEdge
        let scale = scene.renderScale
        let seeds = GrainModel.seeds(for: options.seedID)
        var image = scene.image

        // 1. Linear pre-transform (RAW sources; processed sources carry it inside the LUT).
        if scene.kind == .sceneLinear { image = image.multiplied(by: look.preMatrix) }

        // 2. Lens character.
        if fx.lensSoftness > 0 { image = image.blurred(CGFloat(fx.lensSoftness) * longEdge * 0.0018) }
        if fx.softFocus > 0 {
            image = image.mixed(with: image.blurred(longEdge * 0.012), CGFloat(fx.softFocus) * 0.45)
        }
        if fx.chromaticAberration > 0, let k = Kernels.chromaticAberration {
            let amount = fx.chromaticAberration * 0.004
            let args: [Any] = [image.clampedToExtent(), CIVector(x: extent.midX, y: extent.midY, z: amount)]
            if let out = k.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -r.width * 0.01 - 4, dy: -r.height * 0.01 - 4) }, arguments: args) {
                image = out
            }
        }

        // 3. Light scattering in scene-linear light.
        // Processed sources top out at 1.0, so thresholds are brought down into their range.
        let displayReferred = scene.kind == .displayReferred
        if options.includeTexture || fx.halation.intensity > 0.3 {
            if fx.halation.intensity > 0.001, let k = Kernels.halationSource {
                let h = fx.halation
                let threshold = displayReferred ? min(0.9, 0.45 + h.threshold * 0.2) : h.threshold
                if let src = k.apply(extent: extent, arguments: [image, CIVector(x: threshold, y: h.falloff)]) {
                    // Two radii: a tight core and a wide skirt, like scatter in the film base.
                    let r = CGFloat(h.radius) * longEdge
                    let core = src.blurred(r * 0.45), skirt = src.blurred(r * 1.6)
                    let glow = core.mixed(with: skirt, 0.45)
                    let gain = h.intensity * (displayReferred ? 0.7 : 1.0)
                    // Red layer first, with a weaker orange (red + green) component; blue is untouched.
                    image = image.adding(glow, gain: (CGFloat(gain * h.red), CGFloat(gain * h.orange * 0.45), CGFloat(gain * 0.02)))
                }
            }
            if fx.bloom > 0.001, let k = Kernels.halationSource {
                let threshold = displayReferred ? 0.7 : 1.4
                if let src = k.apply(extent: extent, arguments: [image, CIVector(x: threshold, y: 2.0)]) {
                    let glow = src.blurred(longEdge * 0.03).mixed(with: src.blurred(longEdge * 0.008), 0.5)
                    let g = CGFloat(fx.bloom * 0.6)
                    image = image.adding(glow, gain: (g, g, g))
                }
            }
            if fx.diffusion > 0.001 {
                // A diffusion filter trades a little local contrast for a veil of scattered light.
                let veil = image.blurred(longEdge * 0.02)
                image = image.mixed(with: veil, CGFloat(fx.diffusion) * 0.35)
            }
        }

        // 4. The look.
        let shaper: LUTShaper = scene.kind == .sceneLinear ? .scene : .display
        let cube = cubeData(for: look, source: scene.kind, size: options.lutSize, gamut: options.gamut)
        let inv = CGFloat(1 / shaper.maximum)
        image = image
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                         "inputMaxComponents": CIVector(x: CGFloat(shaper.maximum), y: CGFloat(shaper.maximum), z: CGFloat(shaper.maximum), w: 1)])
            .gained(inv, inv, inv)
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / shaper.power])
            .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": options.lutSize, "inputCubeData": cube])
            .cropped(to: extent)

        // 5. Local contrast and sharpening (display-linear).
        if fx.clarity != 0 {
            image = image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: longEdge * 0.018, kCIInputIntensityKey: fx.clarity * 0.55]).cropped(to: extent)
        }
        if fx.texture != 0 {
            image = image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(1.5, longEdge * 0.0022), kCIInputIntensityKey: fx.texture * 0.7]).cropped(to: extent)
        }
        if fx.sharpness > 0.001 && options.includeTexture {
            image = image.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: fx.sharpness * 0.7, kCIInputRadiusKey: max(0.6, 1.4 * scale)]).cropped(to: extent)
        }

        // 6. Vignette and physical defects.
        if abs(fx.vignette) > 0.001, let k = Kernels.vignette {
            let radius = 0.5 * (extent.width * extent.width + extent.height * extent.height).squareRoot() * 1.05
            if let out = k.apply(extent: extent, arguments: [image, CIVector(x: extent.midX, y: extent.midY, z: radius, w: CGFloat(fx.vignette))]) { image = out }
        }
        if options.includeTexture {
            if fx.dust > 0.001 || fx.scratches > 0.001, let k = Kernels.dust {
                if let out = k.apply(extent: extent, arguments: [image, CIVector(x: CGFloat(fx.dust), y: CGFloat(fx.scratches), z: CGFloat(1 / scale), w: CGFloat(seeds.1))]) { image = out }
            }
            if fx.lightLeak > 0.001, let k = Kernels.lightLeak {
                if let out = k.apply(extent: extent, arguments: [image, CIVector(x: extent.width, y: extent.height, z: CGFloat(fx.lightLeak), w: CGFloat(seeds.2))]) { image = out }
            }
            // 7. Grain.
            if fx.grain.amplitude > 0.0005, let k = Kernels.grain {
                let g = fx.grain
                let args: [Any] = [image, CIVector(x: CGFloat(seeds.0), y: CGFloat(seeds.1), z: CGFloat(seeds.2)),
                                   CIVector(x: CGFloat(g.amplitude), y: CGFloat(g.size), z: CGFloat(g.roughness), w: CGFloat(g.chroma)),
                                   CIVector(x: CGFloat(g.shadowBias), y: CGFloat(1 / scale))]
                if let out = k.apply(extent: extent, arguments: args) { image = out }
            }
        }
        image = image.applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                                  "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])

        // 8. Geometry.
        if options.applyGeometry { image = Geometry.apply(look.edits.crop, to: image) }

        // 9. Date stamp.
        if fx.dateStamp != .off, let date = options.dateStamp, options.includeTexture {
            image = DateStamp.overlay(on: image, date: date, style: fx.dateStamp)
        }
        return image
    }
}

/// Orientation, straightening, keystone correction and crop.
enum Geometry {
    static func apply(_ crop: CropParameters, to input: CIImage) -> CIImage {
        guard !crop.isIdentity else { return input }
        var image = input.atOrigin

        if crop.flipHorizontal { image = image.transformed(by: CGAffineTransform(scaleX: -1, y: 1)).atOrigin }
        if crop.flipVertical { image = image.transformed(by: CGAffineTransform(scaleX: 1, y: -1)).atOrigin }
        if crop.quarterTurns != 0 {
            // Core Image's y axis points up, so a clockwise turn is a negative rotation.
            image = image.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(crop.quarterTurns) * .pi / 2)).atOrigin
        }

        let frame = image.extent
        if crop.perspectiveH != 0 || crop.perspectiveV != 0 {
            let w = frame.width, h = frame.height
            let dx = CGFloat(crop.perspectiveV) * w * 0.18, dy = CGFloat(crop.perspectiveH) * h * 0.18
            // Positive vertical keystone narrows the top edge; positive horizontal narrows the right edge.
            let tl = CGPoint(x: max(0, dx), y: h - max(0, -dy)), tr = CGPoint(x: w - max(0, dx), y: h - max(0, dy))
            let bl = CGPoint(x: max(0, -dx), y: max(0, -dy)), br = CGPoint(x: w - max(0, -dx), y: max(0, dy))
            let warped = image.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": CIVector(cgPoint: tl), "inputTopRight": CIVector(cgPoint: tr),
                "inputBottomLeft": CIVector(cgPoint: bl), "inputBottomRight": CIVector(cgPoint: br),
            ])
            // Keep the largest axis-aligned rectangle that is fully covered.
            let inset = CGRect(x: abs(dx), y: abs(dy), width: w - 2 * abs(dx), height: h - 2 * abs(dy))
            image = warped.cropped(to: inset).atOrigin
        }

        var work = image.extent
        if crop.straighten != 0 {
            let theta = CGFloat(crop.straighten) * .pi / 180
            let w = work.width, h = work.height
            // Scale up just enough that the rotated picture still covers the frame (no empty corners).
            let s = abs(cos(theta)) + abs(sin(theta)) * max(w / h, h / w)
            let t = CGAffineTransform(translationX: work.midX, y: work.midY).rotated(by: theta).scaledBy(x: s, y: s).translatedBy(x: -work.midX, y: -work.midY)
            image = image.transformed(by: t).cropped(to: work)
            work = image.extent
        }

        // Crop rectangle is stored top-left based; Core Image is bottom-left based.
        let rect = CGRect(x: work.minX + CGFloat(crop.x) * work.width,
                          y: work.minY + (1 - CGFloat(crop.y) - CGFloat(crop.height)) * work.height,
                          width: CGFloat(crop.width) * work.width, height: CGFloat(crop.height) * work.height).integral
        return image.cropped(to: rect.intersection(work)).atOrigin
    }

    /// Output size after geometry, without rendering.
    static func outputSize(for size: CGSize, crop: CropParameters) -> CGSize {
        var s = crop.quarterTurns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
        s.width -= 2 * abs(CGFloat(crop.perspectiveV)) * s.width * 0.18
        s.height -= 2 * abs(CGFloat(crop.perspectiveH)) * s.height * 0.18
        return CGSize(width: (s.width * CGFloat(crop.width)).rounded(), height: (s.height * CGFloat(crop.height)).rounded())
    }
}

/// The glowing orange date imprint of a 90s compact camera.
enum DateStamp {
    static func text(for date: Date, style: DateStampStyle) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = style == .classic ? "''yy MM dd" : "yyyy.MM.dd"
        return f.string(from: date)
    }

    static func overlay(on image: CIImage, date: Date, style: DateStampStyle) -> CIImage {
        let extent = image.extent
        let size = max(10, min(extent.width, extent.height) * 0.032)
        guard let glyphs = CIFilter(name: "CITextImageGenerator", parameters: [
            "inputText": text(for: date, style: style),
            "inputFontName": style == .classic ? "Menlo-Bold" : "HelveticaNeue-Medium",
            "inputFontSize": size, "inputScaleFactor": 1.0,
        ])?.outputImage else { return image }
        // The generator draws white text on clear; recolour it and add a soft bloom around the digits.
        let colour = style == .classic ? Mat3([1.0, 0, 0, 0, 0.42, 0, 0, 0, 0.08]) : Mat3([0.95, 0, 0, 0, 0.93, 0, 0, 0, 0.9])
        let core = glyphs.multiplied(by: colour)
        let glow = core.applyingGaussianBlur(sigma: size * 0.18)
        let stamp = style == .classic ? core.composited(over: glow) : core
        let margin = min(extent.width, extent.height) * 0.05
        let placed = stamp.transformed(by: CGAffineTransform(translationX: extent.maxX - glyphs.extent.width - margin - stamp.extent.minX,
                                                             y: extent.minY + margin - stamp.extent.minY))
        return placed.composited(over: image).cropped(to: extent)
    }
}
