import SwiftUI
import CatureCore

/// Manual exposure, focus and white balance. Each row has an Auto switch; the sliders are
/// logarithmic where the quantity is (ISO, shutter).
struct ManualControlsPanel: View {
    @EnvironmentObject private var camera: CameraModel
    @State private var iso: Double = 100
    @State private var shutter: Double = 1.0 / 125
    @State private var focus: Double = 0.5
    @State private var kelvin: Double = 5500

    private var engine: CameraEngine { camera.engine }
    private var caps: CameraCapabilities { engine.capabilities }

    var body: some View {
        VStack(spacing: 6) {
            row("EV", value: String(format: "%+.1f", camera.exposureBias), auto: nil) {
                Slider(value: $camera.exposureBias, in: max(-4, caps.minExposureBias)...min(4, caps.maxExposureBias), step: 0.1)
                    .disabled(engine.isManualExposure)
            }
            if caps.supportsManualExposure {
                row("ISO", value: "\(Int(iso.rounded()))", auto: autoBinding(engine.isManualExposure, on: applyExposure, off: engine.setAutoExposure)) {
                    Slider(value: logBinding($iso, caps.minISO, caps.maxISO)) { _ in applyExposure() }
                }
                row("S", value: ExposureMath.shutterLabel(shutter), auto: nil) {
                    Slider(value: logBinding($shutter, caps.minShutter, caps.maxShutter)) { _ in applyExposure() }
                }
            }
            if caps.supportsManualFocus {
                row("MF", value: focus >= 0.99 ? "∞" : String(format: "%.2f", focus),
                    auto: autoBinding(engine.isManualFocus, on: { engine.setManualFocus(lensPosition: focus) }, off: engine.setAutoFocus)) {
                    Slider(value: $focus, in: 0...1) { _ in engine.setManualFocus(lensPosition: focus) }
                }
            }
            if caps.supportsManualWhiteBalance {
                row("WB", value: ExposureMath.kelvinLabel(kelvin),
                    auto: autoBinding(engine.isManualWhiteBalance, on: { engine.setWhiteBalance(kelvin: kelvin) }, off: engine.setAutoWhiteBalance)) {
                    Slider(value: $kelvin, in: 2500...9000, step: 50) { _ in engine.setWhiteBalance(kelvin: kelvin) }
                }
            }
            HStack {
                Chip(title: engine.isExposureLocked ? "AE locked" : "Lock exposure", selected: engine.isExposureLocked) { engine.toggleExposureLock() }
                Spacer()
                Chip(title: "Reset", selected: false) {
                    camera.exposureBias = 0
                    engine.setAutoExposure(); engine.setAutoFocus(); engine.setAutoWhiteBalance()
                }
            }
        }
        .tint(Theme.champagne)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
        .padding(.horizontal, 10)
        .onAppear(perform: syncFromDevice)
        .onChange(of: iso) { _, _ in if engine.isManualExposure { applyExposure() } }
        .onChange(of: shutter) { _, _ in if engine.isManualExposure { applyExposure() } }
        .onChange(of: focus) { _, v in if engine.isManualFocus { engine.setManualFocus(lensPosition: v) } }
        .onChange(of: kelvin) { _, v in if engine.isManualWhiteBalance { engine.setWhiteBalance(kelvin: v) } }
    }

    private func syncFromDevice() {
        let r = engine.readout
        if r.iso > 0 { iso = min(max(r.iso, caps.minISO), caps.maxISO) }
        if r.shutterSeconds > 0 { shutter = min(max(r.shutterSeconds, caps.minShutter), caps.maxShutter) }
        if r.kelvin > 0 { kelvin = min(max(r.kelvin, 2500), 9000) }
        focus = r.lensPosition
    }

    private func applyExposure() { engine.setManualExposure(iso: iso, shutterSeconds: shutter) }

    /// "Auto" toggle: on = automatic. Turning it off adopts the current slider values.
    private func autoBinding(_ isManual: Bool, on manual: @escaping () -> Void, off auto: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: { !isManual }, set: { wantsAuto in
            if wantsAuto { auto() } else { syncFromDevice(); manual() }
        })
    }

    private func logBinding(_ value: Binding<Double>, _ lo: Double, _ hi: Double) -> Binding<Double> {
        Binding(get: { ExposureMath.logPosition(value.wrappedValue, min: lo, max: hi) },
                set: { value.wrappedValue = ExposureMath.logValue($0, min: lo, max: hi) })
    }

    private func row<S: View>(_ label: String, value: String, auto: Binding<Bool>?, @ViewBuilder slider: () -> S) -> some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.label(11)).foregroundStyle(Theme.secondary).frame(width: 26, alignment: .leading)
            slider().frame(minHeight: 30)
            Text(value).font(Theme.mono(12)).foregroundStyle(Theme.text).frame(width: 58, alignment: .trailing)
            if let auto {
                Button { Haptics.tick(); auto.wrappedValue.toggle() } label: {
                    Text("A").font(Theme.mono(12, weight: .bold))
                        .foregroundStyle(auto.wrappedValue ? Theme.background : Theme.text)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(auto.wrappedValue ? Theme.champagne : Theme.raised))
                        .frame(width: Theme.minTouch, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label) automatic")
                .accessibilityAddTraits(auto.wrappedValue ? .isSelected : [])
            } else {
                Color.clear.frame(width: Theme.minTouch, height: 1)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
