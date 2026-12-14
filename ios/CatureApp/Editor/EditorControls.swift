import SwiftUI
import CatureCore

/// Slider bound to one numeric edit.
struct EditSlider: View {
    @ObservedObject var model: EditorModel
    let title: String
    let keyPath: WritableKeyPath<EditParameters, Double>
    var range: ClosedRange<Double> = -1...1
    var defaultValue: Double = 0
    var display: (Double) -> String = EditFormat.signedPercent

    var body: some View {
        ParameterSlider(title: title, value: model.binding(keyPath), range: range, defaultValue: defaultValue,
                        format: display, onEditingChanged: { model.editingChanged($0) })
            .frame(minHeight: 56)
    }
}

/// Slider for an effect that follows the film profile until moved. Double-tap returns it to the film's value.
struct InheritSlider: View {
    @ObservedObject var model: EditorModel
    let title: String
    let keyPath: WritableKeyPath<EditParameters, Double?>
    let range: ClosedRange<Double>
    let inherited: Double
    var display: (Double) -> String = EditFormat.percent

    var body: some View {
        let base = min(max(inherited, range.lowerBound), range.upperBound)
        ParameterSlider(title: title, value: model.binding(keyPath, inherited: base), range: range, defaultValue: base,
                        format: display, onEditingChanged: { model.editingChanged($0) })
            .frame(minHeight: 56)
    }
}

/// A titled group of controls inside a panel.
struct PanelSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: title).padding(.top, 10)
            content
        }
    }
}

/// Horizontally scrolling row of option pills.
struct ChipRow<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    let selected: Option
    let select: (Option) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    Chip(title: title(option), selected: option == selected) { select(option) }
                }
            }
        }
    }
}

/// Circular colour-grading pad: angle picks the hue, distance from the centre the strength.
struct GradeWheelPad: View {
    @ObservedObject var model: EditorModel
    let title: String
    let keyPath: WritableKeyPath<EditParameters, GradeWheel>
    @State private var dragging = false

    private static let hueStops: [(Double, Color)] = [
        (0, Color(hex: 0xE8507A)), (29, Color(hex: 0xE5483C)), (62, Color(hex: 0xE58A2E)), (105, Color(hex: 0xD9C93A)),
        (142, Color(hex: 0x4FB84A)), (195, Color(hex: 0x35B9B5)), (262, Color(hex: 0x3F6FE0)), (305, Color(hex: 0x8B52D9)),
        (345, Color(hex: 0xD650B4)), (360, Color(hex: 0xE8507A)),
    ]

    /// Hue increases anticlockwise on screen (yellow up), so gradient locations are mirrored.
    private static let gradient: Gradient = {
        let stops = hueStops.map { Gradient.Stop(color: $0.1, location: CGFloat(1 - $0.0 / 360)) }
        return Gradient(stops: stops.sorted { $0.location < $1.location })
    }()

    private let diameter: CGFloat = 132

