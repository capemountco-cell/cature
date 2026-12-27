import SwiftUI
import UIKit
import CoreImage
import CatureCore

/// A complete look: film profile plus adjustments. One undo step.
struct EditorState: Equatable, Sendable {
    var profile: FilmProfile
    var edits: EditParameters
}

/// Copy / paste of a look between photographs. Framing (crop) is never copied.
enum LookClipboard {
    static var state: EditorState?
}

enum EditorTab: String, CaseIterable, Identifiable {
    case look, light, colour, effects, crop
    var id: String { rawValue }

    var title: String {
        switch self {
        case .look: return "Look"
        case .light: return "Light"
        case .colour: return "Colour"
        case .effects: return "Effects"
        case .crop: return "Crop"
        }
    }

    var systemImage: String {
        switch self {
        case .look: return "camera.filters"
        case .light: return "sun.max"
        case .colour: return "paintpalette"
        case .effects: return "sparkles"
        case .crop: return "crop.rotate"
        }
    }
}

enum EditFormat {
    static func signedPercent(_ v: Double) -> String { String(format: "%+.0f", v * 100) }
    static func percent(_ v: Double) -> String { String(format: "%.0f", v * 100) }
    static func stops(_ v: Double) -> String { String(format: "%+.2f EV", v) }
    static func signedWhole(_ v: Double) -> String { String(format: "%+.0f", v) }
    static func degrees(_ v: Double) -> String { String(format: "%+.1f°", v) }
    static func multiplier(_ v: Double) -> String { String(format: "%.2f×", v) }
    static func plain(_ v: Double) -> String { String(format: "%.2f", v) }
}

/// Renders editor previews on a serial queue. Requests are coalesced: while one render is in
/// flight only the newest pending request is kept, so the preview never falls behind the sliders.
final class EditorRenderer {
    struct Request {
        var profile: FilmProfile
        var edits: EditParameters
        var draft: Bool
        var cropMode: Bool
        var generation: Int
        var seedID: String
        var capturedAt: Date
    }

