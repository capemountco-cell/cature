import SwiftUI
import AVFoundation
import CatureCore

/// Geometry for the standard dial: which of its four targets a point belongs to.
enum StandardDialTarget: String, CaseIterable {
    case more, flash, camera, look

    /// The corner is More; the rest of the dial is three equal slices. There are no dead zones,
    /// so a thumb that lands anywhere on the dial lands on something.
    static func target(angle: Double, distance: Double, radius: Double, cornerRadius: Double) -> StandardDialTarget? {
        guard distance <= radius else { return nil }
        if distance <= cornerRadius + 4 { return .more }
        let degrees = angle * 180 / .pi
        if degrees < 31 { return .flash }
        if degrees < 60 { return .camera }
        return .look
    }
}

/// One slice of the dial, drawn in its own bounding box so its frame is its real size.
struct DialSlice: Shape {
    let from: Double
    let to: Double
    let inner: CGFloat
    let outer: CGFloat
    let leading: Bool

    private func unit(_ degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: CGFloat(cos(a)), y: CGFloat(sin(a)))
    }

    /// The slice's box, measured from the dial's corner: x into the screen, y upward.
    var box: CGRect {
        let low = unit(from), high = unit(to)
        let minX = inner * high.x, maxX = outer * low.x
        let minY = inner * low.y, maxY = outer * high.y
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    func path(in rect: CGRect) -> Path {
        let b = box
        func local(_ radius: CGFloat, _ degrees: Double) -> CGPoint {
            let u = unit(degrees)
            let x = radius * u.x - b.minX
            let y = b.maxY - radius * u.y
            return CGPoint(x: leading ? x : b.width - x, y: y)
        }
        var path = Path()
        let steps = 16
        path.move(to: local(outer, from))
        for i in 1...steps {
            let d: Double = from + (to - from) * Double(i) / Double(steps)
            path.addLine(to: local(outer, d))
        }
        for i in 0...steps {
            let d: Double = to - (to - from) * Double(i) / Double(steps)
            path.addLine(to: local(inner, d))
        }
        path.closeSubpath()
        return path
    }
}

