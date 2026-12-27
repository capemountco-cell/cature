import SwiftUI
import AVFoundation
import CatureCore

/// The home screen: viewfinder first, everything else one tap away.
struct CameraScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var backend: Backend
    @State private var showModes = false
    @State private var focusPoint: CGPoint?
    @State private var focusSettled = true
    @State private var pinchStart: CGFloat?

    private var engine: CameraEngine { camera.engine }

    /// The camera opens with the picture, the library, Capture and one button for the dial.
    /// Everything else lives in the dial.
    private let bandHeight: CGFloat = 104
    @State private var showDial = false
    @State private var slideVisible = false
    @State private var slideRaw: Double = 0
    @State private var slideHide: DispatchWorkItem?

    var body: some View {
        ZStack(alignment: .bottom) {
            viewfinder.ignoresSafeArea()
            statusLayer
            if slideVisible {
                SlideReadout(value: camera.exposureBias, range: slideRange)
                    .padding(.bottom, bandHeight - 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
            if !showDial {
                PosingHUD(coach: camera.poses, frameSize: camera.renderer.frameSize, topInset: backend.activeSharing != nil ? 52 : 8, bottomInset: bandHeight + 12,
                          onChoose: { app.showPoses = true })
            }
            CaptureBand(height: bandHeight, busy: engine.isCapturing, counting: camera.countdown != nil, dialOpen: showDial,
                        caption: camera.roll.map { "\($0.name) · \($0.state.counter)" }, leftHanded: settings.leftHanded,
                        onCapture: { camera.shutterPressed() },
                        onLibrary: { app.destination = .gallery },
                        onDial: { setDial($0) }, onSlide: { slide($0) },
                        recording: engine.isRecording, recordingStartedAt: engine.recordingStartedAt,
                        onHoldBegan: { camera.holdBegan() }, onHoldEnded: { camera.holdEnded() })
            if showDial {
                // While the dial is open, a touch anywhere else only closes it: the shutter and
                // the library underneath can't be pressed by accident while reaching for a slice.
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { setDial(false) }
                    .accessibilityHidden(true)
                dial
                    .accessibilityAction(.escape) { setDial(false) }
                    .transition(.scale(scale: 0.2, anchor: settings.leftHanded ? .bottomLeading : .bottomTrailing).combined(with: .opacity))
            }
        }
        .background(Color.black.ignoresSafeArea())
        .toast($camera.toast)
        .sheet(isPresented: $app.showPoses) {
            PosePickerScreen(coach: camera.poses, frontCamera: engine.activeLens?.isFront ?? false,
                             onDone: { app.showPoses = false })
                .presentationDetents([.large])
                .presentationBackground(Color(hex: 0x0B0B0B))
        }
        .sheet(isPresented: $showModes) {
            CaptureModeSheet().presentationDetents([.medium, .large]).presentationBackground(Theme.surface)
        }
        .onAppear { if settings.hasOnboarded && app.destination == nil { engine.start() } }
        .onChange(of: engine.isFocusing) { _, focusing in
            if !focusing, let point = focusPoint { focusDidSettle(at: point) }
        }
        .onChange(of: app.destination) { _, destination in if destination != nil { showDial = false } }
        // Choosing a pose goes back to the plain camera, so the guide isn't hidden behind the dial.
        .onChange(of: app.showPoses) { _, open in if open { showDial = false } }
    }

    /// Standard unless the photographer has asked for every control.
    @ViewBuilder private var dial: some View {
        if settings.advancedDial {
            CornerDial(onClose: { setDial(false) }, onModes: { showModes = true })
        } else {
            StandardDial(onClose: { setDial(false) })
        }
    }

    private func setDial(_ open: Bool) {
        guard open != showDial else { return }
        Haptics.tap()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            showDial = open
        }
    }

    private var slideRange: ClosedRange<Double> {
        let caps = engine.capabilities
        let lo = max(-4, caps.minExposureBias), hi = min(4, caps.maxExposureBias)
        return lo < hi ? lo...hi : -4...4
    }

    /// Sliding sideways on the capture button changes exposure, a tick of haptic for every tenth of a stop.
    private func slide(_ phase: CaptureBand.SlidePhase) {
        switch phase {
        case .began:
            slideHide?.cancel()
            slideRaw = camera.exposureBias
            if engine.isManualExposure {
                Haptics.warning()
                camera.toast = "Exposure is manual. Set ISO back to Auto to slide."
                return
            }
            withAnimation(.easeOut(duration: 0.15)) { slideVisible = true }
        case .moved(let points):
            guard !engine.isManualExposure else { return }
            slideRaw = min(max(slideRaw + Double(points) / 75, slideRange.lowerBound), slideRange.upperBound)
            let stepped = (slideRaw * 10).rounded() / 10
            guard stepped != camera.exposureBias else { return }
            camera.exposureBias = stepped
            if stepped == 0 { Haptics.shutter() } else { Haptics.tick() }
        case .ended:
            let hide = DispatchWorkItem { withAnimation(.easeIn(duration: 0.25)) { slideVisible = false } }
            slideHide = hide
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: hide)
        }
    }

    // MARK: Viewfinder

    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                switch engine.status {
                case .running, .idle, .interrupted:
                    ViewfinderView(renderer: camera.renderer, hardwareShutterEnabled: settings.volumeButtonsCapture,
                                   onHardwareShutter: { camera.shutterPressed() })
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { tap in focus(at: tap.location, in: geo.size) })
                        .gesture(MagnificationGesture()
                            .onChanged { scale in
                                if pinchStart == nil { pinchStart = engine.zoomFactor }
                                engine.setZoom((pinchStart ?? 1) * scale)
                            }
                            .onEnded { _ in pinchStart = nil })
                        .mask { pictureMask(in: geo.size) }
                    if settings.showGrid { GridOverlay().allowsHitTesting(false) }
                    if settings.showLevel { LevelOverlay().allowsHitTesting(false) }
                    PoseLayer(coach: camera.poses, frameSize: camera.renderer.frameSize)
                    if let p = focusPoint { FocusReticle(focusing: engine.isFocusing || !focusSettled).position(p).allowsHitTesting(false) }
                    if case .interrupted(let reason) = engine.status { statusMessage("pause.circle", reason) }
                case .unauthorized:
                    VStack(spacing: 14) {
                        statusMessage("camera.fill", "Silver needs camera access to take photographs.")
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(PrimaryButtonStyle()).frame(width: 200)
                    }
                case .unavailable(let message):
                    statusMessage("camera.metering.unknown", message)
                }
                if camera.shutterFlash { Color.black.transition(.opacity) }
                if let n = camera.countdown {
                    Text("\(n)").font(.system(size: 96, weight: .thin, design: .rounded)).foregroundStyle(Theme.text)
                        .shadow(radius: 8).accessibilityLabel("\(n) seconds")
                }
            }
        }
        .animation(.easeOut(duration: 0.08), value: camera.shutterFlash)
    }

    /// Nests the picture in the black surround: the same height as before, a little black down
    /// each side and very slightly rounded corners. Only the preview is trimmed, never the photograph.
    private func pictureMask(in size: CGSize) -> some View {
        let frame = camera.renderer.frameSize
        let scale = (frame.width > 0 && frame.height > 0) ? min(size.width / frame.width, size.height / frame.height) : 1
        let shown = (frame.width > 0 && frame.height > 0) ? CGSize(width: frame.width * scale, height: frame.height * scale) : size
        let inset: CGFloat = 10
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .frame(width: max(0, min(shown.width, size.width) - inset * 2), height: shown.height)
            .position(x: size.width / 2, y: size.height / 2)
    }

    private func statusMessage(_ icon: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.champagne)
            Text(text).font(Theme.body(14)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Color.black.opacity(0.6)))
        .padding(24)
    }

    /// The exposure readout, histogram and tips belong to the advanced dial.
    private var showReadouts: Bool { showDial && settings.advancedDial }

    /// What sits over the picture. With the dial closed this is only what the photographer must
    /// know (sharing is on, a save is running); the readouts and tips appear with the dial.
    private var statusLayer: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    if showReadouts {
                        ExposureReadoutView(readout: engine.readout, manual: engine.isManualExposure, locked: engine.isExposureLocked)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    if let sharing = backend.activeSharing {
                        HStack(spacing: 5) {
                            Circle().fill(Theme.amber).frame(width: 7, height: 7)
                            Text("Sharing to \(sharing.albumTitle)").font(Theme.label(11)).foregroundStyle(Theme.text)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .accessibilityLabel("Photographs are being shared to \(sharing.albumTitle)")
                    }
                    if camera.pendingSaves > 0 { Badge(text: "Saving") }
                }
                Spacer()
                if showReadouts && settings.showHistogram { HistogramView(histogram: camera.histogram).frame(width: 96, height: 44) }
            }
            if showReadouts {
                if let id = camera.suggestedProfileID, let p = ProfileLibrary.profile(id: id) {
                    tip("\(camera.scene.title): try \(p.name)", icon: "sparkles") { camera.select(profile: p) }
                        .accessibilityHint("Switches the film profile")
                }
                if let message = camera.advice.message {
                    tip(message, icon: nil) { camera.applyAdvice() }.disabled(camera.advice.biasDelta == 0)
                }
                if let light = camera.portraitLight { lightLabel(light) }
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.top, 8)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.2), value: showDial)
    }

    /// How the face in frame is lit, named the way a photographer would: "Rembrandt light", and
    /// under it where the light comes from and the lighting ratio. Read-only; it changes nothing.
    private func lightLabel(_ light: PortraitLight.Reading) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(light.title).font(Theme.body(12, weight: .semibold))
            Text(light.detail).font(Theme.body(11)).foregroundStyle(Theme.secondary)
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(light.title). \(light.detail.replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: "1:", with: "1 to ")).")
        .accessibilityHint(light.pattern.explanation)
        .accessibilityIdentifier("portraitLight")
        .animation(.easeOut(duration: 0.2), value: light.pattern)
    }

    private func tip(_ text: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11)) }
                Text(text).font(Theme.body(12, weight: .medium))
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12).frame(minHeight: 32)
            .background(.ultraThinMaterial, in: Capsule())
            .frame(minHeight: Theme.minTouch)
        }
        .buttonStyle(.plain)
    }

    /// Focus was found: close the ring with a tick, then clear it.
    private func focusDidSettle(at location: CGPoint) {
        guard focusPoint == location, !focusSettled else { return }
        focusSettled = true
        Haptics.tick()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if focusPoint == location { focusPoint = nil } }
    }

    private func focus(at location: CGPoint, in size: CGSize) {
        // The frame is aspect-fitted inside the view; map the tap into the picture.
        let frame = camera.renderer.frameSize
        let scale = min(size.width / frame.width, size.height / frame.height)
        let shown = CGSize(width: frame.width * scale, height: frame.height * scale)
        let origin = CGPoint(x: (size.width - shown.width) / 2, y: (size.height - shown.height) / 2)
        let n = CGPoint(x: (location.x - origin.x) / shown.width, y: (location.y - origin.y) / shown.height)
        guard n.x >= 0, n.x <= 1, n.y >= 0, n.y <= 1 else { return }
        camera.focus(at: n)
        focusPoint = location
        focusSettled = false
        // The lens takes a moment to start moving; after that the ring follows it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard focusPoint == location, !engine.isFocusing else { return }
            focusDidSettle(at: location)
        }
        // Never leave the ring on screen if focus can't be found.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if focusPoint == location { focusPoint = nil } }
    }

}