    private let queue = DispatchQueue(label: "com.cature.editor.render", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: Request?
    private var busy = false
    private var scene: SceneImage?

    /// Called on the main queue with each finished preview.
    var onResult: ((UIImage, Request) -> Void)?

    /// Decodes the preview-sized scene once (RAW decode / fusion happen here, not per slider move).
    func load(source: DevelopSource, noiseReduction: Double, completion: @escaping (Bool) -> Void) {
        queue.async { [weak self] in
            let loaded = try? DevelopEngine.shared.loadPreviewScene(source, longEdge: 1600, noiseReduction: noiseReduction)
            guard let self else { return }
            self.lock.lock()
            if let loaded { self.scene = loaded }
            let ok = self.scene != nil
            self.lock.unlock()
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func submit(_ request: Request) {
        lock.lock()
        pending = request
        let start = !busy
        if start { busy = true }
        lock.unlock()
        if start { queue.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let request = pending, let scene = scene else {
                busy = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()

            let look = ResolvedLook(profile: request.profile, edits: request.edits)
            var options = LookRenderer.Options()
            options.lutSize = request.draft ? 33 : 64
            options.seedID = request.seedID
            options.dateStamp = request.capturedAt
            options.applyGeometry = true
            let rendered = LookRenderer.shared.render(scene, look: look, options: options)
            if let cg = RenderContext.shared.cgImage(rendered, colorSpace: RenderContext.displayP3) {
                let image = UIImage(cgImage: cg)
                DispatchQueue.main.async { [weak self] in self?.onResult?(image, request) }
            }
        }
    }
}

/// Editing session for one photograph. Used from the main thread only.
final class EditorModel: ObservableObject {
    @Published var edits: EditParameters {
        didSet { if edits != oldValue { editsChanged(from: oldValue) } }
    }
    @Published private(set) var profile: FilmProfile
    @Published var tab: EditorTab = .look {
        didSet { if (tab == .crop) != (oldValue == .crop) { requestRender() } }
    }
    @Published var comparing = false {
        didSet { if comparing != oldValue { requestRender() } }
    }
    @Published private(set) var image: UIImage?
    @Published private(set) var isLoading = true
    @Published private(set) var loadFailed = false
    @Published private(set) var history: EditHistory<EditorState>
    /// Effect values the film profile supplies when the photographer has not overridden them.
    @Published private(set) var inherited: EffectsPlan
    /// Display size of the uncropped frame shown in the Crop tab (for aspect-ratio maths).
    @Published private(set) var cropCanvas = CGSize(width: 4, height: 3)
    /// True while the image on screen is the uncropped Crop-tab render.
    @Published private(set) var imageIsCropCanvas = false

    let photoID: UUID
    let capturedAt: Date
    let initial: EditorState
    /// The look the photograph was captured with (press-and-hold compare).
    let captureLook: EditorState

    private let renderer = EditorRenderer()
    private var source: DevelopSource?
    private var loadedNoiseReduction: Double
    private var isDragging = false
    private var generation = 0
    private var started = false

    init(photo: PhotoRecord) {
        let profile = photo.profile
        let edits = photo.edits
        photoID = photo.id
        capturedAt = photo.capturedAt
        initial = EditorState(profile: profile, edits: edits)
        let originalEdits = photo.originalEditsData.flatMap { try? JSONDecoder().decode(EditParameters.self, from: $0) }?.sanitized ?? EditParameters()
        let originalProfile = ProfileLibrary.profile(id: photo.originalProfileID ?? "") ?? profile
        captureLook = EditorState(profile: originalProfile, edits: originalEdits)
        self.profile = profile
        self.edits = edits
        history = EditHistory(initial: initial)
        inherited = EditorModel.inheritedEffects(profile: profile, edits: edits)
        loadedNoiseReduction = edits.noiseReduction
        renderer.onResult = { [weak self] image, request in self?.deliver(image, request) }
    }

    // MARK: Loading and rendering

    /// Resolves the original files and decodes the preview scene. Safe to call more than once.
    @MainActor
    func start(photo: PhotoRecord, darkroom: Darkroom) {
        guard !started else { return }
        started = true
        source = darkroom.source(for: photo)
        loadScene()
    }

    private func loadScene() {
        guard let source else { return }
        let nr = edits.noiseReduction
        loadedNoiseReduction = nr
        renderer.load(source: source, noiseReduction: nr) { [weak self] ok in
            guard let self else { return }
            self.isLoading = false
            self.loadFailed = !ok
            if ok { self.requestRender() }
        }
    }

    private func deliver(_ image: UIImage, _ request: EditorRenderer.Request) {
        guard request.generation >= generation - 1 || !request.draft else { return }
        self.image = image
        imageIsCropCanvas = request.cropMode
        if request.cropMode, image.size.width > 0, image.size.height > 0, cropCanvas != image.size { cropCanvas = image.size }
    }

    private func requestRender() {
        generation += 1
        let cropMode = tab == .crop
        var state = comparing ? captureLook : EditorState(profile: profile, edits: edits)
        // Compare keeps the current framing so only the look changes.
        state.edits.crop = edits.crop
        if cropMode {
            // The Crop tab shows the whole (rotated, straightened) frame with the crop drawn over it.
            state.edits.crop.x = 0; state.edits.crop.y = 0; state.edits.crop.width = 1; state.edits.crop.height = 1
        }
        renderer.submit(EditorRenderer.Request(profile: state.profile, edits: state.edits, draft: isDragging, cropMode: cropMode,
                                               generation: generation, seedID: photoID.uuidString, capturedAt: capturedAt))
    }

    private func editsChanged(from old: EditParameters) {
        if old.intensity != edits.intensity || old.grainStyle != edits.grainStyle { refreshInherited() }
        requestRender()
    }

    private func refreshInherited() {
        let next = EditorModel.inheritedEffects(profile: profile, edits: edits)
        if next != inherited { inherited = next }
    }

    static func inheritedEffects(profile: FilmProfile, edits: EditParameters) -> EffectsPlan {
        var e = edits
        e.grainAmount = nil; e.grainSize = nil; e.grainRoughness = nil; e.grainColor = nil
        e.halationIntensity = nil; e.halationRadius = nil; e.halationThreshold = nil
        e.bloom = nil; e.diffusion = nil; e.sharpness = nil; e.vignette = nil
        return ResolvedLook(profile: profile, edits: e).effects
    }

    // MARK: History

    var state: EditorState { EditorState(profile: profile, edits: edits) }
    var hasChanges: Bool { state != initial }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    /// Slider drag began / ended. Renders at draft quality while moving and records one undo step at the end.
    func editingChanged(_ editing: Bool) {
        if editing {
            isDragging = true
        } else {
            isDragging = false
            commit()
        }
    }

    /// Records the current state as an undo step and renders it at full preview quality.
    func commit() {
        history.push(state)
        if let source, abs(edits.noiseReduction - loadedNoiseReduction) > 0.01 {
            if case .processed = source {
                loadedNoiseReduction = edits.noiseReduction
                requestRender()
            } else {
                loadScene()   // noise reduction happens in the RAW decoder
            }
        } else {
            requestRender()
        }
    }

    /// A discrete change (chip, button): applied and committed in one step.
    func change(_ body: (inout EditParameters) -> Void) {
        var e = edits
        body(&e)
        e.crop = e.crop.sanitized
        edits = e
        commit()
    }

    func setProfile(_ p: FilmProfile) {
        guard p != profile else { return }
        profile = p
        refreshInherited()
        commit()
    }

    private func restore(_ s: EditorState) {
        profile = s.profile
        edits = s.edits
        refreshInherited()
        requestRender()
    }

    func undo() { if history.canUndo { restore(history.undo()) } }
    func redo() { if history.canRedo { restore(history.redo()) } }

    func resetAdjustments() {
        edits = EditParameters()
        refreshInherited()
        commit()
    }

    func copyLook() {
        var s = state
        s.edits.crop = .identity
        LookClipboard.state = s
    }

    var canPaste: Bool { LookClipboard.state != nil }

    func pasteLook() {
        guard var s = LookClipboard.state else { return }
        s.edits.crop = edits.crop
        profile = s.profile
        edits = s.edits
        refreshInherited()
        commit()
    }

    // MARK: Bindings

    func binding(_ keyPath: WritableKeyPath<EditParameters, Double>) -> Binding<Double> {
        Binding(get: { self.edits[keyPath: keyPath] }, set: { self.edits[keyPath: keyPath] = $0 })
    }

    /// Binding for an effect that inherits from the film profile until it is moved.
    func binding(_ keyPath: WritableKeyPath<EditParameters, Double?>, inherited: Double) -> Binding<Double> {
        Binding(get: { self.edits[keyPath: keyPath] ?? inherited },
                set: { self.edits[keyPath: keyPath] = abs($0 - inherited) < 1e-9 ? nil : $0 })
    }

    func cropBinding(_ keyPath: WritableKeyPath<CropParameters, Double>) -> Binding<Double> {
        Binding(get: { self.edits.crop[keyPath: keyPath] }, set: { self.edits.crop[keyPath: keyPath] = $0 })
    }

    func bandBinding(_ band: HueBand, _ keyPath: WritableKeyPath<BandAdjustment, Double>) -> Binding<Double> {
        Binding(get: {
            band.rawValue < self.edits.hsl.count ? self.edits.hsl[band.rawValue][keyPath: keyPath] : 0
        }, set: { value in
            var bands = self.edits.hsl
            while bands.count < 8 { bands.append(.zero) }
            bands[band.rawValue][keyPath: keyPath] = value
            self.edits.hsl = bands
        })
    }

    func wheelBinding(_ wheel: WritableKeyPath<EditParameters, GradeWheel>, _ keyPath: WritableKeyPath<GradeWheel, Double>) -> Binding<Double> {
        Binding(get: { self.edits[keyPath: wheel][keyPath: keyPath] }, set: { self.edits[keyPath: wheel][keyPath: keyPath] = $0 })
    }
}
