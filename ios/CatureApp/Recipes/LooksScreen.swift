import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import CatureCore

/// Film profiles and recipes: browse, favourite, load into the camera, share and import.
struct LooksScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var darkroom: Darkroom
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \RecipeRecord.updatedAt, order: .reverse) private var saved: [RecipeRecord]
    @Query(sort: \PhotoRecord.capturedAt, order: .reverse) private var photos: [PhotoRecord]
    @State private var tab = 0
    @State private var family: ProfileFamily = .cature
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var showPaste = false
    @State private var pasted = ""
    @State private var message: String?

    var body: some View {
        SheetScaffold(title: "Looks") {
            VStack(spacing: 0) {
                Picker("Section", selection: $tab) {
                    Text("Films").tag(0)
                    Text("Recipes").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.vertical, 10)
                if camera.isLookLocked {
                    Label("A film roll is loaded, so the camera's look is locked until you rewind it.", systemImage: "lock")
                        .font(Theme.body(12)).foregroundStyle(Theme.amber).padding(.horizontal, 16).padding(.bottom, 8)
                }
                if tab == 0 { films } else { recipes }
            }
        }
        .toast($message)
        .onAppear { LookSamples.shared.prepare(photo: photos.first { $0.isDeveloped() }, darkroom: darkroom) }
        .sheet(isPresented: $showScanner) {
            QRScannerView { text in
                showScanner = false
                importText(text)
            }
        }
        .alert("Paste a recipe link", isPresented: $showPaste) {
            TextField("cature://recipe?…", text: $pasted).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Import") { importText(pasted); pasted = "" }
            Button("Cancel", role: .cancel) { pasted = "" }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.json, .data]) { result in
            if case .success(let url) = result { dismissThen { app.open(url) } }
        }
    }

    private func dismissThen(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: action)
    }

    private func importText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == RecipeCodec.linkScheme, url.host?.lowercased() == RecipeCodec.linkHost else {
            message = "That isn't a Silver recipe link."
            return
        }
        if RecipeShareLink.code(from: url) != nil {
            // A short server link: fetched by the app model, which then offers the import.
            dismissThen { app.open(url) }
            return
        }
        do {
            let recipe = try RecipeCodec.recipe(from: url)
            dismissThen { app.incomingRecipe = recipe }
        } catch { message = error.localizedDescription }
    }

    // MARK: Films

    private var films: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([ProfileFamily.cature, .colorNegative, .cinema, .monochrome], id: \.self) { f in
                        Chip(title: f.title, selected: family == f) { family = f }
                    }
                }
                .padding(.horizontal, 16)
            }
            ScrollView {
                LazyVStack(spacing: 10) {
                    autoCard
                    ForEach(ProfileLibrary.profiles(in: family)) { profile in
                        FilmRow(profile: profile,
                                selected: camera.recipeName == nil && camera.profile.id == profile.id,
                                favourite: settings.favoriteProfileIDs.contains(profile.id),
                                onSelect: { use(profile) },
                                onFavourite: { settings.toggleFavorite(profileID: profile.id) })
                    }
                }
                .padding(16)
            }
        }
    }

    /// Lets Cature choose the film. Picking any film below pauses it until Silver is next opened.
    private var autoCard: some View {
        Card {
            Toggle(isOn: Binding(get: { camera.isAutoLookActive },
                                 set: { on in if on { camera.enableAutoLook() } else { settings.setAutoLookByUser(false) } })) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.amber)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Choose the look for me").font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(camera.isAutoLookActive
                             ? "\(camera.scene.title) scene: using \(camera.profile.name)."
                             : "Silver reads the scene on this iPhone and picks the film. Nothing is uploaded.")
                            .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    }
                }
            }
            .tint(Theme.amber)
            .disabled(camera.isLookLocked)
            .frame(minHeight: Theme.minTouch)
        }
        .accessibilityIdentifier("autoLookToggle")
    }

    private func use(_ profile: FilmProfile) {
        guard !camera.isLookLocked else { message = "Rewind the loaded roll to change film."; return }
        camera.select(profile: profile)
        dismiss()
    }

    // MARK: Recipes

    private var recipes: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Chip(title: "Scan QR", selected: false) { showScanner = true }
                    Chip(title: "Paste link", selected: false) { showPaste = true }
                    Chip(title: "Open file", selected: false) { showFileImporter = true }
                }
                if !saved.isEmpty {
                    SectionHeader(title: "My recipes").padding(.top, 6)
                    ForEach(saved) { record in
                        if let recipe = record.recipe {
                            NavigationLink { RecipeDetailView(recipe: recipe, record: record) } label: { RecipeRow(recipe: recipe) }
                                .buttonStyle(.plain)
                        }
                    }
                } else {
                    Text("Recipes you save in the editor or import from friends appear here.")
                        .font(Theme.body(13)).foregroundStyle(Theme.secondary).padding(.vertical, 6)
                }
                SectionHeader(title: "From Silver").padding(.top, 10)
                ForEach(RecipeLibrary.bundled) { recipe in
                    NavigationLink { RecipeDetailView(recipe: recipe, record: nil) } label: { RecipeRow(recipe: recipe) }
                        .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }
}