// MARK: - Pieces

/// The capture control. It looks like a slim white pill, but the whole band across the bottom of
/// the screen takes the photograph, so a thumb that lands near the pill still captures.
/// Swiping up from the band opens the dial; swiping down puts it away. Holding it records a
/// video, as the built-in camera does: Capture turns into a red record button until let go.
struct CaptureBand: View {
    let height: CGFloat
    let busy: Bool
    let counting: Bool
    let dialOpen: Bool
    var caption: String?
    var leftHanded = false
    let onCapture: () -> Void
    var onLibrary: () -> Void = {}
    /// Opens or closes the dial.
    var onDial: (Bool) -> Void = { _ in }
    /// Sideways slide on the band: when it begins, each distance moved (in points), and when it ends.
    var onSlide: (SlidePhase) -> Void = { _ in }
    /// True while a video records; `recordingStartedAt` drives the running time.
    var recording = false
    var recordingStartedAt: Date?
    var onHoldBegan: () -> Void = {}
    var onHoldEnded: () -> Void = {}

    /// How long a still press takes to become a video.
    static let holdDelay: Duration = .milliseconds(450)

    enum SlidePhase: Equatable { case began, moved(CGFloat), ended }
    private enum Mode { case undecided, slide, vertical }

    /// How far a thumb may roll during a tap and still take the photograph. A slide or swipe has to
    /// travel further than this, so a firm or slightly sliding tap anywhere on the band always captures.
    static let tapSlop: CGFloat = 28

