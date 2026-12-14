import SwiftUI
import CoreImage
import CatureCore

/// Small rendered swatches that show what each film or recipe does, using the user's most
/// recent photograph (or a neutral test scene when the library is empty).
@MainActor
final class LookSamples: ObservableObject {
    static let shared = LookSamples()

    @Published private(set) var images: [String: UIImage] = [:]
    private var requested = Set<String>()
    private var sourceKey = ""
    private var scene: SceneImage?
    private let queue = DispatchQueue(label: "com.cature.looksamples", qos: .utility)

    /// Chooses the sample picture. Call when the screen appears.
    func prepare(photo: PhotoRecord?, darkroom: Darkroom) {
        let key = photo?.id.uuidString ?? "synthetic"
        guard key != sourceKey else { return }
        sourceKey = key
        images = [:]; requested = []; scene = nil
        let source = photo.map { DevelopSourceBox(source: darkroom.source(for: $0)) }
        queue.async { [weak self] in
            var loaded: SceneImage?
            if let source { loaded = try? DevelopEngine.shared.loadPreviewScene(source.source, longEdge: 220) }
            let result = loaded ?? LookSamples.syntheticScene()
            Task { @MainActor in
                guard let self, self.sourceKey == key else { return }
                self.scene = result
                self.objectWillChange.send()
            }
        }
    }

    var isReady: Bool { scene != nil }

    func image(for key: String) -> UIImage? { images[key] }

    func request(key: String, profile: FilmProfile, edits: EditParameters = EditParameters()) {
        guard let scene, !requested.contains(key) else { return }
        requested.insert(key)
        let generation = sourceKey
        queue.async { [weak self] in
            var e = edits; e.crop = .identity
            let look = ResolvedLook(profile: profile, edits: e)
            var options = LookRenderer.Options()
            options.lutSize = 24
            options.includeTexture = false
            options.applyGeometry = false
            let rendered = LookRenderer.shared.render(scene, look: look, options: options)
            guard let cg = RenderContext.shared.cgImage(rendered, colorSpace: RenderContext.sRGB) else { return }
            let image = UIImage(cgImage: cg)
            Task { @MainActor in
                guard let self, self.sourceKey == generation else { return }
                self.images[key] = image
            }
        }
    }

    /// A neutral scene with sky, skin-like and foliage tones, a grey ramp and a bright highlight.
    nonisolated static func syntheticScene() -> SceneImage {
        let size = CGSize(width: 200, height: 150)
        let rect = CGRect(origin: .zero, size: size)
        func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIColor {
            CIColor(red: r, green: g, blue: b, alpha: 1, colorSpace: RenderContext.workingSpace) ?? CIColor(red: r, green: g, blue: b)
        }
        func gradient(_ a: CIColor, _ b: CIColor, from p0: CGPoint, to p1: CGPoint) -> CIImage {
            CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": CIVector(cgPoint: p0), "inputPoint1": CIVector(cgPoint: p1),
                                                                 "inputColor0": a, "inputColor1": b])?.outputImage?.cropped(to: rect) ?? CIImage(color: a).cropped(to: rect)
        }
        let sky = gradient(colour(0.75, 0.62, 0.45), colour(0.12, 0.25, 0.55), from: CGPoint(x: 0, y: 60), to: CGPoint(x: 0, y: 150))
        let ground = gradient(colour(0.02, 0.03, 0.02), colour(0.16, 0.24, 0.07), from: CGPoint(x: 0, y: 0), to: CGPoint(x: 200, y: 60))
            .cropped(to: CGRect(x: 0, y: 0, width: 200, height: 62))
        let skin = CIImage(color: colour(0.42, 0.26, 0.17)).cropped(to: CGRect(x: 24, y: 40, width: 46, height: 58))
        let sun = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: 150, y: 112), "inputRadius0": 6, "inputRadius1": 26,
                                                                 "inputColor0": colour(6, 5, 3.5), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])?
            .outputImage?.cropped(to: rect)
        var image = ground.composited(over: sky)
        image = skin.composited(over: image)
        if let sun { image = sun.composited(over: image) }
        return SceneImage(image: image.cropped(to: rect), kind: .sceneLinear, fullSize: size)
    }
}

/// A swatch that renders itself on demand.
struct LookSwatch: View {
    let key: String
    let profile: FilmProfile
    var edits = EditParameters()
    @ObservedObject private var samples = LookSamples.shared

    var body: some View {
        ZStack {
            Theme.raised
            if let image = samples.image(for: key) {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onAppear { samples.request(key: key, profile: profile, edits: edits) }
        .onChange(of: samples.isReady) { _, ready in if ready { samples.request(key: key, profile: profile, edits: edits) } }
        .accessibilityHidden(true)
    }
}
