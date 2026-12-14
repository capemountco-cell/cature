import SwiftUI
import CatureCore

/// Aspect presets offered in the Crop tab.
private struct AspectPreset: Hashable {
    let title: String
    /// nil = freeform; 0 = the frame's own ratio.
    let ratio: Double?
}

struct CropPanel: View {
    @ObservedObject var model: EditorModel

    private let presets: [AspectPreset] = [
        AspectPreset(title: "Free", ratio: nil), AspectPreset(title: "Original", ratio: 0), AspectPreset(title: "1:1", ratio: 1),
        AspectPreset(title: "4:5", ratio: 0.8), AspectPreset(title: "5:4", ratio: 1.25), AspectPreset(title: "3:2", ratio: 1.5),
        AspectPreset(title: "2:3", ratio: 2.0 / 3.0), AspectPreset(title: "16:9", ratio: 16.0 / 9.0), AspectPreset(title: "9:16", ratio: 9.0 / 16.0),
    ]

    private var canvasRatio: Double {
        let s = model.cropCanvas
        return s.height > 0 ? Double(s.width / s.height) : 1
    }

    private var selectedPreset: AspectPreset {
        guard let a = model.edits.crop.aspect else { return presets[0] }
        if let match = presets.first(where: { ($0.ratio ?? -1) > 0 && abs(($0.ratio ?? 0) - a) < 0.01 }) { return match }
        return presets[1]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipRow(options: presets, title: { $0.title }, selected: selectedPreset) { preset in
                setAspect(preset)
            }
            HStack(spacing: 8) {
                toolButton("rotate.right", "Rotate") { rotate() }
                toolButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip horizontally") { flip(horizontal: true) }
                toolButton("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip vertically") { flip(horizontal: false) }
                toolButton("arrow.counterclockwise", "Reset crop") { model.change { $0.crop = .identity } }
            }
            ParameterSlider(title: "Straighten", value: model.cropBinding(\.straighten), range: -45...45, defaultValue: 0,
                            format: EditFormat.degrees, onEditingChanged: { model.editingChanged($0) })
                .frame(minHeight: 56)
            ParameterSlider(title: "Vertical perspective", value: model.cropBinding(\.perspectiveV), range: -1...1, defaultValue: 0,
                            format: EditFormat.signedPercent, onEditingChanged: { model.editingChanged($0) })
                .frame(minHeight: 56)
            ParameterSlider(title: "Horizontal perspective", value: model.cropBinding(\.perspectiveH), range: -1...1, defaultValue: 0,
                            format: EditFormat.signedPercent, onEditingChanged: { model.editingChanged($0) })
                .frame(minHeight: 56)
        }
    }

    private func toolButton(_ systemName: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(Theme.raised))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func setAspect(_ preset: AspectPreset) {
        let canvas = canvasRatio
        model.change { e in
            guard let raw = preset.ratio else { e.crop.aspect = nil; return }
            let ratio = raw > 0 ? raw : canvas
            e.crop.aspect = ratio
            // Largest centred rectangle with that pixel ratio inside the frame.
            let k = canvas / ratio          // normalised height for a normalised width of 1
            var w = 1.0, h = k
            if h > 1 { h = 1; w = 1 / k }
            e.crop.width = w; e.crop.height = h
            e.crop.x = (1 - w) / 2; e.crop.y = (1 - h) / 2
        }
    }

    private func rotate() {
        model.change { e in
            e.crop.quarterTurns = (e.crop.quarterTurns + 1) % 4
            // The frame changes shape, so start again from the whole picture.
            e.crop.x = 0; e.crop.y = 0; e.crop.width = 1; e.crop.height = 1
            e.crop.aspect = nil
        }
    }

    /// Flips as seen on screen. The engine flips before it rotates, so the axes swap on odd quarter turns.
    private func flip(horizontal: Bool) {
        model.change { e in
            let odd = e.crop.quarterTurns % 2 != 0
            if horizontal != odd { e.crop.flipHorizontal.toggle() } else { e.crop.flipVertical.toggle() }
            if horizontal { e.crop.x = 1 - e.crop.x - e.crop.width } else { e.crop.y = 1 - e.crop.y - e.crop.height }
        }
    }
}

/// Crop rectangle drawn over the uncropped frame. Drag inside to move, drag a corner to resize.
struct CropOverlay: View {
    @ObservedObject var model: EditorModel
    /// On-screen size of the frame the overlay covers.
    let size: CGSize

