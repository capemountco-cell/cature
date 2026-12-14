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

    /// The camera opens with nothing but the picture and the capture button.
    /// Everything else lives in one frosted panel, revealed by swiping up from the capture button.
    @State private var showOptions = false
    private let bandHeight: CGFloat = 104
    @State private var showDial = false
    @State private var slideVisible = false
    @State private var slideRaw: Double = 0
    @State private var slideHide: DispatchWorkItem?

    var body: some View {
        ZStack(alignment: .bottom) {
            viewfinder.ignoresSafeArea()
            statusLayer
            if showOptions {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { setOptions(false) }
                    .accessibilityHidden(true)
                optionsPanel
                    .padding(.horizontal, 14)
                    .padding(.bottom, bandHeight - 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if showDial {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { setDial(false) }
                    .accessibilityHidden(true)
            }
            if slideVisible {
                SlideReadout(value: camera.exposureBias, range: slideRange)
                    .padding(.bottom, bandHeight - 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
            CaptureBand(height: bandHeight, busy: engine.isCapturing, counting: camera.countdown != nil, optionsOpen: showOptions,
                        caption: camera.roll.map { "\($0.name) · \($0.state.counter)" }, leftHanded: settings.leftHanded,
                        onCapture: { camera.shutterPressed() }, onOptions: { setOptions($0) },
                        onLibrary: { app.destination = .gallery },
                        onDial: { setDial(true) }, onSlide: { slide($0) })
            if showDial {
                CornerDial(onClose: { setDial(false) }, onMore: { setOptions(true) })
                    .transition(.scale(scale: 0.2, anchor: settings.leftHanded ? .bottomLeading : .bottomTrailing).combined(with: .opacity))
            }
        }
        .background(Color.black.ignoresSafeArea())
        .toast($camera.toast)
        .sheet(isPresented: $showModes) {
            CaptureModeSheet().presentationDetents([.medium, .large]).presentationBackground(Theme.surface)
        }
        .onAppear { if settings.hasOnboarded && app.destination == nil { engine.start() } }
        .onChange(of: engine.isFocusing) { _, focusing in
            if !focusing, let point = focusPoint { focusDidSettle(at: point) }
        }
        .onChange(of: app.destination) { _, destination in if destination != nil { showOptions = false; showDial = false } }
    }

    private func setOptions(_ open: Bool) {
        guard open != showOptions else { return }
        Haptics.tick()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            showOptions = open
            if open { showDial = false }
        }
    }

    private func setDial(_ open: Bool) {
        guard open != showDial else { return }
        Haptics.tap()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            showDial = open
            if open { showOptions = false }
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

    /// The one panel that holds everything that is not Capture.
    private var optionsPanel: some View {
        VStack(spacing: 14) {
            if camera.showManual { ManualControlsPanel() }
            lookRow
            // Quick film switching without leaving the camera; the strip scrolls sideways.
            ProfileStrip()
            toolsRow
            navRow
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("optionsPanel")
    }

    /// Shows the film in use (and the scene, while Silver is choosing) and opens Looks.
    private var lookRow: some View {
        Button { Haptics.tap(); app.destination = .looks } label: {
            HStack(spacing: 12) {
                Image(systemName: camera.isAutoLookActive ? "sparkles" : "camera.aperture")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(camera.isAutoLookActive ? "AUTO LOOK · \(camera.scene.title.uppercased())" : (camera.isLookLocked ? "ROLL LOADED" : "LOOK"))
                        .font(Theme.label(11)).tracking(1.1).foregroundStyle(Theme.text.opacity(0.8))
                    Text(camera.lookTitle).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("Change").font(Theme.body(13, weight: .semibold)).foregroundStyle(Theme.text.opacity(0.8))
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.frost))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle(scale: 0.97))
        .accessibilityLabel(camera.isAutoLookActive
                            ? "Auto look. \(camera.scene.title) scene, using \(camera.lookTitle). Change look"
                            : "Look: \(camera.lookTitle). Change look")
        .accessibilityIdentifier("looksButton")
    }

    private var navRow: some View {
        let items: [AnyView] = [
            AnyView(navButton("person.2", "Albums", id: "albumsButton", dot: backend.activeSharing != nil) { app.destination = .albums }),
            AnyView(navButton("film", "Rolls", id: "rollsButton") { app.destination = .rolls }),
            AnyView(navButton("gearshape", "Settings", id: "settingsButton") { app.destination = .settings }),
        ]
        return HStack(spacing: 10) {
            ForEach(Array((settings.leftHanded ? items.reversed() : items).enumerated()), id: \.offset) { _, view in view }
        }
    }

    private func navButton(_ icon: String, _ title: String, id: String, dot: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(title).font(Theme.body(12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.frost))
            .overlay(alignment: .topTrailing) {
                if dot { Circle().fill(Theme.amber).frame(width: 9, height: 9).padding(8) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle(scale: 0.95))
        .accessibilityLabel(dot ? "\(title), sharing is on" : title)
        .accessibilityIdentifier(id)
    }

    // MARK: Thumb-zone controls

    /// Round 52 pt tool buttons directly above the capture slab. Mirrored for left-handed use.
    private var toolsRow: some View {
        let tools: [AnyView] = [
            AnyView(tool(flashIcon, "Flash \(flashLabel)", active: engine.flashMode != .off, enabled: engine.capabilities.hasFlash) { cycleFlash() }),
            AnyView(tool(camera.timerSeconds == 0 ? "timer" : "timer.circle.fill",
                         camera.timerSeconds == 0 ? "Self timer off" : "Self timer \(camera.timerSeconds) seconds", active: camera.timerSeconds != 0) {
                camera.timerSeconds = camera.timerSeconds == 0 ? 3 : (camera.timerSeconds == 3 ? 10 : 0)
            }),
            AnyView(lensButton),
            AnyView(tool("arrow.triangle.2.circlepath", "Switch camera") { engine.flip() }),
            AnyView(textTool("M", "Manual controls", active: camera.showManual) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { camera.showManual.toggle() }
            }),
            AnyView(modeButton),
        ]
        return HStack(spacing: 0) {
            ForEach(Array((settings.leftHanded ? tools.reversed() : tools).enumerated()), id: \.offset) { index, view in
                if index > 0 { Spacer(minLength: 4) }
                view
            }
        }
    }

    private func tool(_ icon: String, _ label: String, active: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .foregroundStyle(active ? Theme.background : Theme.text)
                .frame(width: 52, height: 52)
                .background(Circle().fill(active ? Color.white : Theme.frost))
        }
        .buttonStyle(LiquidPressStyle())
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func textTool(_ text: String, _ label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Text(text).font(Theme.mono(15, weight: .bold))
                .foregroundStyle(active ? Theme.background : Theme.text)
                .frame(width: 52, height: 52)
                .background(Circle().fill(active ? Color.white : Theme.frost))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// One button steps through the rear lenses, so there is no row of small targets to aim at.
    private var lensButton: some View {
        let rear = engine.lenses.filter { !$0.isFront }
        let title = engine.activeLens.map { $0.isFront ? "F" : "\($0.title)×" } ?? "1×"
        return textTool(title, "Lens \(title). Tap for the next lens.") {
            guard !rear.isEmpty else { return }
            let i = rear.firstIndex { $0 == engine.activeLens } ?? -1
            engine.select(rear[(i + 1) % rear.count])
        }
    }

    private var modeButton: some View {
        Button { Haptics.tap(); showModes = true } label: {
            Text(camera.plan.format.badge).font(Theme.label(10, weight: .bold)).tracking(0.6)
                .foregroundStyle(camera.plan.format.isRAW ? Theme.background : Theme.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 52, height: 52)
                .background(Circle().fill(camera.plan.format.isRAW ? Color.white : Theme.frost))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("Capture mode: \(camera.captureMode.title), recording \(camera.plan.format.badge)")
        .accessibilityIdentifier("captureModeButton")
    }

    private var flashIcon: String {
        switch engine.flashMode {
        case .on: return "bolt.fill"
        case .auto: return "bolt.badge.automatic"
        default: return "bolt.slash"
        }
    }
    private var flashLabel: String { engine.flashMode == .on ? "on" : engine.flashMode == .auto ? "auto" : "off" }
    private func cycleFlash() {
        engine.flashMode = engine.flashMode == .off ? .auto : (engine.flashMode == .auto ? .on : .off)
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

    /// What sits over the picture. With the options closed this is only what the photographer must
    /// know (sharing is on, a save is running); the readouts and tips appear with the options.
    private var statusLayer: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    if showOptions {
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
                if showOptions && settings.showHistogram { HistogramView(histogram: camera.histogram).frame(width: 96, height: 44) }
            }
            if showOptions {
                if let id = camera.suggestedProfileID, let p = ProfileLibrary.profile(id: id) {
                    tip("\(camera.scene.title): try \(p.name)", icon: "sparkles") { camera.select(profile: p) }
                        .accessibilityHint("Switches the film profile")
                }
                if let message = camera.advice.message {
                    tip(message, icon: nil) { camera.applyAdvice() }.disabled(camera.advice.biasDelta == 0)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.top, 8)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.2), value: showOptions)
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
/// Swiping up from the band reveals the options; swiping down hides them.
struct CaptureBand: View {
    let height: CGFloat
    let busy: Bool
    let counting: Bool
    let optionsOpen: Bool
    var caption: String?
    var leftHanded = false
    let onCapture: () -> Void
    let onOptions: (Bool) -> Void
    var onLibrary: () -> Void = {}
    /// Swipe up from the bottom corner on the thumb's side.
    var onDial: () -> Void = {}
    /// Sideways slide on the band: when it begins, each distance moved (in points), and when it ends.
    var onSlide: (SlidePhase) -> Void = { _ in }

    enum SlidePhase: Equatable { case began, moved(CGFloat), ended }
    private enum Mode { case undecided, slide, vertical }

    @GestureState private var pressed = false
    @State private var mode: Mode = .undecided
    @State private var lastX: CGFloat = 0
    @State private var lean: CGFloat = 0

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

    private var pill: some View {
        VStack(spacing: 1) {
            Text(counting ? "Cancel timer" : "Capture").font(.system(size: 17, weight: .semibold))
            if let caption, !counting { Text(caption).font(Theme.mono(10)).opacity(0.7).lineLimit(1) }
        }
        .foregroundStyle(Color.black)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(Capsule().fill(Color.white.opacity(blocked ? 0.55 : 1)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .scaleEffect(pressed ? 0.95 : 1)
        .offset(x: lean)
        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: pressed)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(counting ? "Cancel timer" : "Take photograph")
        .accessibilityHint("Slide sideways to change exposure.")
        .accessibilityAction { if !blocked { onCapture() } }
        .accessibilityAction(named: "Show dial") { onDial() }
        .accessibilityAction(named: "Brighter") { onSlide(.began); onSlide(.moved(25)); onSlide(.ended) }
        .accessibilityAction(named: "Darker") { onSlide(.began); onSlide(.moved(-25)); onSlide(.ended) }
        .accessibilityIdentifier("shutterButton")
    }

    private var libraryButton: some View {
        Button { Haptics.tap(); onLibrary() } label: {
            LastPhotoButton()
                .padding(4)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.22)))
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(LiquidPressStyle(scale: 0.92))
        .accessibilityLabel("Library")
        .accessibilityIdentifier("galleryButton")
    }

    private var menuButton: some View {
        Button { if optionsOpen { onOptions(false) } else { onDial() } } label: {
            Image(systemName: optionsOpen ? "chevron.down" : "chevron.up")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(optionsOpen ? Color.black : Color.white)
                .frame(width: 60, height: 60)
                .background {
                    if optionsOpen { Circle().fill(Color.white) } else { Circle().fill(.ultraThinMaterial) }
                }
                .overlay(Circle().strokeBorder(Color.white.opacity(0.22)))
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(LiquidPressStyle(scale: 0.92))
        .accessibilityLabel(optionsOpen ? "Close options" : "Controls")
        .accessibilityIdentifier("menuButton")
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressed) { value, state, _ in
                state = abs(value.translation.height) < 16 && abs(value.translation.width) < 24
            }
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                if mode == .undecided {
                    if abs(dx) > 14, abs(dx) > abs(dy) * 1.2 {
                        mode = .slide; lastX = dx; onSlide(.began)
                    } else if abs(dy) > 14 {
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
                let finished = mode
                mode = .undecided
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { lean = 0 }
                if finished == .slide { onSlide(.ended); return }
                let dy = value.translation.height, dx = value.translation.width
                let startX = value.startLocation.x
                let inCorner = leftHanded ? startX < 84 : startX > width - 84
                if dy < -36, abs(dy) > abs(dx) {
                    if inCorner { onDial() } else { onOptions(true) }
                } else if dy > 36, abs(dy) > abs(dx) { onOptions(false) }
                else if abs(dy) < 16, abs(dx) < 24, !blocked { onCapture() }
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

/// Thumbnail of the most recent developed photograph.
struct LastPhotoButton: View {
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(Theme.frost)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle").font(.system(size: 19, weight: .medium)).foregroundStyle(Color.white)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(Circle())
        .task(id: "\(darkroom.renderTick)-\(camera.lastPhotoID?.uuidString ?? "")") { load() }
    }

    private func load() {
        guard let id = camera.lastPhotoID, let photo = darkroom.photo(id: id), photo.isDeveloped() else { image = nil; return }
        image = ImageCache.shared.image(at: darkroom.thumbURL(photo))
    }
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