    @GestureState private var pressed = false
    @State private var mode: Mode = .undecided
    @State private var lastX: CGFloat = 0
    @State private var lean: CGFloat = 0
    @State private var holdTimer: Task<Void, Never>?
    /// The current press turned into a video, so letting go stops it rather than taking a photograph.
    @State private var holding = false

    private var blocked: Bool { busy && !counting }

    var body: some View {
        GeometryReader { geo in
            content
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(drag(width: geo.size.width))
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            // Library on one side, the menu on the other, Capture in the middle. Left-handed mirrors the sides.
            HStack(spacing: 16) {
                if leftHanded { menuButton } else { libraryButton }
                pill
                if leftHanded { libraryButton } else { menuButton }
            }
            .padding(.horizontal, 18)
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder private var pillLabel: some View {
        ZStack {
            if recording {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white).frame(width: 13, height: 13)
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        Text(Self.elapsed(since: recordingStartedAt, now: context.date))
                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(Color.white)
            } else {
                VStack(spacing: 1) {
                    Text(counting ? "Cancel timer" : "Capture").font(.system(size: 17, weight: .semibold))
                    if let caption, !counting { Text(caption).font(Theme.mono(10)).opacity(0.7).lineLimit(1) }
                }
                .foregroundStyle(Color.black)
            }
        }
    }

    private var pillFill: Color {
        recording ? Self.recordRed : Color.white.opacity(blocked ? 0.55 : 1)
    }

    private var pillShape: some View {
        pillLabel
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(Capsule().fill(pillFill))
        .overlay(Capsule().strokeBorder(Self.recordRed.opacity(recording ? 0.35 : 0), lineWidth: 4).padding(-4))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: recording)
    }