private struct FilmRow: View {
    let profile: FilmProfile
    let selected: Bool
    let favourite: Bool
    let onSelect: () -> Void
    let onFavourite: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: { Haptics.tick(); onSelect() }) {
                HStack(spacing: 12) {
                    LookSwatch(key: profile.id, profile: profile).frame(width: 84, height: 63)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                            if selected { Badge(text: "In camera", color: Theme.amber) }
                        }
                        Text(profile.summary).font(Theme.body(12)).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        if let inspiration = profile.inspiration, !inspiration.isEmpty {
                            Text(inspiration).font(Theme.body(11)).foregroundStyle(Theme.champagne.opacity(0.8)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(profile.name). \(profile.summary)")
            .accessibilityHint("Loads this film into the camera")
            IconButton(systemName: favourite ? "star.fill" : "star", label: favourite ? "Remove from favourites" : "Add to favourites",
                       tint: favourite ? Theme.champagne : Theme.secondary, action: onFavourite)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).stroke(selected ? Theme.champagne : .clear, lineWidth: 1))
    }
}

struct RecipeRow: View {
    let recipe: Recipe

    var body: some View {
        let profile = recipe.resolvedProfile
        HStack(spacing: 12) {
            LookSwatch(key: "recipe-\(recipe.id.uuidString)-\(recipe.updatedAt.timeIntervalSince1970)", profile: profile, edits: recipe.edits)
                .frame(width: 84, height: 63)
            VStack(alignment: .leading, spacing: 3) {
                Text(recipe.name).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                Text(profile.name).font(Theme.body(12)).foregroundStyle(Theme.champagne)
                if !recipe.notes.isEmpty {
                    Text(recipe.notes).font(Theme.body(12)).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension Recipe {
    /// The film a recipe is built on: its embedded custom profile, a bundled one, or the default.
    var resolvedProfile: FilmProfile {
        embeddedProfile ?? ProfileLibrary.profile(id: baseProfileID) ?? ProfileLibrary.defaultProfile
    }

    /// Human-readable list of what the recipe changes, for the detail screen.
    var adjustmentSummary: [(String, String)] {
        let e = edits, d = EditParameters()
        var out: [(String, String)] = []
        func add(_ name: String, _ v: Double, _ base: Double, _ format: String = "%+.2f") {
            if abs(v - base) > 1e-6 { out.append((name, String(format: format, v))) }
        }
        add("Intensity", e.intensity, d.intensity, "%.2f")
        if e.undertone != .neutral { out.append(("Undertone", "\(e.undertone.rawValue.capitalized) \(String(format: "%.2f", e.undertoneAmount))")) }
        add("Exposure", e.exposure, d.exposure, "%+.2f EV"); add("Brightness", e.brightness, d.brightness); add("Contrast", e.contrast, d.contrast)
        add("Highlights", e.highlights, d.highlights); add("Shadows", e.shadows, d.shadows)
        add("Whites", e.whites, d.whites); add("Blacks", e.blacks, d.blacks); add("Black point", e.blackPoint, d.blackPoint)
        add("Highlight roll-off", e.highlightRollOff, d.highlightRollOff); add("Shadow density", e.shadowDensity, d.shadowDensity)
        add("Dynamic range", e.dynamicRange, d.dynamicRange); add("Midtone contrast", e.midtoneContrast, d.midtoneContrast)
        add("Temperature", e.temperature, d.temperature, "%+.0f"); add("Tint", e.tint, d.tint, "%+.0f")
        add("Saturation", e.saturation, d.saturation); add("Vibrance", e.vibrance, d.vibrance)
        add("Colour density", e.colorDensity, d.colorDensity); add("Hue", e.hue, d.hue, "%+.0f°")
        add("Skin protection", e.skinProtection, d.skinProtection)
        if e.grainStyle != .profile { out.append(("Grain", e.grainStyle.title)) }
        if let v = e.grainAmount { out.append(("Grain amount", String(format: "%.2f", v))) }
        if let v = e.halationIntensity { out.append(("Halation", String(format: "%.2f", v))) }
        if let v = e.bloom { out.append(("Bloom", String(format: "%.2f", v))) }
        if let v = e.diffusion { out.append(("Diffusion", String(format: "%.2f", v))) }
        if let v = e.vignette { out.append(("Vignette", String(format: "%+.2f", v))) }
        if let v = e.sharpness { out.append(("Sharpness", String(format: "%.2f", v))) }
        add("Soft focus", e.softFocus, d.softFocus); add("Lens softness", e.lensSoftness, d.lensSoftness)
        add("Clarity", e.clarity, d.clarity); add("Texture", e.texture, d.texture); add("Fade", e.fade, d.fade)
        add("Dust", e.dust, d.dust); add("Scratches", e.scratches, d.scratches); add("Light leak", e.lightLeak, d.lightLeak)
        if e.dateStamp != .off { out.append(("Date stamp", e.dateStamp.rawValue.capitalized)) }
        if e.curveLuma != d.curveLuma || e.curveRed != d.curveRed || e.curveGreen != d.curveGreen || e.curveBlue != d.curveBlue { out.append(("Curves", "Custom")) }
        if e.hsl != d.hsl { out.append(("HSL", "Custom")) }
        if e.gradeShadows != d.gradeShadows || e.gradeMidtones != d.gradeMidtones || e.gradeHighlights != d.gradeHighlights { out.append(("Colour grade", "Custom")) }
        return out
    }
}
