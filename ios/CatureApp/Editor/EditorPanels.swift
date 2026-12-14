import SwiftUI
import CatureCore

// MARK: - Look

struct LookPanel: View {
    @ObservedObject var model: EditorModel
    @State private var family: ProfileFamily

    init(model: EditorModel) {
        _model = ObservedObject(wrappedValue: model)
        let current = model.profile.family
        _family = State(initialValue: ProfileLibrary.profiles(in: current).isEmpty ? .cature : current)
    }

    private var families: [ProfileFamily] {
        ProfileFamily.allCases.filter { !ProfileLibrary.profiles(in: $0).isEmpty }
    }

    private var isCustomProfile: Bool { ProfileLibrary.profile(id: model.profile.id) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChipRow(options: families, title: { $0.title }, selected: family) { family = $0 }
            profileStrip
            Text(model.profile.summary)
                .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            EditSlider(model: model, title: "Intensity", keyPath: \.intensity, range: 0...1, defaultValue: 1, display: EditFormat.percent)
            EditSlider(model: model, title: "Cool – Warm", keyPath: \.padX)
            EditSlider(model: model, title: "Soft – Punchy", keyPath: \.padY)
            PanelSection(title: "Undertone") {
                ChipRow(options: Undertone.allCases, title: { $0.rawValue.capitalized }, selected: model.edits.undertone) { tone in
                    model.change { $0.undertone = tone }
                }
                if model.edits.undertone != .neutral {
                    EditSlider(model: model, title: "Undertone strength", keyPath: \.undertoneAmount, range: 0...1, defaultValue: 0.5,
                               display: EditFormat.percent)
                }
            }
        }
    }

    private var profileStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if isCustomProfile {
                    profileCard(model.profile)
                }
                ForEach(ProfileLibrary.profiles(in: family)) { profile in
                    profileCard(profile)
                }
            }
        }
    }

    private func profileCard(_ profile: FilmProfile) -> some View {
        let selected = profile.id == model.profile.id
        return Button {
            Haptics.tick()
            model.setProfile(profile)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.name)
                    .font(Theme.body(14, weight: .semibold))
                    .foregroundStyle(selected ? Theme.background : Theme.text)
                    .lineLimit(1)
                Text(profile.family.title.uppercased())
                    .font(Theme.label(9))
                    .tracking(0.8)
                    .foregroundStyle(selected ? Theme.background.opacity(0.7) : Theme.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minWidth: 110, minHeight: 56, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? Theme.champagne : Theme.raised))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(profile.name), \(profile.family.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Light

struct LightPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                EditSlider(model: model, title: "Exposure", keyPath: \.exposure, range: -4...4, display: EditFormat.stops)
                EditSlider(model: model, title: "Brightness", keyPath: \.brightness)
                EditSlider(model: model, title: "Contrast", keyPath: \.contrast)
                EditSlider(model: model, title: "Highlights", keyPath: \.highlights)
                EditSlider(model: model, title: "Shadows", keyPath: \.shadows)
                EditSlider(model: model, title: "Whites", keyPath: \.whites)
                EditSlider(model: model, title: "Blacks", keyPath: \.blacks)
            }
            Group {
                EditSlider(model: model, title: "Black point", keyPath: \.blackPoint)
                EditSlider(model: model, title: "Highlight roll-off", keyPath: \.highlightRollOff)
                EditSlider(model: model, title: "Shadow density", keyPath: \.shadowDensity)
                EditSlider(model: model, title: "Dynamic range", keyPath: \.dynamicRange)
                EditSlider(model: model, title: "Midtone contrast", keyPath: \.midtoneContrast)
            }
            PanelSection(title: "Curves") {
                CurveEditor(model: model)
            }
        }
    }
}

// MARK: - Colour

struct ColourPanel: View {
    @ObservedObject var model: EditorModel
    @State private var band: HueBand = .red

