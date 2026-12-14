import SwiftUI
import CatureCore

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
}

/// A dial that grows out of the bottom corner, under the thumb. Sweep along it to change the
/// current control; tap a control on the inner arc to switch. Tap anywhere else to put it away.
struct CornerDial: View {
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings
    let onClose: () -> Void
    /// Opens the rest of the options (look, tools, albums, rolls, settings).
    var onMore: () -> Void = {}

    @State private var parameter: DialParameter = .exposure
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
    private var films: [FilmProfile] { ProfileLibrary.all }

    private var parameters: [DialParameter] {
        var list: [DialParameter] = [.exposure]
        if caps.supportsManualExposure { list += [.iso, .shutter] }
        if caps.supportsManualFocus { list.append(.focus) }
        if caps.supportsManualWhiteBalance { list.append(.whiteBalance) }
        if !camera.isLookLocked { list.append(.film) }
        return list
    }

    private var evRange: ClosedRange<Double> {
        let lo = max(-4, caps.minExposureBias), hi = min(4, caps.maxExposureBias)
        return lo < hi ? lo...hi : -4...4
    }

    // MARK: Values

    private var position: Double {
        switch parameter {
        case .exposure: return (camera.exposureBias - evRange.lowerBound) / (evRange.upperBound - evRange.lowerBound)
        case .iso: return ExposureMath.logPosition(iso, min: caps.minISO, max: caps.maxISO)
        case .shutter: return ExposureMath.logPosition(shutter, min: caps.minShutter, max: caps.maxShutter)
        case .focus: return focus
        case .whiteBalance: return (kelvin - 2500) / 6500
        case .film: return DialMath.position(forIndex: films.firstIndex { $0.id == camera.profile.id } ?? 0, count: films.count)
        }
    }

    private func set(_ p: Double) {
        switch parameter {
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
            if film.id != camera.profile.id { camera.select(profile: film) }
        }
    }

    private var valueLabel: String {
        switch parameter {
        case .exposure: return String(format: "%+.1f", camera.exposureBias)
        case .iso: return engine.isManualExposure ? "\(Int(iso.rounded()))" : "Auto"
        case .shutter: return engine.isManualExposure ? ExposureMath.shutterLabel(shutter) : "Auto"
        case .focus: return engine.isManualFocus ? (focus >= 0.99 ? "∞" : String(format: "%.2f", focus)) : "Auto"
        case .whiteBalance: return engine.isManualWhiteBalance ? ExposureMath.kelvinLabel(kelvin) : "Auto"
        case .film: return camera.isAutoLookActive ? "Auto" : camera.profile.name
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
        let count = parameter == .film ? Double(max(films.count - 1, 1)) : 20
        set(min(max(position + direction / count, 0), 1))
    }

    // MARK: View

    var body: some View {
        GeometryReader { geo in
            let corner = CGPoint(x: leading ? 0 : geo.size.width, y: geo.size.height)
            ZStack {
                disc
                ticks.rotationEffect(.degrees((leading ? 1 : -1) * position * 120))
                ForEach(Array(parameters.enumerated()), id: \.element.id) { index, item in
                    chip(item).offset(offset(angle: chipAngle(index), distance: radius - 58))
                }
                readout.offset(x: (leading ? 1 : -1) * 118, y: -66)
                autoButton.offset(x: (leading ? 1 : -1) * 44, y: -136)
                moreButton.offset(x: (leading ? 1 : -1) * 38, y: -76)
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(sweep(corner: corner))
            .position(corner)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onAppear {
            syncFromDevice()
            if !parameters.contains(parameter) { parameter = .exposure }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cornerDial")
    }

    private var disc: some View {
        Circle()
            .fill(.ultraThinMaterial)
            .overlay(Circle().fill(Color.black.opacity(0.35)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18)))
            .accessibilityElement()
            .accessibilityLabel(parameter.title)
            .accessibilityValue(valueLabel)
            .accessibilityHint("Sweep along the dial to change the value.")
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
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func chipAngle(_ index: Int) -> Double {
        let count = parameters.count
        guard count > 1 else { return 45 }
        return 14 + 66 * Double(index) / Double(count - 1)
    }

    /// Offset from the corner for something `distance` away at `angle` degrees above the bottom edge.
    private func offset(angle: Double, distance: CGFloat) -> CGSize {
        let a = angle * .pi / 180
        return CGSize(width: (leading ? 1 : -1) * distance * CGFloat(cos(a)), height: -distance * CGFloat(sin(a)))
    }

    private func chip(_ item: DialParameter) -> some View {
        let selected = item == parameter
        return Button {
            Haptics.tick()
            syncFromDevice()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { parameter = item }
        } label: {
            Text(item.short)
                .font(Theme.body(12, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(selected ? Color.white : Theme.frost))
                .frame(width: Theme.minTouch, height: Theme.minTouch)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("dial.\(item.rawValue)")
    }

    private var readout: some View {
        VStack(alignment: leading ? .leading : .trailing, spacing: 2) {
            Text(parameter.title.uppercased()).font(Theme.label(11)).tracking(1.2).foregroundStyle(Color.white.opacity(0.8))
            Text(valueLabel)
                .font(Theme.mono(parameter == .film ? 15 : 26))
                .foregroundStyle(Color.white)
                .lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(leading ? .leading : .trailing)
                .contentTransition(.numericText())
        }
        .frame(width: 104, alignment: leading ? .leading : .trailing)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var autoButton: some View {
        Button(action: resetToAuto) {
            Text(parameter == .exposure ? "0" : "A")
                .font(Theme.mono(14, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: Theme.minTouch, height: Theme.minTouch)
                .background(Circle().fill(Theme.frost))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(parameter == .exposure ? "Reset exposure" : "\(parameter.title) automatic")
        .accessibilityIdentifier("dial.auto")
    }

    private var moreButton: some View {
        Button { Haptics.tap(); onMore() } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: Theme.minTouch, height: Theme.minTouch)
                .background(Circle().fill(Theme.frost))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More options")
        .accessibilityIdentifier("dial.more")
    }

    private func sweep(corner: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                let angle = DialMath.angle(of: value.location, corner: corner, leading: leading)
                defer { lastAngle = angle }
                guard let previous = lastAngle else { return }
                let next = DialMath.advance(position, from: previous, to: angle)
                set(next)
                let stepNow = Int((next * 40).rounded())
                if stepNow != lastStep { lastStep = stepNow; Haptics.tick() }
            }
            .onEnded { _ in lastAngle = nil }
    }
}
