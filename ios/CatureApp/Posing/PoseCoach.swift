import Foundation
import CoreVideo
import Combine
import CatureCore

/// The posing guide: which pose is up, which step, how close the people in frame are, and
/// whether to take the photograph by itself once they hold it. Body reading runs only while a
/// pose is chosen, on the iPhone, on a few frames a second.
@MainActor
final class PoseCoach: ObservableObject {
    @Published private(set) var pose: Pose?
    @Published private(set) var step = 0
    @Published private(set) var result: PoseMatcher.Result?
    /// True when the picture is seen as in a mirror: the front camera, or a mirror selfie.
    @Published private(set) var mirrorView = false
    @Published var shootWhenMatched = false { didSet { defaults.set(shootWhenMatched, forKey: Keys.autoShoot); heldSince = nil } }
    @Published private(set) var customPoses: [Pose] = []
    /// How the figure is drawn: Women or Men.
    @Published var build: FigureBuild = .women { didSet { defaults.set(build.rawValue, forKey: Keys.build) } }
    @Published private(set) var favourites: Set<String> = []
    /// 0...1 while holding a match with Shoot when matched on.
    @Published private(set) var holdProgress: Double = 0

    /// Hope, the spoken guide. On unless turned off.
    @Published var voiceOn = true { didSet { defaults.set(voiceOn, forKey: Keys.voice); if !voiceOn { voice.stop() } } }

    /// Asked to take the photograph (Shoot when matched).
    var onShoot: (() -> Void)?

    private let voice = VoiceGuide()
    private var director = VoiceDirector(matchedAt: PoseCoach.matchedAt)
    private let clock = Date()
    private var now: Double { Date().timeIntervalSince(clock) }

