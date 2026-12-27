import CoreImage
import ImageIO
import UniformTypeIdentifiers
import CatureCore

enum DevelopError: LocalizedError {
    case unreadable
    case renderFailed
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: return "The original image file couldn't be read."
        case .renderFailed: return "The photograph couldn't be rendered."
        case .encodeFailed: return "The photograph couldn't be encoded."
        }
    }
}

/// Turns stored originals into finished photographs.
final class DevelopEngine {
    static let shared = DevelopEngine()

    private let context = RenderContext.shared

    /// Loads the scene image for a stored original at the requested size.
    /// - Parameter maxLongEdge: nil for full resolution.
    func loadScene(_ source: DevelopSource, maxLongEdge: CGFloat? = nil, noiseReduction: Double = 0.35) throws -> (scene: SceneImage, fusion: FusionMath.Decision?) {
        switch source {
        case .processed(let url):
            guard let full = RAWDecoder.loadProcessed(url) else { throw DevelopError.unreadable }
            let size = full.extent.size
            let img = maxLongEdge.map { full.fitted(longEdge: $0) } ?? full
            return (SceneImage(image: img, kind: .displayReferred, fullSize: size), nil)

        case .raw(let url):
            let native = RAWDecoder.nativeSize(url)
            guard let img = decodeRAW(url, native: native, maxLongEdge: maxLongEdge, noiseReduction: noiseReduction) else { throw DevelopError.unreadable }
            return (SceneImage(image: img, kind: .sceneLinear, fullSize: native ?? img.extent.size), nil)

        case .bracket(let urls, let biases):
            guard let first = urls.first else { throw DevelopError.unreadable }
            let native = RAWDecoder.nativeSize(first)
            var frames: [(image: CIImage, bias: Double)] = []
            for (i, url) in urls.enumerated() {
                if let img = decodeRAW(url, native: native, maxLongEdge: maxLongEdge, noiseReduction: noiseReduction) {
                    frames.append((img, i < biases.count ? biases[i] : 0))
                }
            }
            guard !frames.isEmpty else { throw DevelopError.unreadable }
            let result = FusionEngine.fuse(frames)
            return (SceneImage(image: result.image, kind: .sceneLinear, fullSize: native ?? result.image.extent.size), result.decision)
        }
    }

    private func decodeRAW(_ url: URL, native: CGSize?, maxLongEdge: CGFloat?, noiseReduction: Double) -> CIImage? {
        var options = RAWDecoder.Options()
        options.noiseReduction = noiseReduction
        if let m = maxLongEdge, let n = native, max(n.width, n.height) > m {
            options.scale = m / max(n.width, n.height)
            options.draft = m <= 1600
        }
        guard let img = RAWDecoder.decode(url, options: options) else { return nil }
        return maxLongEdge.map { img.fitted(longEdge: $0) } ?? img
    }

    /// Loads a preview-sized scene and freezes it in memory so that edits re-render in milliseconds.
    func loadPreviewScene(_ source: DevelopSource, longEdge: CGFloat, noiseReduction: Double = 0.35) throws -> SceneImage {
        var (scene, _) = try loadScene(source, maxLongEdge: longEdge, noiseReduction: noiseReduction)
        if let frozen = context.materialize(scene.image) { scene.image = frozen }
        return scene
    }

    /// Full develop: original files -> finished CGImage.
    func develop(_ source: DevelopSource, profile: FilmProfile, edits: EditParameters, seedID: String, capturedAt: Date?,
                 maxLongEdge: CGFloat? = nil, colorSpace: ExportColorSpace = .displayP3, deep: Bool = false) throws -> (image: CGImage, fusion: FusionMath.Decision?) {
        let look = ResolvedLook(profile: profile, edits: edits)
        // Geometry can only reduce the frame, so memory is bounded by the requested long edge.
        let (scene, fusion) = try loadScene(source, maxLongEdge: maxLongEdge, noiseReduction: look.effects.noiseReduction)
        var options = LookRenderer.Options()
        options.lutSize = 64
        options.gamut = colorSpace == .sRGB ? .sRGB : .displayP3
        options.seedID = seedID
        options.dateStamp = capturedAt
        let rendered = LookRenderer.shared.render(scene, look: look, options: options)
        guard let cg = context.cgImage(rendered, colorSpace: RenderContext.colorSpace(for: colorSpace), deep: deep) else { throw DevelopError.renderFailed }
        return (cg, fusion)
    }

    // MARK: Encoding

    /// Encodes a rendered image. Metadata is the ImageIO property dictionary to embed (already filtered for privacy).
    func encode(_ image: CGImage, format: ExportFormat, quality: Double, metadata: [String: Any] = [:]) throws -> Data {
        let type: UTType
        switch format {
        case .jpeg: type = .jpeg
        case .tiff: type = .tiff
        case .heic, .rawPlusRendered, .originalRAW: type = .heic
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw DevelopError.encodeFailed }
        var props = metadata
        props[kCGImageDestinationLossyCompressionQuality as String] = clampD(quality, 0.3, 1)
        props[kCGImagePropertyOrientation as String] = 1
        if type == .tiff {
            // TIFF compression 1 = none: every pixel stored as rendered, nothing packed or approximated.
            var tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression as String] = 1
            props[kCGImagePropertyTIFFDictionary as String] = tiff
            props.removeValue(forKey: kCGImageDestinationLossyCompressionQuality as String)
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            // HEIC encoding is unavailable on some simulators; fall back to JPEG rather than fail.
            if type == .heic { return try encode(image, format: .jpeg, quality: quality, metadata: metadata) }
            throw DevelopError.encodeFailed
        }
        return data as Data
    }

    /// Small sRGB JPEG for thumbnails and shared-album previews.
    func thumbnailData(_ image: CGImage, longEdge: CGFloat, quality: Double = 0.8) -> Data? {
        let scale = min(1, longEdge / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: RenderContext.sRGB,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        return try? encode(small, format: .jpeg, quality: quality)
    }
}