    var body: some View {
        let wheel = model.edits[keyPath: keyPath]
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(Theme.body(13)).foregroundStyle(Theme.text)
                Spacer()
                Text(wheel.amount > 0.005 ? String(format: "%.0f° · %.0f", normalizedHue(wheel.hue), wheel.amount * 100) : "Off")
                    .font(Theme.mono(12))
                    .foregroundStyle(wheel.amount > 0.005 ? Theme.amber : Theme.secondary)
            }
            HStack(alignment: .center, spacing: 16) {
                pad(wheel)
                VStack(spacing: 4) {
                    ParameterSlider(title: "Lightness", value: model.wheelBinding(keyPath, \.luminance), range: -1...1, defaultValue: 0,
                                    format: EditFormat.signedPercent, onEditingChanged: { model.editingChanged($0) })
                    Button("Reset \(title.lowercased())") {
                        model.change { $0[keyPath: keyPath] = .zero }
                    }
                    .font(Theme.body(13, weight: .medium))
                    .foregroundStyle(Theme.champagne)
                    .frame(maxWidth: .infinity, minHeight: Theme.minTouch, alignment: .leading)
                }
            }
        }
    }

    private func normalizedHue(_ h: Double) -> Double {
        let r = h.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    private func pad(_ wheel: GradeWheel) -> some View {
        let radius = diameter / 2
        let angle = wheel.hue * .pi / 180
        let knob = CGSize(width: CGFloat(cos(angle) * wheel.amount) * radius, height: CGFloat(-sin(angle) * wheel.amount) * radius)
        return ZStack {
            Circle().fill(AngularGradient(gradient: GradeWheelPad.gradient, center: .center)).opacity(0.55)
            Circle().fill(RadialGradient(colors: [Theme.surface, Theme.surface.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
            Circle().stroke(Theme.divider, lineWidth: 1)
            Circle()
                .fill(Theme.text)
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                .offset(knob)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !dragging { dragging = true; model.editingChanged(true) }
                    let dx = Double(value.location.x - radius), dy = Double(value.location.y - radius)
                    let amount = min(1, (dx * dx + dy * dy).squareRoot() / Double(radius))
                    var hue = atan2(-dy, dx) * 180 / .pi
                    if hue < 0 { hue += 360 }
                    var w = model.edits[keyPath: keyPath]
                    w.hue = hue
                    w.amount = amount < 0.04 ? 0 : amount
                    model.edits[keyPath: keyPath] = w
                }
                .onEnded { _ in
                    dragging = false
                    model.editingChanged(false)
                }
        )
        .accessibilityElement()
        .accessibilityLabel("\(title) colour wheel")
        .accessibilityValue(wheel.amount > 0.005 ? "Hue \(Int(normalizedHue(wheel.hue))) degrees, strength \(Int(wheel.amount * 100)) percent" : "Off")
        .accessibilityAdjustableAction { direction in
            model.change { e in
                var w = e[keyPath: keyPath]
                w.amount = min(1, max(0, w.amount + (direction == .increment ? 0.05 : -0.05)))
                e[keyPath: keyPath] = w
            }
        }
    }
}

enum CurveChannel: String, CaseIterable, Identifiable {
    case luma, red, green, blue
    var id: String { rawValue }

    var title: String {
        switch self {
        case .luma: return "Luma"
        case .red: return "Red"
        case .green: return "Green"
        case .blue: return "Blue"
        }
    }

    var keyPath: WritableKeyPath<EditParameters, CurvePoints> {
        switch self {
        case .luma: return \.curveLuma
        case .red: return \.curveRed
        case .green: return \.curveGreen
        case .blue: return \.curveBlue
        }
    }

    var color: Color {
        switch self {
        case .luma: return Theme.text
        case .red: return Color(hex: 0xE5483C)
        case .green: return Color(hex: 0x4FB84A)
        case .blue: return Color(hex: 0x4F84F0)
        }
    }
}

/// Tone curve with draggable points. Touch empty space to add a point; drag a point well outside
/// the box to remove it.
struct CurveEditor: View {
    @ObservedObject var model: EditorModel
    @State private var channel: CurveChannel = .luma
    @State private var active: Int?
    @State private var dragging = false
    @State private var removed = false

    private let side: CGFloat = 240

    var body: some View {
        let curve = model.edits[keyPath: channel.keyPath]
        VStack(alignment: .leading, spacing: 8) {
            ChipRow(options: CurveChannel.allCases, title: { $0.title }, selected: channel) { channel = $0 }
            HStack {
                Spacer(minLength: 0)
                canvas(curve)
                Spacer(minLength: 0)
            }
            HStack {
                Text("Touch to add a point. Drag a point out of the box to remove it.")
                    .font(Theme.body(12)).foregroundStyle(Theme.secondary)
                Spacer()
                Button("Reset") { model.change { $0[keyPath: channel.keyPath] = .identity } }
                    .font(Theme.body(13, weight: .medium))
                    .foregroundStyle(curve.isIdentity ? Theme.secondary : Theme.champagne)
                    .frame(minWidth: Theme.minTouch, minHeight: Theme.minTouch)
                    .disabled(curve.isIdentity)
            }
        }
    }

    private func canvas(_ curve: CurvePoints) -> some View {
        let evaluator = CurveEvaluator(curve)
        let points = curve.sanitized.points
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8).fill(Theme.surface)
            gridPath.stroke(Theme.divider, lineWidth: 1)
            Path { p in
                p.move(to: CGPoint(x: 0, y: side)); p.addLine(to: CGPoint(x: side, y: 0))
            }
            .stroke(Theme.divider, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            Path { p in
                let steps = 64
                for i in 0...steps {
                    let x = Double(i) / Double(steps)
                    let y = min(max(evaluator(x), 0), 1)
                    let pt = CGPoint(x: CGFloat(x) * side, y: CGFloat(1 - y) * side)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
            }
            .stroke(channel.color, lineWidth: 2)
            ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                Circle()
                    .fill(index == active ? Theme.amber : channel.color)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                    .position(x: CGFloat(point.x) * side, y: CGFloat(1 - point.y) * side)
            }
        }
        .frame(width: side, height: side)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in drag(to: value.location) }
                .onEnded { _ in
                    active = nil; removed = false
                    if dragging { dragging = false; model.editingChanged(false) }
                }
        )
        .accessibilityElement()
        .accessibilityLabel("\(channel.title) tone curve")
        .accessibilityValue(curve.isIdentity ? "Straight" : "\(points.count) points")
    }

    private var gridPath: Path {
        Path { p in
            for i in 1..<4 {
                let v = side * CGFloat(i) / 4
                p.move(to: CGPoint(x: v, y: 0)); p.addLine(to: CGPoint(x: v, y: side))
                p.move(to: CGPoint(x: 0, y: v)); p.addLine(to: CGPoint(x: side, y: v))
            }
        }
    }

    private func drag(to location: CGPoint) {
        guard !removed else { return }
        var pts = model.edits[keyPath: channel.keyPath].sanitized.points
        let x = Double(location.x / side), y = Double(1 - location.y / side)

        if !dragging {
            dragging = true
            model.editingChanged(true)
            // Pick the nearest existing point, or add a new one.
            var best: Int?
            var bestDistance = Double.greatestFiniteMagnitude
            for (i, p) in pts.enumerated() {
                let d = ((p.x - x) * (p.x - x) + (p.y - y) * (p.y - y)).squareRoot() * Double(side)
                if d < bestDistance { bestDistance = d; best = i }
            }
            if let best, bestDistance < 30 {
                active = best
            } else if pts.count < 12, let insertAt = pts.firstIndex(where: { $0.x > x }), insertAt > 0,
                      x - pts[insertAt - 1].x > 0.04, pts[insertAt].x - x > 0.04 {
                pts.insert(CurvePoints.Point(x, min(max(y, 0), 1)), at: insertAt)
                active = insertAt
                Haptics.tick()
            } else {
                active = best
            }
        }
        guard let i = active, i < pts.count else { return }
        let isEnd = i == 0 || i == pts.count - 1
        if !isEnd, location.y < -40 || location.y > side + 40 {
            pts.remove(at: i)
            removed = true
            active = nil
            Haptics.tick()
            model.edits[keyPath: channel.keyPath] = CurvePoints(pts)
            return
        }
        var nx = pts[i].x
        if !isEnd {
            let lo = pts[i - 1].x + 0.03, hi = pts[i + 1].x - 0.03
            if lo <= hi { nx = min(max(x, lo), hi) }
        }
        pts[i] = CurvePoints.Point(nx, min(max(y, 0), 1))
        model.edits[keyPath: channel.keyPath] = CurvePoints(pts)
    }
}
