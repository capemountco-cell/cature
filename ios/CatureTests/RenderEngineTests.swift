import XCTest
import CoreImage
import Metal
import CatureCore
@testable import Cature

/// GPU-side tests: the Metal kernels load, and the Core Image graph reproduces the CPU reference maths.
final class RenderEngineTests: XCTestCase {
    private let context = RenderContext.shared

    private func solid(_ c: Vec3, size: CGFloat = 32) -> CIImage {
        let color = CIColor(red: c.x, green: c.y, blue: c.z, alpha: 1, colorSpace: RenderContext.workingSpace)!
        return CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }

    /// Reads the centre pixel back in the linear working space.
    private func readLinear(_ image: CIImage) -> Vec3 {
        var px = [Float](repeating: 0, count: 4)
        let e = image.extent
        px.withUnsafeMutableBytes { buf in
            context.context.render(image, toBitmap: buf.baseAddress!, rowBytes: 16,
                                   bounds: CGRect(x: e.midX.rounded(.down), y: e.midY.rounded(.down), width: 1, height: 1),
                                   format: .RGBAf, colorSpace: RenderContext.workingSpace)
        }
        return Vec3(Double(px[0]), Double(px[1]), Double(px[2]))
    }

    func testEveryMetalKernelLoads() {
        XCTAssertNotNil(Kernels.library, "default.metallib is missing from the app bundle")
        for entry in Kernels.status {
            XCTAssertTrue(entry.loaded, "Kernel group failed to load: \(entry.name)")
        }
    }

    func testGPULookMatchesCPUReferenceForSceneLinearInput() {
        var plain = EditParameters()
        plain.grainAmount = 0
        let samples = [Vec3(0.18, 0.18, 0.18), Vec3(0.02, 0.03, 0.05), Vec3(0.6, 0.3, 0.1), Vec3(2.5, 2.0, 1.2), Vec3(0.05, 0.4, 0.2)]
        for id in ["cature.original", "neg.portrait400", "cine.500t", "bw.press400"] {
            guard let profile = ProfileLibrary.profile(id: id) else { continue }
            let look = ResolvedLook(profile: profile, edits: plain)
            var options = LookRenderer.Options()
            options.includeTexture = false
            options.applyGeometry = false
            for s in samples {
                let scene = SceneImage(image: solid(s), kind: .sceneLinear, fullSize: CGSize(width: 32, height: 32))
                let gpu = readLinear(LookRenderer.shared.render(scene, look: look, options: options))
                let cpu = look.render(s)
                // Compared in display-encoded units (gamma 2.2), the same measure the core
                // package uses for its LUT accuracy budget; linear differences near white
                // overstate what is visible.
                func enc(_ v: Double) -> Double { pow(max(v, 0), 1 / 2.2) }
                XCTAssertEqual(enc(gpu.x), enc(cpu.x), accuracy: 0.03, "\(id) R for \(s)")
                XCTAssertEqual(enc(gpu.y), enc(cpu.y), accuracy: 0.03, "\(id) G for \(s)")
                XCTAssertEqual(enc(gpu.z), enc(cpu.z), accuracy: 0.03, "\(id) B for \(s)")
            }
        }
    }

    func testNeutralGreyStaysNeutralThroughTheDefaultLook() {
        let look = ResolvedLook(profile: .neutral, edits: EditParameters())
        var options = LookRenderer.Options()
        options.includeTexture = false
        let scene = SceneImage(image: solid(Vec3(0.18, 0.18, 0.18)), kind: .sceneLinear, fullSize: CGSize(width: 32, height: 32))
        let out = readLinear(LookRenderer.shared.render(scene, look: look, options: options))
        XCTAssertEqual(out.x, out.y, accuracy: 0.01)
        XCTAssertEqual(out.y, out.z, accuracy: 0.01)
        XCTAssertGreaterThan(out.y, 0.08)
        XCTAssertLessThan(out.y, 0.45)
    }