/// The dial most people need: flash, camera and look as three large slices, More in the corner,
/// and brightness by sweeping anywhere. No words on the dial; a label names each change for two
/// seconds. Colour appears only on something that is switched on or being pressed.
struct StandardDial: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings
    let onClose: () -> Void

    @State private var pressed: StandardDialTarget?
    @State private var moved = false
    @State private var lastAngle: Double?
    @State private var lastStep = 0
    @State private var noteTitle = ""
    @State private var noteValue = ""
    @State private var noteShown = false
    @State private var noteToken = 0

    private let radius: CGFloat = 250
    private let cornerRadius: CGFloat = 88
    private var engine: CameraEngine { camera.engine }
    private var caps: CameraCapabilities { engine.capabilities }
    private var leading: Bool { settings.leftHanded }
    private var side: CGFloat { leading ? 1 : -1 }

    private var evRange: ClosedRange<Double> {
        let lo = max(-4, caps.minExposureBias), hi = min(4, caps.maxExposureBias)
        return lo < hi ? lo...hi : -4...4
    }

    private var brightness: Double {
        (camera.exposureBias - evRange.lowerBound) / (evRange.upperBound - evRange.lowerBound)
    }

    private var brightnessLabel: String { String(format: "%+.1f", camera.exposureBias) }

    // MARK: State of each slice

    private var isFront: Bool { engine.activeLens?.isFront ?? false }
    private var flashWord: String { engine.flashMode == .on ? "On" : engine.flashMode == .auto ? "Auto" : "Off" }
    private var flashIcon: String {
        switch engine.flashMode {
        case .on: return "bolt.fill"
        case .auto: return "bolt.badge.automatic"
        default: return "bolt.slash"
        }
    }

    /// Each button has a colour of its own, shown only while it is switched on or pressed.
    private static let flashColor = Color(hex: 0xFFD60A)   // yellow
    private static let cameraColor = Color(hex: 0x2DD4BF)  // teal
    private static let lookColor = Color(hex: 0xB197FC)    // purple
    private static let moreColor = Color(hex: 0x4ADE80)    // green

    /// Grey when off; yellow on automatic or on (the icon says which).
    private var flashFill: Color? {
        switch engine.flashMode {
        case .on, .auto: return StandardDial.flashColor
        default: return nil
        }
    }

    private var showsFilm: Bool { !camera.isAutoLookActive }

    /// The films Look steps through: favourites, or the first few when none are marked.
    private var lookChoices: [FilmProfile] {
        let favourites: [FilmProfile] = settings.favoriteProfileIDs.compactMap { ProfileLibrary.profile(id: $0) }
        return favourites.isEmpty ? Array(ProfileLibrary.all.prefix(6)) : favourites
    }

    // MARK: Actions

    private func show(_ title: String, _ value: String) {
        noteTitle = title
        noteValue = value
        noteToken += 1
        let token = noteToken
        withAnimation(.easeOut(duration: 0.15)) { noteShown = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard token == noteToken else { return }
            withAnimation(.easeIn(duration: 0.3)) { noteShown = false }
        }
    }

    private func stepFlash() {
        guard caps.hasFlash else {
            Haptics.warning()
            show("FLASH", "Not on this camera")
            return
        }
        Haptics.tap()
        engine.flashMode = engine.flashMode == .off ? .auto : (engine.flashMode == .auto ? .on : .off)
        show("FLASH", flashWord)
    }

    private func flipCamera() {
        Haptics.tap()
        let toFront = !isFront
        engine.flip()
        show("CAMERA", toFront ? "Front" : "Back")
    }

    private func stepLook() {
        if camera.isLookLocked {
            Haptics.warning()
            show("ROLL LOADED", camera.lookTitle)
            return
        }
        Haptics.tap()
        let choices = lookChoices
        let current: Int? = camera.isAutoLookActive ? nil : choices.firstIndex { $0.id == camera.profile.id }
        let next: Int = camera.isAutoLookActive ? 0 : (current.map { $0 + 1 } ?? choices.count)
        if next < choices.count {
            camera.select(profile: choices[next])
            show("LOOK", choices[next].name)
        } else {
            camera.enableAutoLook()
            show("LOOK", "Automatic")
        }
        camera.toast = nil
    }

    private func openMore() {
        Haptics.tap()
        app.showMore = true
    }

    private func activate(_ target: StandardDialTarget) {
        switch target {
        case .more: openMore()
        case .flash: stepFlash()
        case .camera: flipCamera()
        case .look: stepLook()
        }
    }

    private func setBrightness(_ position: Double) {
        let raw = evRange.lowerBound + position * (evRange.upperBound - evRange.lowerBound)
        camera.exposureBias = (raw * 10).rounded() / 10
    }

    private func nudge(_ direction: Double) {
        setBrightness(min(max(brightness + direction / 20, 0), 1))
        show("BRIGHTNESS", brightnessLabel)
    }

    // MARK: View

    var body: some View {
        GeometryReader { geo in
            let corner = CGPoint(x: leading ? 0 : geo.size.width, y: geo.size.height)
            ZStack {
                disc
                ticks.rotationEffect(.degrees(tickTurn))
                indexMark
                slice(.flash, from: 3, to: 30)
                slice(.camera, from: 32, to: 59)
                slice(.look, from: 61, to: 88)
                moreCorner
                if noteShown { pill.offset(offset(angle: 45, distance: radius + 50)).transition(.opacity) }
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(touch(corner: corner))
            .position(corner)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onAppear {
            // Standard has no manual controls, so nothing may be left stuck on manual.
            if engine.isManualExposure { engine.setAutoExposure() }
            if engine.isManualFocus { engine.setAutoFocus() }
            if engine.isManualWhiteBalance { engine.setAutoWhiteBalance() }
            // Say in words that Silver is choosing the film, and which one it has picked.
            if camera.isAutoLookActive { show("AUTO LOOK", camera.lookTitle) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("standardDial")
    }

    private var tickTurn: Double { (leading ? 1.0 : -1.0) * brightness * 120 }

    private func offset(angle: Double, distance: CGFloat) -> CGSize {
        let a = angle * .pi / 180
        return CGSize(width: side * distance * CGFloat(cos(a)), height: -distance * CGFloat(sin(a)))
    }

    private var disc: some View {
        let plate = Circle()
            .fill(.ultraThinMaterial)
            .overlay(Circle().fill(Color.black.opacity(0.35)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18)))
        return plate
            .accessibilityElement()
            .accessibilityLabel("Brightness")
            .accessibilityValue(brightnessLabel)
            .accessibilityHint("Sweep along the dial to change brightness.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudge(1)
                case .decrement: nudge(-1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Close dial") { onClose() }
    }

    private var ticks: some View {
        ZStack {
            ForEach(0..<72, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i % 6 == 0 ? 0.9 : 0.45))
                    .frame(width: 2, height: i % 6 == 0 ? 20 : 12)
                    .offset(y: -(radius - 20))
                    .rotationEffect(.degrees(Double(i) * 5))
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var indexMark: some View {
        Capsule()
            .fill(Color.white)
            .frame(width: 4, height: 42)
            .offset(y: -(radius - 13))
            .rotationEffect(.degrees(Double(side) * 45))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private func icon(for target: StandardDialTarget) -> String {
        switch target {
        case .flash: return flashIcon
        case .camera: return "arrow.triangle.2.circlepath"
        case .look: return showsFilm ? "camera.aperture" : "sparkles"
        case .more: return ""
        }
    }

    /// The colour of a slice that is switched on; nil while it is at rest.
    private func activeFill(for target: StandardDialTarget) -> Color? {
        switch target {
        case .flash: return flashFill
        case .camera: return isFront ? StandardDial.cameraColor : nil
        // Automatic look is a switched-on state: Silver is choosing the film.
        case .look: return camera.isAutoLookActive ? StandardDial.lookColor : nil
        default: return nil
        }
    }

    private func spoken(for target: StandardDialTarget) -> String {
        switch target {
        case .flash: return "Flash, " + flashWord
        case .camera: return "Camera, " + (isFront ? "front" : "back")
        case .look: return "Look, " + (camera.isAutoLookActive ? "automatic" : camera.lookTitle)
        case .more: return "More"
        }
    }

    private func slice(_ target: StandardDialTarget, from: Double, to: Double) -> some View {
        let shape = DialSlice(from: from, to: to, inner: cornerRadius + 8, outer: radius - 44, leading: leading)
        let box: CGRect = shape.box
        let active: Color? = activeFill(for: target)
        let film: Bool = target == .look && showsFilm
        let isPressed: Bool = pressed == target
        let ground: Color = active ?? (isPressed ? Color.white.opacity(0.34) : Theme.frost)
        let ink: Color = (active != nil) ? Color.black : Color.white
        let dimmed: Bool = target == .flash && !caps.hasFlash
        // The icon sits at the middle of the slice along its curve, not the middle of its box.
        let middle: Double = (from + to) / 2 * .pi / 180
        let reach: CGFloat = (shape.inner + shape.outer) / 2
        let centreX: CGFloat = reach * CGFloat(cos(middle))
        let centreY: CGFloat = reach * CGFloat(sin(middle))
        let iconShift = CGSize(width: side * (centreX - box.midX), height: -(centreY - box.midY))
        return ZStack {
            shape.fill(ground)
            if film {
                LookSwatch(key: camera.profile.id, profile: camera.profile)
                    .frame(width: box.width, height: box.height)
                    .clipShape(shape)
                    .overlay(shape.fill(Color.black.opacity(isPressed ? 0.05 : 0.25)))
            }
            Image(systemName: icon(for: target))
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(ink)
                .opacity(dimmed ? 0.4 : 1)
                .offset(iconShift)
        }
        .frame(width: box.width, height: box.height)
        .offset(x: side * box.midX, y: -box.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(spoken(for: target))
        .accessibilityAction { activate(target) }
        .accessibilityIdentifier("dial." + target.rawValue)
    }

    /// The corner itself: the easiest place on the screen to hit. Plain at rest, green while pressed.
    private var moreCorner: some View {
        let isPressed: Bool = pressed == .more
        let shape = DialSlice(from: 0, to: 90, inner: 0, outer: cornerRadius, leading: leading)
        return shape
            .fill(isPressed ? StandardDial.moreColor : Theme.frost)
            .frame(width: cornerRadius, height: cornerRadius)
            .offset(x: side * cornerRadius / 2, y: -cornerRadius / 2)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("More")
            .accessibilityHint("Albums, rolls and settings")
            .accessibilityAction { activate(.more) }
            .accessibilityIdentifier("dial.more")
    }

    private var pill: some View {
        VStack(spacing: 1) {
            Text(noteTitle).font(Theme.label(10)).tracking(1.2).foregroundStyle(Color.white.opacity(0.85)).lineLimit(1)
            Text(noteValue)
                .font(Theme.body(15, weight: .semibold))
                .foregroundStyle(Color.white)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 10)
        .frame(width: 140, height: 48)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: Touch

    private func target(at point: CGPoint, corner: CGPoint) -> StandardDialTarget? {
        let angle: Double = DialMath.angle(of: point, corner: corner, leading: leading)
        let dx = Double(point.x - corner.x), dy = Double(point.y - corner.y)
        let distance: Double = (dx * dx + dy * dy).squareRoot()
        return StandardDialTarget.target(angle: angle, distance: distance, radius: Double(radius), cornerRadius: Double(cornerRadius))
    }

    /// One gesture for the whole dial: a touch that stays put is a tap on what is under it;
    /// a touch that travels is a brightness sweep, wherever it started.
    private func touch(corner: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                let travel = abs(value.translation.width) + abs(value.translation.height)
                if !moved && travel < 12 {
                    pressed = target(at: value.startLocation, corner: corner)
                    return
                }
                moved = true
                pressed = nil
                let angle: Double = DialMath.angle(of: value.location, corner: corner, leading: leading)
                defer { lastAngle = angle }
                guard let previous = lastAngle else { return }
                let next: Double = DialMath.advance(brightness, from: previous, to: angle)
                setBrightness(next)
                show("BRIGHTNESS", brightnessLabel)
                let stepNow = Int((next * 40).rounded())
                if stepNow != lastStep { lastStep = stepNow; Haptics.tick() }
            }
            .onEnded { value in
                let wasSweep = moved
                let hit = pressed
                moved = false
                pressed = nil
                lastAngle = nil
                if !wasSweep, let hit { activate(hit) }
            }
    }
}