    private var pillAccessibilityLabel: String {
        if recording { return "Stop recording" }
        return counting ? "Cancel timer" : "Take photograph"
    }

    private func pillActivated() {
        if recording { onHoldEnded() } else if !blocked { onCapture() }
    }

    private func recordFromAccessibility() {
        if !recording { onHoldBegan() }
    }

    private var pill: some View {
        pillShape
        .scaleEffect(pressed ? 0.95 : 1)
        .offset(x: lean)
        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: pressed)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(pillAccessibilityLabel)
        .accessibilityHint("Touch and hold to record a video. Slide sideways to change exposure.")
        .accessibilityAction { pillActivated() }
        .accessibilityAction(named: "Record video") { recordFromAccessibility() }
        .accessibilityAction(named: "Show dial") { onDial(true) }
        .accessibilityAction(named: "Brighter") { onSlide(.began); onSlide(.moved(25)); onSlide(.ended) }
        .accessibilityAction(named: "Darker") { onSlide(.began); onSlide(.moved(-25)); onSlide(.ended) }
        .accessibilityIdentifier("shutterButton")
    }

    private static let recordRed = Color(red: 0.898, green: 0.216, blue: 0.173)

    static func elapsed(since start: Date?, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start ?? now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var libraryButton: some View {
        Button { Haptics.tap(); onLibrary() } label: {
            // The photograph fills the whole button, edge to edge, inside a thin frosted rim.
            LastPhotoButton()
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(LiquidPressStyle(scale: 0.92))
        .accessibilityLabel("Library")
        .accessibilityIdentifier("galleryButton")
    }

    private var menuButton: some View {
        Button { onDial(!dialOpen) } label: {
            Image(systemName: dialOpen ? "chevron.down" : "chevron.up")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 60, height: 60)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.22)))
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(LiquidPressStyle(scale: 0.92))
        .accessibilityLabel(dialOpen ? "Close controls" : "Controls")
        .accessibilityIdentifier("menuButton")
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressed) { value, state, _ in
                state = abs(value.translation.height) < Self.tapSlop && abs(value.translation.width) < Self.tapSlop
            }
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                if holding { return }
                // A press that stays put for a moment becomes a video.
                if holdTimer == nil, mode == .undecided, !blocked, !dialOpen {
                    holdTimer = Task { @MainActor in
                        try? await Task.sleep(for: Self.holdDelay)
                        guard !Task.isCancelled, mode == .undecided else { return }
                        holding = true
                        onHoldBegan()
                    }
                }
                if abs(dx) > Self.tapSlop || abs(dy) > Self.tapSlop { holdTimer?.cancel() }
                if mode == .undecided {
                    if abs(dx) > Self.tapSlop, abs(dx) > abs(dy) * 1.2 {
                        mode = .slide; lastX = dx; onSlide(.began)
                    } else if abs(dy) > Self.tapSlop {
                        mode = .vertical
                    }
                }
                if mode == .slide {
                    onSlide(.moved(dx - lastX))
                    lastX = dx
                    lean = max(-18, min(18, dx * 0.12))
                }
            }
            .onEnded { value in
                holdTimer?.cancel(); holdTimer = nil
                if holding { holding = false; onHoldEnded(); return }
                let finished = mode
                mode = .undecided
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { lean = 0 }
                if finished == .slide { onSlide(.ended); return }
                let dy = value.translation.height, dx = value.translation.width
                if dy < -36, abs(dy) > abs(dx) { onDial(true) }
                else if dy > 36, abs(dy) > abs(dx) { onDial(false) }
                else if abs(dy) < Self.tapSlop, abs(dx) < Self.tapSlop, !blocked { onCapture() }
            }
    }
}