    static let matchedAt = 0.86
    static let holdFor: TimeInterval = 0.8
    private static let cooldown: TimeInterval = 3

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "silver.posing", qos: .userInitiated)
    private var busy = false
    private var heldSince: Date?
    private var lastShot = Date.distantPast
    private var frontCamera = false
    private var wasMatched = false

    private enum Keys {
        static let autoShoot = "poseShootWhenMatched"
        static let favourites = "favoritePoseIDs"
        static let voice = "poseVoiceGuide"
        static let build = "poseFigureBuild"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shootWhenMatched = defaults.bool(forKey: Keys.autoShoot)
        voiceOn = defaults.object(forKey: Keys.voice) as? Bool ?? true
        build = FigureBuild(rawValue: defaults.string(forKey: Keys.build) ?? "") ?? .women
        favourites = Set(defaults.stringArray(forKey: Keys.favourites) ?? [])
        customPoses = Self.loadCustom()
    }

    var isActive: Bool { pose != nil }
    var allPoses: [Pose] { customPoses + PoseLibrary.all }

    /// The figures to draw, turned to match the picture.
    var shownFigures: [Skeleton] {
        guard let pose else { return [] }
        let figures = pose.figures(for: build)
        return mirrorView ? figures.map { $0.mirrored(around: Pose.frameWidth / 2) }.reversed() : figures
    }

    var currentStep: String? {
        guard let pose, !pose.steps.isEmpty else { return nil }
        return pose.steps[min(step, pose.steps.count - 1)]
    }

    var score: Double? { result?.score }

    var hint: String? {
        switch result {
        case .waiting(let have, let need):
            if need == 1 { return "Step into the frame, head to feet" }
            return have == 0 ? "Everyone into the frame, head to feet" : "\(have) of \(need) in frame"
        case .matched(let s, _, let hint):
            return s >= Self.matchedAt ? nil : hint
        case nil:
            return nil
        }
    }

    /// The limb to colour as "move this", per figure as drawn (left to right).
    var offLimbs: [Limb?] {
        guard case .matched(let s, let people, _) = result, s < Self.matchedAt else { return [] }
        let worst = people.indices.min { people[$0].score < people[$1].score }
        return people.indices.map { $0 == worst ? people[$0].worst : nil }
    }

    // MARK: Choosing

    func start(_ pose: Pose, frontCamera: Bool) {
        self.pose = pose
        step = 0
        result = nil
        heldSince = nil
        holdProgress = 0
        wasMatched = false
        self.frontCamera = frontCamera
        updateMirror()
        voice.stop()
        director = VoiceDirector(matchedAt: Self.matchedAt)
        let cues = director.started(firstStep: currentStep)
        if voiceOn { voice.play(cues) }
    }

    func stop() {
        voice.stop()
        pose = nil
        result = nil
        heldSince = nil
        holdProgress = 0
    }

    func nextStep() {
        guard let pose, !pose.steps.isEmpty else { return }
        step = (step + 1) % pose.steps.count
        if let s = currentStep {
            let cues = director.stepShown(s, now: now)
            if voiceOn { voice.stop(); voice.play(cues) }
        }
    }

    /// Hope says she has it after a photograph taken during a pose.
    func photographTaken() {
        guard isActive else { return }
        let cues = director.photographTaken(now: now)
        if voiceOn { voice.play(cues) }
    }

    func cameraChanged(front: Bool) {
        frontCamera = front
        updateMirror()
    }

    private func updateMirror() {
        // A mirror selfie is taken of a reflection with the back camera; the front camera's
        // preview is mirrored too. Either way the picture is a mirror image. Both at once cancel.
        mirrorView = frontCamera != (pose?.category == .mirror)
    }

    func isFavourite(_ pose: Pose) -> Bool { favourites.contains(pose.id) }

    func toggleFavourite(_ pose: Pose) {
        if favourites.contains(pose.id) { favourites.remove(pose.id) } else { favourites.insert(pose.id) }
        defaults.set(Array(favourites).sorted(), forKey: Keys.favourites)
    }

    // MARK: Reading frames

    /// Called from the camera's frame queue. Drops frames while the last one is still being read.
    nonisolated func track(_ buffer: CVPixelBuffer) {
        Task { @MainActor in
            guard self.isActive, !self.busy else { return }
            self.busy = true
            let figures = self.shownFigures
            let mirrored = self.mirrorView
            self.queue.async {
                var people = BodyReader.read(buffer)
                // Vision names sides as if looking at the person directly; in a mirror image that
                // is backwards, so put the person's own sides back.
                if mirrored { people = people.map { $0.swappingSides() } }
                let result = PoseMatcher.match(pose: figures, people: people)
                DispatchQueue.main.async {
                    self.busy = false
                    guard self.isActive else { return }
                    self.didRead(result)
                }
            }
        }
    }

    private func didRead(_ next: PoseMatcher.Result) {
        result = next
        var waiting = false
        if case .waiting = next { waiting = true }
        let cues = director.update(now: now, score: next.score, hint: waiting ? nil : hint, waiting: waiting,
                                   group: (pose?.people ?? 1) > 1, speaking: voice.isSpeaking)
        if voiceOn { voice.play(cues) }
        let matched = (next.score ?? 0) >= Self.matchedAt
        if matched && !wasMatched && !voiceOn { Haptics.success() }
        wasMatched = matched
        guard shootWhenMatched, matched else { heldSince = nil; holdProgress = 0; return }
        let now = Date()
        guard now.timeIntervalSince(lastShot) > Self.cooldown else { holdProgress = 0; return }
        let since = heldSince ?? now
        heldSince = since
        holdProgress = min(1, now.timeIntervalSince(since) / Self.holdFor)
        if holdProgress >= 1 {
            lastShot = now
            heldSince = nil
            holdProgress = 0
            onShoot?()
        }
    }

    // MARK: Your own poses

    func save(custom pose: Pose) {
        customPoses.removeAll { $0.id == pose.id }
        customPoses.insert(pose, at: 0)
        Self.storeCustom(customPoses)
    }

    func delete(custom pose: Pose) {
        customPoses.removeAll { $0.id == pose.id }
        favourites.remove(pose.id)
        defaults.set(Array(favourites).sorted(), forKey: Keys.favourites)
        Self.storeCustom(customPoses)
        if self.pose?.id == pose.id { stop() }
    }

    private static var customURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Poses", isDirectory: true).appendingPathComponent("yours.json")
    }

    private static func loadCustom() -> [Pose] {
        guard let url = customURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Pose].self, from: data)) ?? []
    }

    private static func storeCustom(_ poses: [Pose]) {
        guard let url = customURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(poses) { try? data.write(to: url, options: .atomic) }
    }
}