    private enum Mode { case move, topLeft, topRight, bottomLeft, bottomRight }
    @State private var mode: Mode?
    @State private var start: CropParameters?

    private let minimum = 0.08

    private var rect: CGRect {
        let c = model.edits.crop
        return CGRect(x: CGFloat(c.x) * size.width, y: CGFloat(c.y) * size.height,
                      width: CGFloat(c.width) * size.width, height: CGFloat(c.height) * size.height)
    }

    var body: some View {
        let r = rect
        ZStack(alignment: .topLeading) {
            Path { p in
                p.addRect(CGRect(origin: .zero, size: size))
                p.addRect(r)
            }
            .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
            Path { p in
                for i in 1..<3 {
                    let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }
            .stroke(Theme.text.opacity(0.35), lineWidth: 0.5)
            Path { p in p.addRect(r) }.stroke(Theme.text, lineWidth: 1.5)
            ForEach(0..<4, id: \.self) { i in
                Circle()
                    .fill(Theme.amber)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                    .position(x: i % 2 == 0 ? r.minX : r.maxX, y: i < 2 ? r.minY : r.maxY)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in drag(value) }
                .onEnded { _ in
                    if start != nil { model.editingChanged(false) }
                    start = nil; mode = nil
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Crop frame")
        .accessibilityValue("\(Int(model.edits.crop.width * 100)) percent wide, \(Int(model.edits.crop.height * 100)) percent tall")
        .accessibilityAdjustableAction { direction in
            model.change { e in
                let delta = direction == .increment ? 0.05 : -0.05
                let ratio = e.crop.height / max(0.05, e.crop.width)
                let w = min(1, max(0.1, e.crop.width + delta))
                let h = min(1, max(0.1, e.crop.height + delta * ratio))
                e.crop.x = max(0, min(1 - w, e.crop.x - (w - e.crop.width) / 2))
                e.crop.y = max(0, min(1 - h, e.crop.y - (h - e.crop.height) / 2))
                e.crop.width = w; e.crop.height = h
            }
        }
    }

    private func drag(_ value: DragGesture.Value) {
        guard size.width > 1, size.height > 1 else { return }
        if start == nil {
            let r = rect
            let p = value.startLocation
            let reach: CGFloat = 34
            func near(_ c: CGPoint) -> Bool { abs(p.x - c.x) < reach && abs(p.y - c.y) < reach }
            if near(CGPoint(x: r.minX, y: r.minY)) { mode = .topLeft }
            else if near(CGPoint(x: r.maxX, y: r.minY)) { mode = .topRight }
            else if near(CGPoint(x: r.minX, y: r.maxY)) { mode = .bottomLeft }
            else if near(CGPoint(x: r.maxX, y: r.maxY)) { mode = .bottomRight }
            else if r.contains(p) { mode = .move }
            else { mode = nil }
            guard mode != nil else { return }
            start = model.edits.crop
            model.editingChanged(true)
        }
        guard let current = mode, let s = start else { return }
        let dx = Double(value.translation.width / size.width), dy = Double(value.translation.height / size.height)
        var c = model.edits.crop

        if current == .move {
            c.x = min(max(s.x + dx, 0), 1 - s.width)
            c.y = min(max(s.y + dy, 0), 1 - s.height)
            model.edits.crop = c
            return
        }

        var left = s.x, top = s.y, right = s.x + s.width, bottom = s.y + s.height
        let movesLeft = current == .topLeft || current == .bottomLeft
        let movesTop = current == .topLeft || current == .topRight
        if movesLeft { left = min(max(left + dx, 0), right - minimum) } else { right = max(min(right + dx, 1), left + minimum) }
        if movesTop { top = min(max(top + dy, 0), bottom - minimum) } else { bottom = max(min(bottom + dy, 1), top + minimum) }

        if let aspect = s.aspect, aspect > 0 {
            // Keep the pixel ratio: normalised height = width * k.
            let k = Double(size.width / size.height) / aspect
            var w = right - left
            var h = w * k
            let room = movesTop ? bottom : 1 - top
            if h > room { h = room; w = h / k }
            if movesLeft { left = right - w } else { right = left + w }
            if movesTop { top = bottom - h } else { bottom = top + h }
        }
        c.x = left; c.y = top; c.width = right - left; c.height = bottom - top
        model.edits.crop = c.sanitized
    }
}
