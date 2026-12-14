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
    @State private var pinchStart: CGFloat?

    private var engine: CameraEngine { camera.engine }

    var body: some View {
        VStack(spacing: 8) {
            viewfinder
            if camera.showManual { ManualControlsPanel() }
            ProfileStrip()
            toolsRow
            CaptureSlab(busy: engine.isCapturing, counting: camera.countdown != nil,
                        caption: camera.roll.map { "\($0.name) · \($0.state.counter)" }) { camera.shutterPressed() }
                .padding(.horizontal, 14)
            bottomRow
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(Theme.background.ignoresSafeArea())
        .toast($camera.toast)
        .sheet(isPresented: $showModes) {
            CaptureModeSheet().presentationDetents([.medium, .large]).presentationBackground(Theme.surface)
        }
        .onAppear { if settings.hasOnboarded && app.destination == nil { engine.start() } }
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
        .padding(.horizontal, 14)
    }

    private func tool(_ icon: String, _ label: String, active: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .foregroundStyle(active ? Theme.background : Theme.text)
                .frame(width: 52, height: 52)
                .background(Circle().fill(active ? Theme.amber : Theme.raised))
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
                .background(Circle().fill(active ? Theme.amber : Theme.raised))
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
                .background(Circle().fill(camera.plan.format.isRAW ? Theme.champagne : Theme.raised))
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("Capture mode: \(settings.captureMode.title), recording \(camera.plan.format.badge)")
        .accessibilityIdentifier("captureModeButton")
    }

    private var bottomRow: some View {
        let items: [AnyView] = [
            AnyView(Button { app.destination = .gallery } label: {
                HStack(spacing: 10) { LastPhotoButton(); Text("Library") }
            }.buttonStyle(PillButtonStyle(height: 60)).accessibilityIdentifier("galleryButton")),
            AnyView(Button("Looks") { app.destination = .looks }.buttonStyle(PillButtonStyle(height: 60)).accessibilityIdentifier("looksButton")),
            AnyView(Menu {
                Button { app.destination = .rolls } label: { Label("Film rolls", systemImage: "film") }
                Button { app.destination = .albums } label: { Label("Shared albums", systemImage: "person.2") }
                Button { app.destination = .settings } label: { Label("Settings", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 60, height: 60).background(Circle().fill(Theme.raised))
                    .overlay(alignment: .topTrailing) {
                        if backend.activeSharing != nil { Circle().fill(Theme.amber).frame(width: 10, height: 10).padding(6) }
                    }
            }
            .accessibilityLabel("More: film rolls, shared albums, settings")
            .accessibilityIdentifier("moreButton")),
        ]
        return HStack(spacing: 10) {
            ForEach(Array((settings.leftHanded ? items.reversed() : items).enumerated()), id: \.offset) { _, view in view }
        }
        .padding(.horizontal, 14)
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
                    if settings.showGrid { GridOverlay().allowsHitTesting(false) }
                    if settings.showLevel { LevelOverlay().allowsHitTesting(false) }
                    if let p = focusPoint { FocusReticle().position(p).allowsHitTesting(false) }
                    overlays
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
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .padding(.horizontal, 6)
        .animation(.easeOut(duration: 0.08), value: camera.shutterFlash)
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

    private var overlays: some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    ExposureReadoutView(readout: engine.readout, manual: engine.isManualExposure, locked: engine.isExposureLocked)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                    if let sharing = backend.activeSharing {
                        HStack(spacing: 5) {
                            Circle().fill(Theme.amber).frame(width: 7, height: 7)
                            Text("Sharing to \(sharing.albumTitle)").font(Theme.label(11)).foregroundStyle(Theme.text)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .accessibilityLabel("Photographs are being shared to \(sharing.albumTitle)")
                    }
                    if camera.pendingSaves > 0 { Badge(text: "Saving") }
                }
                Spacer()
                if settings.showHistogram { HistogramView(histogram: camera.histogram).frame(width: 96, height: 44) }
            }
            Spacer()
            if let id = camera.suggestedProfileID, let p = ProfileLibrary.profile(id: id) {
                Button { camera.select(profile: p) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.system(size: 11))
                        Text("\(camera.scene.title): try \(p.name)").font(Theme.body(12, weight: .medium))
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 12).frame(minHeight: 32)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .frame(minHeight: Theme.minTouch)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Switches the film profile")
            }
            if let message = camera.advice.message {
                Button { camera.applyAdvice() } label: {
                    Text(message).font(Theme.body(12, weight: .medium)).foregroundStyle(Theme.background)
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(Capsule().fill(Theme.champagne))
                        .frame(minHeight: Theme.minTouch)
                }
                .buttonStyle(.plain)
                .disabled(camera.advice.biasDelta == 0)
            }
        }
        .padding(10)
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if focusPoint == location { focusPoint = nil } }
    }

}

// MARK: - Pieces

/// The capture control: a full-width slab in the thumb zone instead of a small round shutter.
struct CaptureSlab: View {
    let busy: Bool
    let counting: Bool
    var caption: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(counting ? "Cancel timer" : "Capture").font(.system(size: 21, weight: .bold))
                if let caption, !counting { Text(caption).font(Theme.mono(11)).opacity(0.75) }
            }
            .foregroundStyle(Theme.background)
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(Capsule().fill(busy && !counting ? Theme.amber.opacity(0.55) : Theme.amber))
            .contentShape(Capsule())
        }
        .buttonStyle(LiquidPressStyle(scale: 0.965))
        .disabled(busy && !counting)
        .accessibilityLabel(counting ? "Cancel timer" : "Take photograph")
        .accessibilityIdentifier("shutterButton")
    }
}

/// Thumbnail of the most recent developed photograph.
struct LastPhotoButton: View {
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Theme.raised)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle").font(.system(size: 17)).foregroundStyle(Theme.secondary)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 9))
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

struct FocusReticle: View {
    @State private var scale: CGFloat = 1.4
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .stroke(Theme.amber, lineWidth: 1.5)
            .frame(width: 70, height: 70)
            .scaleEffect(scale)
            .onAppear { withAnimation(.easeOut(duration: 0.2)) { scale = 1 } }
            .accessibilityHidden(true)
    }
}