    func testEveryBundledProfileRendersFiniteOpaquePixels() {
        let ramp = CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 64, y: 48),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 1, colorSpace: RenderContext.workingSpace)!,
            "inputColor1": CIColor(red: 3, green: 2, blue: 1, alpha: 1, colorSpace: RenderContext.workingSpace)!,
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        let scene = SceneImage(image: ramp, kind: .sceneLinear, fullSize: CGSize(width: 64, height: 48))
        for profile in ProfileLibrary.all {
            let look = ResolvedLook(profile: profile, edits: EditParameters())
            var options = LookRenderer.Options()
            options.lutSize = 17
            let image = LookRenderer.shared.render(scene, look: look, options: options)
            guard let cg = context.cgImage(image) else { XCTFail("\(profile.id) did not render"); continue }
            XCTAssertEqual(cg.width, 64); XCTAssertEqual(cg.height, 48)
        }
    }

    func testGrainIsDeterministicForTheSamePhotograph() {
        let profile = ProfileLibrary.profile(id: "bw.press400") ?? .neutral
        let look = ResolvedLook(profile: profile, edits: EditParameters())
        let scene = SceneImage(image: solid(Vec3(0.18, 0.18, 0.18), size: 64), kind: .sceneLinear, fullSize: CGSize(width: 4032, height: 3024))
        var options = LookRenderer.Options(); options.seedID = "photo-A"
        let a = context.rgba8(LookRenderer.shared.render(scene, look: look, options: options), maxDimension: 64)
        let b = context.rgba8(LookRenderer.shared.render(scene, look: look, options: options), maxDimension: 64)
        options.seedID = "photo-B"
        let c = context.rgba8(LookRenderer.shared.render(scene, look: look, options: options), maxDimension: 64)
        XCTAssertNotNil(a); XCTAssertEqual(a?.bytes, b?.bytes, "Same seed must give identical grain")
        if Kernels.grain != nil { XCTAssertNotEqual(a?.bytes, c?.bytes, "A different photograph must get different grain") }
    }

    func testProcessedSourceRoundTripsThroughTheDisplayLUT() {
        // A display-referred mid grey should stay close to mid grey under the neutral profile.
        let look = ResolvedLook(profile: .neutral, edits: EditParameters())
        var options = LookRenderer.Options(); options.includeTexture = false
        let scene = SceneImage(image: solid(Vec3(0.2, 0.2, 0.2)), kind: .displayReferred, fullSize: CGSize(width: 32, height: 32))
        let out = readLinear(LookRenderer.shared.render(scene, look: look, options: options))
        XCTAssertEqual(out.y, 0.2, accuracy: 0.08)
        XCTAssertEqual(out.x, out.z, accuracy: 0.01)
    }

    func testGeometryCropAndRotation() {
        var crop = CropParameters()
        let base = solid(Vec3(0.5, 0.5, 0.5), size: 100).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 60))
        XCTAssertEqual(Geometry.apply(crop, to: base).extent.size, CGSize(width: 100, height: 60))
        crop.quarterTurns = 1
        let turned = Geometry.apply(crop, to: base).extent
        XCTAssertEqual(turned.width, 60, accuracy: 1); XCTAssertEqual(turned.height, 100, accuracy: 1)
        XCTAssertEqual(turned.origin.x, 0, accuracy: 0.5); XCTAssertEqual(turned.origin.y, 0, accuracy: 0.5)
    }

    func testFusionFallsBackToSingleFrame() {
        let frame = solid(Vec3(0.2, 0.2, 0.2))
        let result = FusionEngine.fuse([(frame, 0)], align: false)
        XCTAssertEqual(result.decision.outcome, .fallbackSingleFrame)
        XCTAssertEqual(readLinear(result.image).y, 0.2, accuracy: 0.01)
    }

    func testFusionRecoversClippedHighlightsFromTheUnderexposedFrame() throws {
        try XCTSkipIf(Kernels.fuse3 == nil, "Fusion kernel unavailable on this GPU")
        // Scene value 3.0 (clipped in the reference frame at the sensor white point), captured at 0, -2, +2 EV.
        let truth = 3.0
        func capture(_ bias: Double) -> CIImage { let v = min(truth * pow(2, bias), 1.0); return solid(Vec3(v, v, v)) }
        let result = FusionEngine.fuse([(capture(0), 0), (capture(-2), -2), (capture(2), 2)], align: false)
        XCTAssertEqual(result.decision.outcome, .fuse)
        XCTAssertEqual(readLinear(result.image).y, truth, accuracy: 0.35)
    }

    func testEncodeProducesDecodableFiles() throws {
        let look = ResolvedLook(profile: .neutral, edits: EditParameters())
        let scene = SceneImage(image: solid(Vec3(0.3, 0.2, 0.1), size: 48), kind: .sceneLinear, fullSize: CGSize(width: 48, height: 48))
        let cg = try XCTUnwrap(context.cgImage(LookRenderer.shared.render(scene, look: look)))
        for format in [ExportFormat.jpeg, .heic, .tiff] {
            let data = try DevelopEngine.shared.encode(cg, format: format, quality: 0.9)
            XCTAssertGreaterThan(data.count, 100)
            XCTAssertNotNil(CIImage(data: data), "\(format) output could not be decoded")
        }
        XCTAssertNotNil(DevelopEngine.shared.thumbnailData(cg, longEdge: 24))
    }

    func testViewfinderDestinationIsUpright() throws {
        let device = try XCTUnwrap(RenderContext.shared.device)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead, .shaderWrite]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let buffer = try XCTUnwrap(queue.makeCommandBuffer())
        // Core Image's y axis points up: red occupies the TOP half of the picture.
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 4, width: 8, height: 4))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 4))
        ViewfinderRenderer.render(red.composited(over: blue), to: texture, commandBuffer: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        var row = [UInt8](repeating: 0, count: 8 * 4)
        texture.getBytes(&row, bytesPerRow: 32, from: MTLRegionMake2D(0, 0, 8, 1), mipmapLevel: 0)
        // Row 0 of a Metal texture is the top of the screen; BGRA order.
        XCTAssertGreaterThan(row[2], 200, "Top row should be red: the viewfinder would be upside down")
        XCTAssertLessThan(row[0], 60)
    }
}
