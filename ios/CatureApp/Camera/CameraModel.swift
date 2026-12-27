import SwiftUI
import Combine
import CoreLocation
import CatureCore

/// State behind the camera screen: the active look, viewfinder aids, capture and its feedback.
@MainActor
final class CameraModel: ObservableObject {
    let engine = CameraEngine()
    let renderer = ViewfinderRenderer()
    let settings: AppSettings
    let darkroom: Darkroom

    /// The look applied to new photographs: a profile plus optional recipe adjustments.
    @Published private(set) var profile: FilmProfile
    @Published private(set) var edits = EditParameters()
    @Published private(set) var recipeName: String?
    @Published private(set) var roll: FilmRollRecord?
    @Published private(set) var histogram = Histogram()
    @Published private(set) var advice = ExposureAdvice(biasDelta: 0, message: nil, suggestFusion: false)
    @Published private(set) var scene: SceneKind = .general
    /// How the face in a portrait is lit (Rembrandt, split, loop…), held steady across readings.
    @Published private(set) var portraitLight: PortraitLight.Reading?
    @Published private(set) var suggestedProfileID: String?
    @Published private(set) var lastPhotoID: UUID?
    @Published private(set) var countdown: Int?
    @Published private(set) var shutterFlash = false
    @Published private(set) var pendingSaves = 0
    @Published var exposureBias: Double = 0 { didSet { engine.setExposureBias(exposureBias) } }
    @Published var timerSeconds = 0
    @Published var showManual = false
    @Published var toast: String?
    /// The posing guide.
    let poses = PoseCoach()

    /// Hook for shared albums: called with each saved photograph.
    var onPhotoSaved: ((PhotoRecord) -> Void)?

    private var bag = Set<AnyCancellable>()
    private var lastSceneAnalysis = Date.distantPast