/// The value shown above the capture button while the thumb slides on it.
struct SlideReadout: View {
    let value: Double
    let range: ClosedRange<Double>

    var body: some View {
        let span = max(range.upperBound - range.lowerBound, 0.1)
        let selected = Int((((value - range.lowerBound) / span) * 24).rounded())
        VStack(spacing: 8) {
            Text("EXPOSURE").font(Theme.label(11)).tracking(1.6).foregroundStyle(Color.white.opacity(0.85))
            Text(String(format: "%+.1f", value)).font(Theme.mono(34)).foregroundStyle(Color.white)
                .contentTransition(.numericText())
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<25, id: \.self) { i in
                    Capsule()
                        .fill(Color.white.opacity(i == selected ? 1 : 0.5))
                        .frame(width: i == selected ? 3 : 2, height: i == selected ? 26 : (i % 6 == 0 ? 16 : 10))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 26)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 45)
        .accessibilityHidden(true)
    }
}

/// The Library button's face: the most recent developed photograph, faded in over the icon.
/// It shows the newest photograph in the library, whether it was taken now or on an earlier day.
struct LastPhotoButton: View {
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var shownKey: String = ""

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color.white)
                .opacity(image == nil ? 1 : 0)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 60, height: 60)
                    .clipShape(Circle())
                    .id(shownKey)
                    .transition(.opacity)
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(Circle())
        // A 2 pt frosted rim, always: light on glass, brighter at the top left. Even a near-black
        // photograph then reads as a button with a picture in it.
        .overlay(
            Circle().strokeBorder(
                LinearGradient(colors: [Color.white.opacity(0.8), Color.white.opacity(0.22)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 2
            )
        )
        .task(id: "\(darkroom.renderTick)-\(camera.lastPhotoID?.uuidString ?? "")") { load() }
    }

    private func load() {
        guard let photo = darkroom.latestDevelopedPhoto() else {
            withAnimation(fade) { image = nil; shownKey = "" }
            return
        }
        let key: String = "\(photo.id.uuidString)-\(photo.renderVersion)"
        guard key != shownKey else { return }
        // Until the new frame's thumbnail is written, the previous photograph stays in place.
        guard let fresh: UIImage = ImageCache.shared.image(at: darkroom.thumbURL(photo)) else { return }
        withAnimation(fade) { image = fresh; shownKey = key }
    }

    private var fade: Animation { reduceMotion ? .linear(duration: 0.01) : .easeInOut(duration: 0.45) }
}

