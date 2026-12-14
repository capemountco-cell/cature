import CoreImage
import Metal
import CatureCore

/// The single GPU rendering context shared by the camera preview, editor and exporter.
///
/// Everything is processed in **extended linear ITU-R BT.2020** at half-float precision, so
/// highlights above 1.0 and wide-gamut colour survive every stage until the look is applied.
final class RenderContext {
    static let shared = RenderContext()

    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    let device: MTLDevice?
    let context: CIContext

    private init() {
        device = MTLCreateSystemDefaultDevice()
        let options: [CIContextOption: Any] = [
            .workingColorSpace: RenderContext.workingSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: true,
            .name: "com.cature.render",
        ]
        if let device { context = CIContext(mtlDevice: device, options: options) } else { context = CIContext(options: options) }
    }

    static func colorSpace(for space: ExportColorSpace) -> CGColorSpace { space == .sRGB ? sRGB : displayP3 }

    /// Renders to an 8-bit or 16-bit CGImage in a display colour space.
    func cgImage(_ image: CIImage, colorSpace: CGColorSpace = RenderContext.displayP3, deep: Bool = false) -> CGImage? {
        let extent = image.extent.integral
        guard !extent.isInfinite, extent.width >= 1, extent.height >= 1 else { return nil }
        return context.createCGImage(image, from: extent, format: deep ? .RGBA16 : .RGBA8, colorSpace: colorSpace)
    }

    /// Renders into a half-float bitmap held in memory and returns it as a new CIImage.
    /// Used to "freeze" an expensive upstream graph (RAW decode, fusion) so interactive edits are cheap.
    func materialize(_ image: CIImage) -> CIImage? {
        let extent = image.extent.integral
        guard !extent.isInfinite, extent.width >= 1, extent.height >= 1,
              let cg = context.createCGImage(image, from: extent, format: .RGBAh, colorSpace: RenderContext.workingSpace) else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: RenderContext.workingSpace])
    }

    /// Reads back RGBA8 pixels (sRGB-encoded) for histograms and analysis.
    func rgba8(_ image: CIImage, maxDimension: CGFloat) -> (bytes: [UInt8], width: Int, height: Int)? {
        let extent = image.extent
        guard !extent.isInfinite, extent.width >= 1, extent.height >= 1 else { return nil }
        let s = min(1, maxDimension / max(extent.width, extent.height))
        let scaled = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
        let w = max(1, Int(scaled.extent.width)), h = max(1, Int(scaled.extent.height))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buf in
            context.render(scaled, toBitmap: buf.baseAddress!, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                           format: .RGBA8, colorSpace: RenderContext.sRGB)
        }
        return (bytes, w, h)
    }

    /// Average linear value of an image region (working space), read through a 1x1 float render.
    func average(_ image: CIImage, maximum: Bool = false) -> SIMD4<Float> {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return .zero }
        let reduced = image.applyingFilter(maximum ? "CIAreaMaximum" : "CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: extent)])
        var px = [Float](repeating: 0, count: 4)
        px.withUnsafeMutableBytes { buf in
            context.render(reduced, toBitmap: buf.baseAddress!, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: RenderContext.workingSpace)
        }
        return SIMD4(px[0], px[1], px[2], px[3])
    }
}

extension CIImage {
    /// Moves the image so its extent starts at the origin.
    var atOrigin: CIImage {
        let e = extent
        return e.origin == .zero || e.isInfinite ? self : transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }

    var longEdge: CGFloat { max(extent.width, extent.height) }

    func scaled(by s: CGFloat) -> CIImage {
        s == 1 ? self : applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1.0]).atOrigin
    }

    func fitted(longEdge target: CGFloat) -> CIImage {
        let l = longEdge
        return l > target && l > 0 ? scaled(by: target / l) : self
    }

    func multiplied(by m: Mat3) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: m.m[0], y: m.m[1], z: m.m[2], w: 0),
            "inputGVector": CIVector(x: m.m[3], y: m.m[4], z: m.m[5], w: 0),
            "inputBVector": CIVector(x: m.m[6], y: m.m[7], z: m.m[8], w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    func gained(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
        multiplied(by: Mat3.diagonal(Vec3(Double(r), Double(g), Double(b))))
    }

    /// Linear blend: self * (1 - t) + other * t. Returns self unchanged if the kernel is unavailable.
    func mixed(with other: CIImage, _ t: CGFloat) -> CIImage {
        Kernels.mix?.apply(extent: extent, arguments: [self, other, t]) ?? self
    }

    /// self + other * gain per channel (light adds linearly). Alpha is taken from self.
    func adding(_ other: CIImage, gain: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)) -> CIImage {
        Kernels.addTinted?.apply(extent: extent, arguments: [self, other, CIVector(x: gain.0, y: gain.1, z: gain.2)]) ?? self
    }

    func blurred(_ sigma: CGFloat) -> CIImage {
        sigma < 0.3 ? self : clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
    }
}
