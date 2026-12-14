import SwiftUI
import CatureCore

/// The four groups on the dial's inner ring.
enum DialGroup: String, CaseIterable, Identifiable {
    case light, look, tools, go
    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .look: return "Look"
        case .tools: return "Tools"
        case .go: return "Go"
        }
    }

    var hint: String {
        switch self {
        case .light: return "Exposure, ISO, shutter, white balance and focus"
        case .look: return "Auto look and films"
        case .tools: return "Flash, timer, lens, switch camera and capture mode"
        case .go: return "Albums, rolls and settings"
        }
    }
}

/// What the corner dial is turning.
enum DialParameter: String, CaseIterable, Identifiable {
    case exposure, iso, shutter, focus, whiteBalance, film
    var id: String { rawValue }

    var short: String {
        switch self {
        case .exposure: return "EV"
        case .iso: return "ISO"
        case .shutter: return "S"
        case .focus: return "MF"
        case .whiteBalance: return "WB"
        case .film: return "Film"
        }
    }

    var title: String {
        switch self {
        case .exposure: return "Exposure"
        case .iso: return "ISO"
        case .shutter: return "Shutter"
        case .focus: return "Focus"
        case .whiteBalance: return "White balance"
        case .film: return "Film"
        }
    }
}

/// Pure geometry for the dial, kept apart from the view so it can be tested.
enum DialMath {
    /// Angle of `point` seen from the dial's corner, in radians: 0 along the bottom edge, π/2 straight up.
    static func angle(of point: CGPoint, corner: CGPoint, leading: Bool) -> Double {
        let dx = leading ? point.x - corner.x : corner.x - point.x
        let dy = corner.y - point.y
        return atan2(Double(dy), Double(dx))
    }

    /// A full sweep of the thumb (`sweep` radians) covers the whole range.
    static func advance(_ position: Double, from old: Double, to new: Double, sweep: Double = 1.25) -> Double {
        min(max(position + (new - old) / sweep, 0), 1)
    }

    static func index(for position: Double, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return min(count - 1, max(0, Int((position * Double(count - 1)).rounded())))
    }

    static func position(forIndex index: Int, count: Int) -> Double {
        count > 1 ? Double(index) / Double(count - 1) : 0
    }

    /// Where item `index` of `count` sits on the arc, in degrees above the bottom edge.
    static func spread(index: Int, count: Int, from: Double, to: Double) -> Double {
        count > 1 ? from + (to - from) * Double(index) / Double(count - 1) : (from + to) / 2
    }
}