    private static let bandColors: [Color] = [
        Color(hex: 0xE5483C), Color(hex: 0xE58A2E), Color(hex: 0xD9C93A), Color(hex: 0x4FB84A),
        Color(hex: 0x35B9B5), Color(hex: 0x3F6FE0), Color(hex: 0x8B52D9), Color(hex: 0xD650B4),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                EditSlider(model: model, title: "Temperature", keyPath: \.temperature, range: -100...100, display: EditFormat.signedWhole)
                EditSlider(model: model, title: "Tint", keyPath: \.tint, range: -100...100, display: EditFormat.signedWhole)
                EditSlider(model: model, title: "Saturation", keyPath: \.saturation)
                EditSlider(model: model, title: "Vibrance", keyPath: \.vibrance)
                EditSlider(model: model, title: "Colour density", keyPath: \.colorDensity)
                EditSlider(model: model, title: "Hue", keyPath: \.hue, range: -180...180, display: { String(format: "%+.0f°", $0) })
            }
            PanelSection(title: "Colour mixer") { mixer }
            PanelSection(title: "Colour grading") {
                GradeWheelPad(model: model, title: "Shadows", keyPath: \.gradeShadows)
                GradeWheelPad(model: model, title: "Midtones", keyPath: \.gradeMidtones)
                GradeWheelPad(model: model, title: "Highlights", keyPath: \.gradeHighlights)
                EditSlider(model: model, title: "Balance", keyPath: \.gradeBalance)
            }
            PanelSection(title: "Skin tones") {
                EditSlider(model: model, title: "Skin hue", keyPath: \.skinHue)
                EditSlider(model: model, title: "Skin saturation", keyPath: \.skinSaturation)
                EditSlider(model: model, title: "Skin lightness", keyPath: \.skinLuminance)
                EditSlider(model: model, title: "Protect skin from colour edits", keyPath: \.skinProtection, range: 0...1, display: EditFormat.percent)
            }
        }
    }

    private var mixer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                ForEach(HueBand.allCases, id: \.rawValue) { b in
                    bandButton(b)
                }
            }
            ParameterSlider(title: "\(band.title) hue", value: model.bandBinding(band, \.hue), range: -1...1, defaultValue: 0,
                            format: EditFormat.signedPercent, onEditingChanged: { model.editingChanged($0) })
                .frame(minHeight: 56)
            ParameterSlider(title: "\(band.title) saturation", value: model.bandBinding(band, \.saturation), range: -1...1, defaultValue: 0,
                            format: EditFormat.signedPercent, onEditingChanged: { model.editingChanged($0) })
                .frame(minHeight: 56)
            ParameterSlider(title: "\(band.title) lightness", value: model.bandBinding(band, \.luminance), range: -1...1, defaultValue: 0,
                            format: EditFormat.signedPercent, onEditingChanged: { model.editingChanged($0) })
                .frame(minHeight: 56)
        }
    }

    private func bandButton(_ b: HueBand) -> some View {
        let selected = b == band
        let adjusted = b.rawValue < model.edits.hsl.count && !model.edits.hsl[b.rawValue].isZero
        return Button {
            Haptics.tick()
            band = b
        } label: {
            ZStack {
                Circle().fill(ColourPanel.bandColors[b.rawValue]).frame(width: 26, height: 26)
                if selected { Circle().stroke(Theme.text, lineWidth: 2).frame(width: 34, height: 34) }
                if adjusted { Circle().fill(Theme.background).frame(width: 7, height: 7) }
            }
            .frame(maxWidth: .infinity, minHeight: Theme.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(b.title)\(adjusted ? ", adjusted" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Effects

struct EffectsPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let fx = model.inherited
        VStack(alignment: .leading, spacing: 6) {
            PanelSection(title: "Grain") {
                ChipRow(options: GrainStyle.allCases, title: { $0.title }, selected: model.edits.grainStyle) { style in
                    model.change { $0.grainStyle = style }
                }
                InheritSlider(model: model, title: "Amount", keyPath: \.grainAmount, range: 0...2, inherited: 1, display: EditFormat.multiplier)
                InheritSlider(model: model, title: "Size", keyPath: \.grainSize, range: 0.25...4, inherited: 1, display: EditFormat.multiplier)
                InheritSlider(model: model, title: "Roughness", keyPath: \.grainRoughness, range: 0...1, inherited: fx.grain.roughness)
                InheritSlider(model: model, title: "Colour", keyPath: \.grainColor, range: 0...1, inherited: fx.grain.chroma)
            }
            PanelSection(title: "Glow") {
                InheritSlider(model: model, title: "Halation", keyPath: \.halationIntensity, range: 0...2, inherited: fx.halation.intensity)
                InheritSlider(model: model, title: "Halation spread", keyPath: \.halationRadius, range: 0.25...4, inherited: 1, display: EditFormat.multiplier)
                InheritSlider(model: model, title: "Halation threshold", keyPath: \.halationThreshold, range: 0.1...8, inherited: fx.halation.threshold,
                              display: EditFormat.plain)
                InheritSlider(model: model, title: "Bloom", keyPath: \.bloom, range: 0...1, inherited: fx.bloom)
                InheritSlider(model: model, title: "Diffusion", keyPath: \.diffusion, range: 0...1, inherited: fx.diffusion)
            }
            PanelSection(title: "Lens") {
                EditSlider(model: model, title: "Soft focus", keyPath: \.softFocus, range: 0...1, display: EditFormat.percent)
                EditSlider(model: model, title: "Lens softness", keyPath: \.lensSoftness, range: 0...1, display: EditFormat.percent)
                InheritSlider(model: model, title: "Sharpness", keyPath: \.sharpness, range: 0...1, inherited: fx.sharpness)
                EditSlider(model: model, title: "Clarity", keyPath: \.clarity)
                EditSlider(model: model, title: "Texture", keyPath: \.texture)
                InheritSlider(model: model, title: "Vignette", keyPath: \.vignette, range: -1...1, inherited: fx.vignette, display: EditFormat.signedPercent)
                EditSlider(model: model, title: "Chromatic aberration", keyPath: \.chromaticAberration, range: 0...1, display: EditFormat.percent)
            }
            PanelSection(title: "Print") {
                EditSlider(model: model, title: "Fade", keyPath: \.fade, range: 0...1, display: EditFormat.percent)
                EditSlider(model: model, title: "Dust", keyPath: \.dust, range: 0...1, display: EditFormat.percent)
                EditSlider(model: model, title: "Scratches", keyPath: \.scratches, range: 0...1, display: EditFormat.percent)
                EditSlider(model: model, title: "Light leak", keyPath: \.lightLeak, range: 0...1, display: EditFormat.percent)
                Text("Date stamp").font(Theme.body(13)).foregroundStyle(Theme.text).padding(.top, 4)
                ChipRow(options: DateStampStyle.allCases, title: { $0.rawValue.capitalized }, selected: model.edits.dateStamp) { style in
                    model.change { $0.dateStamp = style }
                }
            }
            PanelSection(title: "Noise") {
                EditSlider(model: model, title: "Noise reduction", keyPath: \.noiseReduction, range: 0...1, defaultValue: 0.35, display: EditFormat.percent)
                Text("Applied while decoding RAW files; the preview updates when you let go.")
                    .font(Theme.body(12)).foregroundStyle(Theme.secondary)
            }
        }
    }
}
