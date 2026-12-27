import SwiftUI
import MetalKit
import AVKit
import CoreImage
import CatureCore

/// Draws viewfinder frames through the same look engine used for developing, so what you see
/// while framing is the tone and colour you get (texture effects are left out - they would only shimmer).
final class ViewfinderRenderer: NSObject, MTKViewDelegate {
    struct Aids: Equatable {
        var liveLook = true
        var zebras = false
        var peaking = false
    }

    private let lock = NSLock()
    private var pixelBuffer: CVPixelBuffer?
    private var frameOrientation: CGImagePropertyOrientation = .up
    private var frameIndex = 0
    private var drawnIndex = -1
    private var look = ResolvedLook(profile: ProfileLibrary.defaultProfile, edits: EditParameters())
    private var aids = Aids()
    /// How much of the previous picture to keep (0 = none). Set in the dark to average away grain.
    private var blend = 0.0
    private var accumulator: CIImageAccumulator?
    private let commandQueue: MTLCommandQueue?
    private let analysisQueue = DispatchQueue(label: "com.cature.viewfinder.analysis", qos: .utility)
    private var analysing = false

    /// Called on the main queue a few times per second with the histogram of the displayed picture.
    var onHistogram: ((Histogram) -> Void)?
    /// Called on a background queue roughly every two seconds with a frame for scene classification.
    var onAnalysisFrame: ((CVPixelBuffer) -> Void)?
    /// Frames for the posing guide's body reading; `poseEvery` 0 turns it off.
    var onPoseFrame: ((CVPixelBuffer) -> Void)?
    private var poseEveryValue = 0
    var poseEvery: Int {
        get { lock.lock(); defer { lock.unlock() }; return poseEveryValue }
        set { lock.lock(); poseEveryValue = newValue; lock.unlock() }
    }
    /// Pixel size of the last frame (portrait), for tap-to-focus mapping.
    private(set) var frameSize = CGSize(width: 3, height: 4)

    override init() {
        commandQueue = RenderContext.shared.device?.makeCommandQueue()
        super.init()
    }

    func submit(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up) {
        lock.lock()
        pixelBuffer = buffer
        frameOrientation = orientation
        frameIndex &+= 1
        let index = frameIndex
        let poseEvery = poseEveryValue
        lock.unlock()
        if index % 60 == 0 { onAnalysisFrame?(buffer) }
        if poseEvery > 0 && index % poseEvery == 0 { onPoseFrame?(buffer) }
    }

    func update(look: ResolvedLook, aids: Aids) {
        lock.lock(); self.look = look; self.aids = aids; lock.unlock()
    }

    func update(frameBlend: Double) {
        lock.lock(); blend = frameBlend; lock.unlock()
    }

    /// Averages this frame with the ones before it. Grain differs from frame to frame and cancels; the scene doesn't.
    private func averaged(_ frame: CIImage, keep: Double) -> CIImage {
        guard keep > 0 else { accumulator = nil; return frame }
        if let acc = accumulator, acc.extent == frame.extent {
            let mixed = frame.applyingFilter("CIDissolveTransition",
                                             parameters: [kCIInputTargetImageKey: acc.image(), kCIInputTimeKey: keep])
                .cropped(to: frame.extent)
            acc.setImage(mixed)
            return acc.image()
        }
        guard let acc = CIImageAccumulator(extent: frame.extent, format: .RGBAh) else { return frame }
        acc.setImage(frame)
        accumulator = acc
        return frame
    }

    /// Renders `image` (origin bottom-left, as Core Image defines it) upright into a Metal texture whose first row is the top.
    static func render(_ image: CIImage, to texture: MTLTexture, commandBuffer: MTLCommandBuffer?) {
        let destination = CIRenderDestination(width: texture.width, height: texture.height, pixelFormat: texture.pixelFormat,
                                              commandBuffer: commandBuffer, mtlTextureProvider: { texture })
        destination.colorSpace = RenderContext.displayP3
        destination.isFlipped = ViewfinderRenderer.flipsDestination
        _ = try? RenderContext.shared.context.startTask(toRender: image, to: destination)
    }