/// A dial that grows out of the bottom corner, under the thumb. Four groups (Light, Look, Tools,
/// Go) stay on the inner ring; the outer ring shows the chosen group's controls, each with its
/// value. Where a control has a range, the rim is a ruler that slides under a fixed mark.
/// Tap anywhere else to put the dial away.
struct CornerDial: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var backend: Backend
    let onClose: () -> Void
    /// Opens the capture mode list.
    var onModes: () -> Void = {}

    private enum Tool: String { case flash, timer, lens, flip, mode }

    @State private var group: DialGroup = .light
    @State private var parameter: DialParameter = .exposure
    @State private var tool: Tool = .mode
    @State private var iso: Double = 100
    @State private var shutter: Double = 1.0 / 125
    @State private var focus: Double = 0.5
    @State private var kelvin: Double = 5500
    @State private var lastAngle: Double?
    @State private var lastStep = 0

    private let radius: CGFloat = 250
    private var engine: CameraEngine { camera.engine }
    private var caps: CameraCapabilities { engine.capabilities }
    private var leading: Bool { settings.leftHanded }
    private var side: CGFloat { leading ? 1 : -1 }
    private var films: [FilmProfile] { ProfileLibrary.all }

    private var lightParameters: [DialParameter] {
        var list: [DialParameter] = [.exposure]
        if caps.supportsManualExposure { list += [.iso, .shutter] }
        if caps.supportsManualWhiteBalance { list.append(.whiteBalance) }
        if caps.supportsManualFocus { list.append(.focus) }
        return list
    }

    /// What a sweep along the rim changes right now, if anything.
    private var target: DialParameter? {
        switch group {
        case .light: return parameter
        case .look: return camera.isLookLocked ? nil : .film
        default: return nil
        }
    }

    private var evRange: ClosedRange<Double> {
        let lo = max(-4, caps.minExposureBias), hi = min(4, caps.maxExposureBias)
        return lo < hi ? lo...hi : -4...4
    }

    // MARK: Values

    private func position(of item: DialParameter) -> Double {
        switch item {
        case .exposure: return (camera.exposureBias - evRange.lowerBound) / (evRange.upperBound - evRange.lowerBound)
        case .iso: return ExposureMath.logPosition(iso, min: caps.minISO, max: caps.maxISO)
        case .shutter: return ExposureMath.logPosition(shutter, min: caps.minShutter, max: caps.maxShutter)
        case .focus: return focus
        case .whiteBalance: return (kelvin - 2500) / 6500
        case .film: return DialMath.position(forIndex: films.firstIndex { $0.id == camera.profile.id } ?? 0, count: films.count)
        }
    }

    private var turn: Double { target.map { position(of: $0) } ?? 0 }

    private func set(_ p: Double, for item: DialParameter) {
        switch item {
        case .exposure:
            let raw = evRange.lowerBound + p * (evRange.upperBound - evRange.lowerBound)
            camera.exposureBias = (raw * 10).rounded() / 10
        case .iso:
            iso = ExposureMath.logValue(p, min: caps.minISO, max: caps.maxISO)
            engine.setManualExposure(iso: iso, shutterSeconds: shutter)
        case .shutter:
            shutter = ExposureMath.logValue(p, min: caps.minShutter, max: caps.maxShutter)
            engine.setManualExposure(iso: iso, shutterSeconds: shutter)
        case .focus:
            focus = p
            engine.setManualFocus(lensPosition: focus)
        case .whiteBalance:
            kelvin = ((2500 + p * 6500) / 50).rounded() * 50
            engine.setWhiteBalance(kelvin: kelvin)
        case .film:
            let film = films[DialMath.index(for: p, count: films.count)]
            if film.id != camera.profile.id || camera.isAutoLookActive { camera.select(profile: film) }
        }
    }

    private func valueLabel(_ item: DialParameter) -> String {
        switch item {
        case .exposure: return String(format: "%+.1f", camera.exposureBias)
        case .iso: return engine.isManualExposure ? "\(Int(iso.rounded()))" : "Auto"
        case .shutter: return engine.isManualExposure ? ExposureMath.shutterLabel(shutter) : "Auto"
        case .focus: return engine.isManualFocus ? (focus >= 0.99 ? "∞" : String(format: "%.2f", focus)) : "Auto"
        case .whiteBalance: return engine.isManualWhiteBalance ? ExposureMath.kelvinLabel(kelvin) : "Auto"
        case .film: return camera.lookTitle
        }
    }

    private func resetToAuto() {
        Haptics.tap()
        switch parameter {
        case .exposure: camera.exposureBias = 0
        case .iso, .shutter: engine.setAutoExposure()
        case .focus: engine.setAutoFocus()
        case .whiteBalance: engine.setAutoWhiteBalance()
        case .film: camera.enableAutoLook()
        }
    }

    private func syncFromDevice() {
        let r = engine.readout
        if r.iso > 0 { iso = min(max(r.iso, caps.minISO), caps.maxISO) }
        if r.shutterSeconds > 0 { shutter = min(max(r.shutterSeconds, caps.minShutter), caps.maxShutter) }
        if r.kelvin > 0 { kelvin = min(max(r.kelvin, 2500), 9000) }
        focus = r.lensPosition
    }

    /// One nudge for VoiceOver and Switch Control.
    private func step(_ direction: Double) {
        guard let item = target else { return }
        let count = item == .film ? Double(max(films.count - 1, 1)) : 20
        set(min(max(position(of: item) + direction / count, 0), 1), for: item)
    }

    private func open(_ next: DialGroup) {
        Haptics.tick()
        syncFromDevice()
        if next == .light, !lightParameters.contains(parameter) { parameter = .exposure }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { group = next }
    }

    private func go(_ destination: AppDestination) {
        Haptics.tap()
        app.destination = destination
    }

    // MARK: Tools

    private var flashLabel: String { engine.flashMode == .on ? "On" : engine.flashMode == .auto ? "Auto" : "Off" }
    private var flashIcon: String {
        switch engine.flashMode {
        case .on: return "bolt.fill"
        case .auto: return "bolt.badge.automatic"
        default: return "bolt.slash"
        }
    }
    private var timerLabel: String { camera.timerSeconds == 0 ? "Off" : "\(camera.timerSeconds) s" }
    private var lensLabel: String { engine.activeLens.map { $0.isFront ? "Front" : "\($0.title)×" } ?? "1×" }
    private var lensShort: String { engine.activeLens.map { $0.isFront ? "F" : "\($0.title)×" } ?? "1×" }
    private var facingLabel: String { (engine.activeLens?.isFront ?? false) ? "Front" : "Back" }

    private var timerSpoken: String { camera.timerSeconds == 0 ? "Self timer off" : "Self timer \(camera.timerSeconds) seconds" }
    private var modeSpoken: String { "Capture mode: \(camera.captureMode.title), recording \(camera.plan.format.badge)" }

    private func nextLens() {
        let rear = engine.lenses.filter { !$0.isFront }
        guard !rear.isEmpty else { return }
        let i = rear.firstIndex { $0 == engine.activeLens } ?? -1
        engine.select(rear[(i + 1) % rear.count])
    }

    private func use(_ item: Tool) {
        Haptics.tap()
        tool = item
        switch item {
        case .flash: engine.flashMode = engine.flashMode == .off ? .auto : (engine.flashMode == .auto ? .on : .off)
        case .timer: camera.timerSeconds = camera.timerSeconds == 0 ? 3 : (camera.timerSeconds == 3 ? 10 : 0)
        case .lens: nextLens()
        case .flip: engine.flip()
        case .mode: onModes()
        }
    }

    // MARK: Readout

    private var readoutTitle: String {
        switch group {
        case .look:
            if camera.isLookLocked { return "ROLL LOADED" }
            return camera.isAutoLookActive ? "AUTO · \(camera.scene.title.uppercased())" : "FILM"
        case .light: return parameter.title.uppercased()
        case .tools:
            switch tool {
            case .flash: return "FLASH"
            case .timer: return "TIMER"
            case .lens: return "LENS"
            case .flip: return "CAMERA"
            case .mode: return "CAPTURE MODE"
            }
        case .go: return "OPEN"
        }
    }

    private var readoutValue: String {
        switch group {
        case .look: return camera.lookTitle
        case .light: return valueLabel(parameter)
        case .tools:
            switch tool {
            case .flash: return flashLabel
            case .timer: return timerLabel
            case .lens: return lensLabel
            case .flip: return facingLabel
            case .mode: return camera.captureMode.title
            }
        case .go: return backend.activeSharing != nil ? "Sharing is on" : "Places"
        }
    }

    private var readoutIsNumber: Bool { group == .light }

    // MARK: View

    private var tickTurn: Double { (leading ? 1.0 : -1.0) * turn * 120 }
    private var showsPill: Bool { group == .light || group == .look }

    var body: some View {
        GeometryReader { geo in
            let corner = CGPoint(x: leading ? 0 : geo.size.width, y: geo.size.height)
            ZStack {
                disc
                ticks.rotationEffect(.degrees(tickTurn))
                if target != nil { indexMark }
                moreCorner
                tabs
                ring
                if showsPill { pill.offset(offset(angle: 45, distance: radius + 50)) }
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(sweep(corner: corner))
            .position(corner)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onAppear { syncFromDevice() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cornerDial")
    }

    /// The fixed mark the ruler slides under.
    private var indexMark: some View {
        Capsule()
            .fill(Color.white)
            .frame(width: 4, height: 42)
            .offset(y: -(radius - 13))
            .rotationEffect(.degrees(Double(side) * 45))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    /// The four groups, always on the inner ring so switching is one tap.
    private var tabs: some View {
        let items: [DialGroup] = DialGroup.allCases
        return ForEach(items.indices, id: \.self) { index in
            groupChip(items[index]).offset(spot(index, of: items.count, from: 16, to: 78, inset: 122))
        }
    }

    @ViewBuilder private var ring: some View {
        switch group {
        case .light: lightRing
        case .look: lookRing
        case .tools: toolsRing
        case .go: goRing
        }
    }

    /// The corner itself, as on the Standard dial: More (albums, rolls, settings, and the switch
    /// back to the Standard dial). The easiest place on the screen to hit; green while pressed.
    private var moreCorner: some View {
        Button {
            Haptics.tap()
            app.showMore = true
        } label: {
            DialSlice(from: 0, to: 90, inner: 0, outer: Self.cornerRadius, leading: leading)
                .fill(Theme.frost)
                .frame(width: Self.cornerRadius, height: Self.cornerRadius)
                .contentShape(DialSlice(from: 0, to: 90, inner: 0, outer: Self.cornerRadius, leading: leading))
        }
        .buttonStyle(MoreCornerStyle(leading: leading, radius: Self.cornerRadius))
        .offset(x: side * Self.cornerRadius / 2, y: -Self.cornerRadius / 2)
        .accessibilityLabel("More")
        .accessibilityHint("Albums, rolls, settings and the Standard dial")
        .accessibilityIdentifier("dial.more")
    }

    static let cornerRadius: CGFloat = 88

    private func spot(_ index: Int, of count: Int, from: Double, to: Double, inset: CGFloat) -> CGSize {
        let angle: Double = DialMath.spread(index: index, count: count, from: from, to: to)
        return offset(angle: angle, distance: radius - inset)
    }

    private var lightRing: some View {
        let items: [DialParameter] = lightParameters
        return ForEach(items.indices, id: \.self) { index in
            parameterChip(items[index]).offset(spot(index, of: items.count, from: 14, to: 80, inset: 60))
        }
    }

    private var toolsRing: some View {
        let items: [Tool] = [.flash, .timer, .lens, .flip, .mode]
        return ForEach(items.indices, id: \.self) { index in
            toolChip(items[index]).offset(spot(index, of: items.count, from: 14, to: 80, inset: 60))
        }
    }


    private var allLooksChip: some View {
        chip(id: "looksButton", label: "All looks", selected: false, content: { Text("All") }, action: { go(.looks) })
    }

    /// Films near the one in use, as round samples that slide under the mark.
    private var nearbyFilms: [(step: Int, film: FilmProfile)] {
        let all: [FilmProfile] = films
        let current: Int = all.firstIndex { $0.id == camera.profile.id } ?? 0
        var list: [(step: Int, film: FilmProfile)] = []
        for step in [-1, 0, 1, 2] {
            let index: Int = current + step
            if index >= 0, index < all.count { list.append((step: step, film: all[index])) }
        }
        return list
    }

    private func filmSwatch(_ film: FilmProfile, step: Int) -> some View {
        let current: Bool = step == 0
        let size: CGFloat = current ? 54 : 44
        let locked: Bool = camera.isLookLocked
        return Button {
            Haptics.tick()
            camera.select(profile: film)
        } label: {
            LookSwatch(key: film.id, profile: film)
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white, lineWidth: current ? 3 : 0))
                .frame(width: max(size, Theme.minTouch), height: max(size, Theme.minTouch))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(locked).opacity(locked ? 0.45 : 1)
        .accessibilityLabel(film.name)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("dial.film.\(step)")
    }

    /// The film in use sits under the mark; the next ones come up from below as the thumb sweeps.
    private func filmSpot(_ step: Int) -> CGSize {
        let angle: Double = 45.0 - Double(step) * 16.0
        return offset(angle: angle, distance: radius - 60)
    }

    @ViewBuilder private var lookRing: some View {
        let items = nearbyFilms
        ForEach(items.indices, id: \.self) { index in
            filmSwatch(items[index].film, step: items[index].step).offset(filmSpot(items[index].step))
        }
        allLooksChip.offset(offset(angle: 80, distance: radius - 60))
    }

    @ViewBuilder private var goRing: some View {
        let sharing: Bool = backend.activeSharing != nil
        placeChip("person.2", "Albums", id: "albumsButton", dot: sharing) { go(.albums) }
            .offset(offset(angle: 22, distance: radius - 64))
        placeChip("film", "Rolls", id: "rollsButton") { go(.rolls) }
            .offset(offset(angle: 47, distance: radius - 64))
        placeChip("gearshape", "Settings", id: "settingsButton") { go(.settings) }
            .offset(offset(angle: 72, distance: radius - 64))
    }

    private var discLabel: String {
        if let target { return target.title }
        return group.title
    }

    private var discValue: String {
        if let target { return valueLabel(target) }
        return ""
    }

    private var discHint: String {
        target == nil ? "Choose a control." : "Sweep along the dial to change the value."
    }

    private var disc: some View {
        let plate = Circle()
            .fill(.ultraThinMaterial)
            .overlay(Circle().fill(Color.black.opacity(0.35)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18)))
        return plate
            .accessibilityElement()
            .accessibilityLabel(discLabel)
            .accessibilityValue(discValue)
            .accessibilityHint(discHint)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Close dial") { onClose() }
    }

    /// Marks around the rim. The whole ring turns with the value, so the dial feels like a real one.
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
        .opacity(target == nil ? 0.45 : 1)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// Offset from the corner for something `distance` away at `angle` degrees above the bottom edge.
    private func offset(angle: Double, distance: CGFloat) -> CGSize {
        let a = angle * .pi / 180
        return CGSize(width: side * distance * CGFloat(cos(a)), height: -distance * CGFloat(sin(a)))
    }

    /// One round control on the arc. `size` is what is drawn; the touch target is never under 44 pt.
    private func chip<Content: View>(id: String, label: String, selected: Bool, enabled: Bool = true, size: CGFloat = 46,
                                   @ViewBuilder content: () -> Content, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            content()
                .font(Theme.body(12, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: size, height: size)
                .background(Circle().fill(selected ? Color.white : Theme.frost))
                .frame(width: max(size, Theme.minTouch), height: max(size, Theme.minTouch))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func groupChip(_ item: DialGroup) -> some View {
        chip(id: "dial." + item.rawValue, label: item.title, selected: item == group, size: 44, content: {
            Text(item.title)
        }, action: { open(item) })
        .accessibilityHint(item.hint)
    }

    /// Name over value, so every control shows its setting without being tapped.
    private func twoLine(_ name: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Text(name).font(Theme.body(11, weight: .semibold))
            Text(value).font(Theme.mono(9))
        }
        .padding(.horizontal, 3)
    }

    private func parameterChip(_ item: DialParameter) -> some View {
        chip(id: "dial." + item.rawValue, label: item.title, selected: item == parameter, content: { twoLine(item.short, valueLabel(item)) }, action: {
            // Tapping the control already being turned puts it back to automatic (exposure to 0).
            if item == parameter { resetToAuto(); syncFromDevice(); return }
            Haptics.tick()
            syncFromDevice()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { parameter = item }
        })
        .accessibilityHint(item == parameter ? (item == .exposure ? "Double-tap to reset to 0" : "Double-tap to set to automatic") : "")
    }

    @ViewBuilder private func toolChip(_ item: Tool) -> some View {
        switch item {
        case .flash:
            chip(id: "dial.flash", label: "Flash " + flashLabel, selected: engine.flashMode != .off, enabled: caps.hasFlash,
                 content: { twoLine("Flash", flashLabel) }, action: { use(.flash) })
        case .timer:
            chip(id: "dial.timer", label: timerSpoken, selected: camera.timerSeconds != 0,
                 content: { twoLine("Timer", timerLabel) }, action: { use(.timer) })
        case .lens:
            chip(id: "dial.lens", label: "Lens " + lensLabel + ". Tap for the next lens.", selected: false,
                 content: { twoLine("Lens", lensShort) }, action: { use(.lens) })
        case .flip:
            chip(id: "dial.flip", label: "Switch camera, now " + facingLabel, selected: false,
                 content: { twoLine("Flip", facingLabel) }, action: { use(.flip) })
        case .mode:
            chip(id: "captureModeButton", label: modeSpoken, selected: camera.plan.format.isRAW,
                 content: { twoLine("Mode", camera.plan.format.badge) }, action: { use(.mode) })
        }
    }

    private func placeChip(_ icon: String, _ title: String, id: String, dot: Bool = false, action: @escaping () -> Void) -> some View {
        chip(id: id, label: dot ? "\(title), sharing is on" : title, selected: false, size: 60, content: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                Text(title).font(Theme.body(10, weight: .semibold))
            }
        }, action: action)
        .overlay(alignment: .topTrailing) {
            if dot { Circle().fill(Theme.amber).frame(width: 9, height: 9).padding(6) }
        }
    }

    /// The value under the mark, shown just outside the dial.
    /// The readout. In Light and Look it is also the way back to automatic: tap it to reset.
    private var pill: some View {
        Button {
            if group == .look { Haptics.tap(); camera.enableAutoLook() } else { resetToAuto(); syncFromDevice() }
        } label: {
            VStack(spacing: 1) {
                Text(readoutTitle).font(Theme.label(10)).tracking(1.2).foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(readoutValue)
                    .font(readoutIsNumber ? Theme.mono(17) : Theme.body(14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(resetLabel).font(Theme.label(9)).tracking(0.8).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(width: 150, height: 58)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(group == .look && (camera.isLookLocked || camera.isAutoLookActive))
        .accessibilityLabel("\(readoutTitle.capitalized) \(readoutValue)")
        .accessibilityHint(resetLabel.capitalized)
        .accessibilityIdentifier("dial.auto")
    }

    private var resetLabel: String {
        if group == .look { return camera.isAutoLookActive || camera.isLookLocked ? "" : "TAP FOR AUTO LOOK" }
        return parameter == .exposure ? "TAP TO RESET" : "TAP FOR AUTO"
    }


    private func sweep(corner: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                guard let item = target else { return }
                let angle = DialMath.angle(of: value.location, corner: corner, leading: leading)
                defer { lastAngle = angle }
                guard let previous = lastAngle else { return }
                let next = DialMath.advance(position(of: item), from: previous, to: angle)
                set(next, for: item)
                let stepNow = Int((next * 40).rounded())
                if stepNow != lastStep { lastStep = stepNow; Haptics.tick() }
            }
            .onEnded { _ in lastAngle = nil }
    }
}

/// The corner slice turns green while pressed, like the Standard dial's.
private struct MoreCornerStyle: ButtonStyle {
    let leading: Bool
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                if configuration.isPressed {
                    DialSlice(from: 0, to: 90, inner: 0, outer: radius, leading: leading)
                        .fill(Color(hex: 0x4ADE80))
                        .frame(width: radius, height: radius)
                        .allowsHitTesting(false)
                }
            }
    }
}