    init(settings: AppSettings, darkroom: Darkroom) {
        self.settings = settings
        self.darkroom = darkroom
        profile = ProfileLibrary.profile(id: settings.selectedProfileID) ?? ProfileLibrary.defaultProfile
        roll = darkroom.activeRoll
        if let roll { profile = roll.profile; edits = roll.edits }

        engine.onFrame = { [renderer] buffer, orientation in renderer.submit(buffer, orientation: orientation) }
        renderer.onHistogram = { [weak self] h in self?.histogramDidUpdate(h) }
        renderer.onAnalysisFrame = { [weak self] buffer in
            DispatchQueue.global(qos: .utility).async {
                let result = SceneAnalyzer.analyze(buffer)
                DispatchQueue.main.async { self?.sceneDidUpdate(result) }
            }
        }
        renderer.onPoseFrame = { [poses] buffer in poses.track(buffer) }
        poses.onShoot = { [weak self] in self?.shutterPressed() }
        engine.onShutter = { [weak self] in self?.flashShutter(); self?.poses.photographTaken() }
        engine.onVideoFinished = { [weak self] saved, reason in
            if saved { Haptics.success(); self?.toast = "Video saved to your photo library." }
            else if let reason { Haptics.warning(); self?.toast = reason }
        }
        poses.$pose.map { $0 != nil }.removeDuplicates()
            .sink { [renderer] on in renderer.poseEvery = on ? 6 : 0 }
            .store(in: &bag)
        engine.$activeLens.map { $0?.isFront ?? false }.removeDuplicates()
            .sink { [poses] front in poses.cameraChanged(front: front) }
            .store(in: &bag)
        engine.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        engine.$nightLevel.removeDuplicates()
            .sink { [renderer] level in renderer.update(frameBlend: NightSight.frameBlend(level: level)) }
            .store(in: &bag)
        settings.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.pushLook() }
        }.store(in: &bag)
        pushLook()
    }

    // MARK: Look

    var isLookLocked: Bool { roll != nil }
    var lookTitle: String { recipeName ?? profile.name }

    /// True while Cature is choosing the film itself (not during a loaded roll, which locks the look).
    var isAutoLookActive: Bool { settings.autoLook && !isLookLocked }
    private var autoSelector = AutoLookSelector()
    private var lightFilter = PortraitLightFilter()

    /// A film chosen by hand. This is the user's decision, so it switches automatic selection off.
    func select(profile p: FilmProfile) {
        guard !isLookLocked else { toast = "This roll is loaded with \(profile.name). Rewind it to change film."; return }
        if settings.autoLook { settings.autoLook = false; toast = "Auto look paused. You're choosing the film." }
        profile = p; edits = EditParameters(); recipeName = nil
        settings.selectedProfileID = p.id
        pushLook()
    }

    /// Hands the choice of film back to Cature.
    func enableAutoLook() {
        guard !isLookLocked else { toast = "This roll's look is locked until you rewind it."; return }
        autoSelector.reset()
        edits = EditParameters(); recipeName = nil
        settings.setAutoLookByUser(true)
        toast = "Auto look is on. Silver picks the film for each scene."
    }

    /// Applies the film Cature picked for `kind`, adapted to the scene (night scenes get their
    /// shadows back; see `NightCalibration`; portraits keep what their light is doing; see
    /// `PortraitLight`). Does not touch the user's own last choice.
    private func applyAutoLook(for kind: SceneKind, sceneEV: Double?) {
        let picks = SceneIntelligence.recommendedProfiles(for: kind, favorites: settings.favoriteProfileIDs, usage: settings.profileUsage)
        var adapted = SceneIntelligence.autoEdits(for: kind, histogram: histogram, sceneEV: sceneEV)
        if kind == .portrait, let light = portraitLight { adapted = PortraitLight.edits(for: light) }
        guard let id = picks.first, let p = ProfileLibrary.profile(id: id),
              p.id != profile.id || recipeName != nil || edits != adapted else { return }
        profile = p; edits = adapted; recipeName = nil
        pushLook()
        Haptics.tick()
    }

    func select(recipe r: Recipe) {
        guard !isLookLocked else { toast = "This roll's look is locked until you rewind it."; return }
        if settings.autoLook { settings.autoLook = false }
        profile = r.embeddedProfile ?? ProfileLibrary.profile(id: r.baseProfileID) ?? ProfileLibrary.defaultProfile
        edits = r.edits; recipeName = r.name
        pushLook()
    }

    func reloadRoll() {
        roll = darkroom.activeRoll
        if let roll { profile = roll.profile; edits = roll.edits; recipeName = roll.recipe?.name }
        pushLook()
    }

    private var captureEdits: EditParameters {
        var e = edits
        if settings.dateStamp != .off && e.dateStamp == .off { e.dateStamp = settings.dateStamp }
        return e
    }

    private func pushLook() {
        let aids = ViewfinderRenderer.Aids(liveLook: settings.liveLookPreview, zebras: settings.showZebras, peaking: settings.showFocusPeaking)
        renderer.update(look: ResolvedLook(profile: profile, edits: edits), aids: aids)
    }

    // MARK: Viewfinder feedback

    private func histogramDidUpdate(_ h: Histogram) {
        histogram = h
        let a = SceneIntelligence.exposureAdvice(histogram: h, iso: engine.readout.iso, shutterSeconds: engine.readout.shutterSeconds)
        if a != advice { advice = a }
    }

    private func sceneDidUpdate(_ result: SceneAnalyzer.Result) {
        guard settings.sceneSuggestions || isAutoLookActive else {
            suggestedProfileID = nil
            lightFilter.reset(); portraitLight = nil
            return
        }
        let hour = Calendar.current.component(.hour, from: Date())
        let r = engine.readout
        let ev = SceneIntelligence.sceneEV100(iso: r.iso, shutterSeconds: r.shutterSeconds, aperture: r.aperture, bias: r.bias)
        let kind = SceneIntelligence.classify(labels: result.labels, faceCount: result.faceCount, histogram: histogram,
                                              colorTemperature: r.kelvin > 0 ? r.kelvin : nil, hourOfDay: hour, sceneEV: ev)
        scene = kind
        let lightChanged = lightFilter.update(kind == .portrait ? result.light : nil)
        if lightChanged { portraitLight = lightFilter.current }
        if isAutoLookActive {
            suggestedProfileID = nil
            if let settled = autoSelector.update(kind) {
                applyAutoLook(for: settled, sceneEV: ev)
            } else if lightChanged, autoSelector.stable == .portrait {
                // Same portrait, different light: keep the look in step with it.
                applyAutoLook(for: .portrait, sceneEV: ev)
            }
            return
        }
        autoSelector.reset()
        guard settings.sceneSuggestions else { suggestedProfileID = nil; return }
        let picks = SceneIntelligence.recommendedProfiles(for: kind, favorites: settings.favoriteProfileIDs, usage: settings.profileUsage)
        let pick = picks.first { $0 != profile.id }
        suggestedProfileID = (kind == .general || isLookLocked) ? nil : pick
    }

    var lowLight: Bool { engine.readout.iso >= 640 || histogram.meanLuma < 0.12 }

    /// The modes this camera can shoot; the menus offer only these.
    var availableModes: [CaptureMode] { CapturePlanner.availableModes(capabilities: engine.capabilities) }
    /// The saved mode if this camera can shoot it, otherwise the nearest one that works.
    var captureMode: CaptureMode { CapturePlanner.usableMode(settings.captureMode, capabilities: engine.capabilities) }

    var plan: CapturePlan { engine.plan(for: captureMode, lowLight: lowLight) }

    /// Capture was held: start a video, as the built-in camera does. A running timer is cancelled.
    func holdBegan() {
        countdown = nil
        Haptics.tap()
        engine.startRecording()
    }

    /// Capture was let go after a hold: finish the video.
    func holdEnded() {
        guard engine.isRecording else { return }
        Haptics.tap()
        engine.stopRecording()
    }

    private func flashShutter() {
        Haptics.shutter()
        shutterFlash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in self?.shutterFlash = false }
    }

    // MARK: Capture

    func shutterPressed() {
        guard countdown == nil else { countdown = nil; return }
        if let roll, !roll.state.canExpose {
            toast = "This roll is finished. Load a new one to keep shooting."
            Haptics.warning(); return
        }
        if timerSeconds > 0 {
            countdown = timerSeconds
            Task { [weak self] in
                while let self, let c = self.countdown, c > 0 {
                    Haptics.tick()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard self.countdown != nil else { return }
                    self.countdown = c - 1
                }
                guard let self, self.countdown != nil else { return }
                self.countdown = nil
                self.capture()
            }
        } else {
            capture()
        }
    }

    private func capture() {
        if settings.tagLocation { LocationProvider.shared.refresh() }
        let location = settings.tagLocation ? LocationProvider.shared.location : nil
        let profile = self.profile, edits = captureEdits, roll = self.roll
        engine.capture(mode: captureMode, lowLight: lowLight, location: location) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                Haptics.warning()
                self.toast = error.localizedDescription
            case .success(let capture):
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        let photo = try await self.darkroom.ingestInBackground(capture, profile: profile, edits: edits, roll: roll)
                        self.lastPhotoID = photo.id
                        self.settings.noteUse(of: profile.id)
                        if let reason = capture.fallbackReason { self.toast = reason }
                        if let roll, !roll.state.canExpose {
                            self.toast = "Roll finished: \(roll.name)"
                            self.reloadRoll()
                        }
                        self.onPhotoSaved?(photo)
                        self.copyToCameraRollIfWanted(photo)
                    } catch {
                        Haptics.warning()
                        self.toast = error.localizedDescription
                    }
                }
            }
        }
    }

    /// Photographs live inside Cature. Only when the user has switched the setting on is a developed
    /// copy also added to the camera roll (and never before a film-roll frame is developed).
    private func copyToCameraRollIfWanted(_ photo: PhotoRecord) {
        guard settings.saveToPhotosAutomatically, photo.isDeveloped() else { return }
        let snapshot = darkroom.snapshot(photo)
        var export = settings.export
        export.format = .heic
        Task { [weak self] in
            do { try await ExportService.saveDevelopedCopyToPhotos(snapshot, settings: export) }
            catch { await MainActor.run { self?.toast = "Couldn't add to Photos: \(error.localizedDescription)" } }
        }
    }

    func applyAdvice() {
        guard advice.biasDelta != 0 else { return }
        exposureBias = min(max(exposureBias + advice.biasDelta, engine.capabilities.minExposureBias), engine.capabilities.maxExposureBias)
    }

    /// Tap-to-focus. `point` is normalised within the displayed (portrait) frame, origin top-left.
    func focus(at point: CGPoint) {
        let front = engine.activeLens?.isFront ?? false
        engine.focus(at: CGPoint(x: point.y, y: front ? point.x : 1 - point.x))
        Haptics.tap()
    }
}