    /// Verified by `RenderEngineTests.testViewfinderDestinationIsUpright`.
    static let flipsDestination = true

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock()
        let buffer = pixelBuffer, index = frameIndex, look = self.look, aids = self.aids, keep = blend, orientation = frameOrientation
        lock.unlock()
        guard let buffer, index != drawnIndex, let drawable = view.currentDrawable, let queue = commandQueue,
              let commandBuffer = queue.makeCommandBuffer() else { return }
        drawnIndex = index

        var image = CIImage(cvPixelBuffer: buffer)
        if orientation != .up {
            image = image.oriented(orientation)
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        }
        frameSize = image.extent.size
        image = averaged(image, keep: keep)
        if aids.liveLook {
            let scene = SceneImage(image: image, kind: .displayReferred, fullSize: image.extent.size)
            var options = LookRenderer.Options()
            options.lutSize = 33
            options.includeTexture = false
            options.applyGeometry = false
            image = LookRenderer.shared.render(scene, look: look, options: options)
        }
        let analysed = image
        if aids.peaking, let k = Kernels.focusPeaking {
            let extent = image.extent
            if let out = k.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -2, dy: -2) },
                                 arguments: [image.clampedToExtent(), 0.06, CIVector(x: 0.96, y: 0.2, z: 0.1)]) { image = out }
        }
        if aids.zebras, let k = Kernels.zebra {
            if let out = k.apply(extent: image.extent, arguments: [image, CIVector(x: 0.97, y: 14, z: CGFloat(index % 14))]) { image = out }
        }

        // Aspect-fit into the drawable.
        let target = CGSize(width: drawable.texture.width, height: drawable.texture.height)
        let scale = min(target.width / image.extent.width, target.height / image.extent.height)
        let fitted = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = (target.width - fitted.extent.width) / 2 - fitted.extent.minX
        let dy = (target.height - fitted.extent.height) / 2 - fitted.extent.minY
        let placed = fitted.transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: target)))

        ViewfinderRenderer.render(placed, to: drawable.texture, commandBuffer: commandBuffer)
        commandBuffer.present(drawable)
        commandBuffer.commit()

        if index % 8 == 0, !analysing, let onHistogram {
            analysing = true
            analysisQueue.async { [weak self] in
                defer { self?.analysing = false }
                guard let small = RenderContext.shared.rgba8(analysed, maxDimension: 96) else { return }
                let histogram = small.bytes.withUnsafeBufferPointer {
                    Histogram(bytes: $0, width: small.width, height: small.height, bytesPerRow: small.width * 4, redOffset: 0, greenOffset: 1, blueOffset: 2)
                }
                DispatchQueue.main.async { onHistogram(histogram) }
            }
        }
    }
}

struct ViewfinderView: UIViewRepresentable {
    let renderer: ViewfinderRenderer
    /// Whether the hardware volume buttons act as a shutter.
    var hardwareShutterEnabled = false
    var onHardwareShutter: () -> Void = {}

    final class Coordinator {
        var onHardwareShutter: () -> Void = {}
        var interaction: UIInteraction?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: RenderContext.shared.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.backgroundColor = .black
        view.isOpaque = true
        view.autoResizeDrawable = true
        (view.layer as? CAMetalLayer)?.colorspace = RenderContext.displayP3
        view.delegate = renderer
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Viewfinder"
        context.coordinator.onHardwareShutter = onHardwareShutter
        if #available(iOS 17.2, *) {
            // The system routes volume-button presses here only while this view is visible
            // and a capture session is running, so the buttons keep their normal job elsewhere.
            let coordinator = context.coordinator
            let interaction = AVCaptureEventInteraction { [weak coordinator] event in
                if event.phase == .ended { coordinator?.onHardwareShutter() }
            }
            interaction.isEnabled = hardwareShutterEnabled
            view.addInteraction(interaction)
            coordinator.interaction = interaction
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.onHardwareShutter = onHardwareShutter
        if #available(iOS 17.2, *), let interaction = context.coordinator.interaction as? AVCaptureEventInteraction {
            interaction.isEnabled = hardwareShutterEnabled
        }
    }
}