struct ExposureReadoutView: View {
    let readout: ExposureReadout
    let manual: Bool
    let locked: Bool

    var body: some View {
        HStack(spacing: 10) {
            item("ISO", readout.iso > 0 ? "\(Int(readout.iso.rounded()))" : "--")
            item("S", readout.shutterSeconds > 0 ? ExposureMath.shutterLabel(readout.shutterSeconds) : "--")
            item("EV", String(format: "%+.1f", readout.bias))
            if readout.kelvin > 0 { item("WB", ExposureMath.kelvinLabel(readout.kelvin)) }
            if manual || locked { Badge(text: manual ? "M" : "AE-L", color: Theme.amber) }
        }
        .accessibilityElement(children: .combine)
    }

    private func item(_ label: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(label).font(Theme.label(9)).foregroundStyle(Theme.secondary)
            Text(value).font(Theme.mono(12)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { context, size in
            let bins = histogram.luma
            guard let peak = bins.max(), peak > 0 else { return }
            let w = size.width / CGFloat(bins.count)
            // Square-root scale so small populations in the shadows and highlights stay visible.
            for (i, v) in bins.enumerated() {
                let h = CGFloat((Double(v) / Double(peak)).squareRoot()) * size.height
                let clipped = (i == bins.count - 1 && histogram.highlightClipping > 0.01) || (i == 0 && histogram.shadowClipping > 0.05)
                context.fill(Path(CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(1, w - 0.5), height: h)),
                             with: .color(clipped ? Theme.amber : Theme.text.opacity(0.85)))
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.45)))
        .accessibilityLabel("Histogram")
        .accessibilityValue(histogram.highlightClipping > 0.01 ? "Highlights clipping" : "No clipping")
    }
}

struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                for i in 1...2 {
                    let x = geo.size.width * CGFloat(i) / 3, y = geo.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// A ring tied to the lens: wide and breathing while the camera hunts for focus,
/// then it closes in and turns solid the moment focus is found.
struct FocusReticle: View {
    let focusing: Bool
    @State private var appeared = false
    @State private var breathe = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(focusing ? 0.75 : 1), lineWidth: focusing ? 1.5 : 2.5)
                .frame(width: 76, height: 76)
                .scaleEffect(!appeared ? 1.5 : (focusing ? (breathe ? 1.12 : 0.98) : 0.8))
            Circle()
                .fill(Color.white)
                .frame(width: 5, height: 5)
                .opacity(focusing ? 0 : 1)
        }
        .shadow(color: .black.opacity(0.45), radius: 3)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: focusing)
        .onAppear {
            withAnimation(.easeOut(duration: 0.2)) { appeared = true }
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { breathe = true }
        }
        .accessibilityHidden(true)
    }
}
