import SwiftUI
import SwiftData
import CoreLocation
import CatureCore

struct SettingsScreen: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var backend: Backend
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var location = LocationProvider.shared

    var body: some View {
        SheetScaffold(title: "Settings") {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Where photographs go")
                    Card(padding: 6) {
                        toggle("Also save to the camera roll", $settings.saveToPhotosAutomatically,
                               note: settings.saveToPhotosAutomatically
                                   ? "On: every photograph is kept in Silver and a developed copy is added to Photos."
                                   : "Off: photographs live only inside Silver and skip the camera roll.")
                            .accessibilityIdentifier("cameraRollToggle")
                    }

                    Card(padding: 6) {
                        NavigationLink { MacFolderView(link: model.macLink) } label: {
                            linkRow("Mac folder", detail: model.macLink.pairing?.macName ?? "Free up this iPhone")
                        }.buttonStyle(.plain)
                        .accessibilityIdentifier("macFolderLink")
                    }

                    SectionHeader(title: "Dial").padding(.top, 6)
                    Card(padding: 12) { DialStylePicker() }

                    SectionHeader(title: "One-handed use").padding(.top, 6)
                    Card(padding: 6) {
                        VStack(spacing: 0) {
                            handPicker
                            toggle("Volume buttons take the photograph", $settings.volumeButtonsCapture,
                                   note: "Press either volume button while the camera is open. Needs iOS 17.2 or later.")
                            toggle("Haptics", $settings.hapticsEnabled)
                        }
                    }

                    SectionHeader(title: "Viewfinder").padding(.top, 6)
                    Card(padding: 6) {
                        VStack(spacing: 0) {
                            toggle("Show the film look live", $settings.liveLookPreview, note: "Off shows the plain camera feed.")
                            toggle("Histogram", $settings.showHistogram)
                            toggle("Grid", $settings.showGrid)
                            toggle("Level", $settings.showLevel)
                            toggle("Highlight zebras", $settings.showZebras, note: "Stripes over areas about to clip.")
                            toggle("Focus peaking", $settings.showFocusPeaking)
                            toggle("Choose the look for me", Binding(get: { settings.autoLook }, set: { settings.setAutoLookByUser($0) }),
                                   note: "On by default. Silver reads the scene on this iPhone and picks the film. Nothing is uploaded. Choosing a film yourself pauses this until you next open Silver.")
                            toggle("Scene suggestions", $settings.sceneSuggestions, note: "When you choose films yourself, Silver offers a suggestion you can tap. Analysed on this device.")
                        }
                    }

                    SectionHeader(title: "Capture").padding(.top, 6)
                    Card(padding: 6) {
                        VStack(spacing: 0) {
                            pickerRow("Default mode",
                                      selection: Binding(get: { camera.captureMode }, set: { settings.captureMode = $0 }),
                                      options: camera.availableModes) { $0.title }
                            pickerRow("Date stamp", selection: $settings.dateStamp, options: DateStampStyle.allCases) { $0.rawValue.capitalized }
                        }
                    }

                    SectionHeader(title: "Privacy").padding(.top, 6)
                    Card(padding: 6) {
                        VStack(spacing: 0) {
                            toggle("Remember where photographs were taken", Binding(get: { settings.tagLocation }, set: { on in
                                settings.tagLocation = on
                                if on { location.refresh() }
                            }), note: locationNote)
                            NavigationLink { PrivacyView() } label: { linkRow("How Silver handles your photographs") }.buttonStyle(.plain)
                        }
                    }

                    SectionHeader(title: "Export defaults").padding(.top, 6)
                    Card(padding: 6) {
                        VStack(spacing: 0) {
                            pickerRow("Format", selection: $settings.export.format, options: ExportFormat.allCases) { $0.title }
                            pickerRow("Colour space", selection: $settings.export.colorSpace, options: ExportColorSpace.allCases) { $0.title }
                            toggle("Include camera details", $settings.export.includeMetadata)
                            toggle("Include location", $settings.export.includeLocation, note: "Off by default. Shared-album uploads never include location.")
                        }
                    }

                    SectionHeader(title: "Account and sharing").padding(.top, 6)
                    Card(padding: 6) {
                        NavigationLink { AccountView() } label: {
                            linkRow(backend.isSignedIn ? (backend.isDeviceAccount ? "Shared albums on this iPhone" : (backend.userEmail ?? "Signed in")) : "Shared albums", detail: backend.isSignedIn ? "Account" : "Optional")
                        }.buttonStyle(.plain)
                    }

                    SectionHeader(title: "Library").padding(.top, 6)
                    Card(padding: 6) {
                        VStack(spacing: 0) {
                            NavigationLink { StorageView() } label: { linkRow("Storage") }.buttonStyle(.plain)
                            NavigationLink { DiagnosticsView() } label: { linkRow("This iPhone's camera") }.buttonStyle(.plain)
                            NavigationLink { AboutView() } label: { linkRow("About Silver") }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private var locationNote: String {
        switch location.authorization {
        case .denied, .restricted: return "Location access is off for Silver in iOS Settings, so nothing is recorded."
        default: return "Stored only in your library. Removed from exports and shares unless you choose otherwise."
        }
    }

    /// Which thumb the camera is laid out for. Left puts the dial on the left and the library on the right.
    private var handPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hand").font(Theme.body(15)).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                handButton("Left hand", left: true)
                handButton("Right hand", left: false)
            }
            Text(settings.leftHanded
                 ? "The dial opens from the bottom left. The library is on the right."
                 : "The dial opens from the bottom right. The library is on the left.")
                .font(Theme.body(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func handButton(_ title: String, left: Bool) -> some View {
        let selected = settings.leftHanded == left
        return Button {
            Haptics.tap()
            settings.leftHanded = left
        } label: {
            Text(title).font(Theme.body(15, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Theme.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().fill(selected ? Color.white : Theme.frost))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(left ? "handLeft" : "handRight")
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>, note: String? = nil) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.body(15)).foregroundStyle(Theme.text)
                if let note { Text(note).font(Theme.body(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .tint(Theme.amber)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(minHeight: Theme.minTouch)
    }

    private func pickerRow<T: Hashable>(_ title: String, selection: Binding<T>, options: [T], label: @escaping (T) -> String) -> some View {
        HStack {
            Text(title).font(Theme.body(15)).foregroundStyle(Theme.text)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.menu).tint(Theme.champagne)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: Theme.minTouch)
    }

    private func linkRow(_ title: String, detail: String? = nil) -> some View {
        HStack {
            Text(title).font(Theme.body(15)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer()
            if let detail { Text(detail).font(Theme.body(13)).foregroundStyle(Theme.secondary) }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: Theme.minTouch)
        .contentShape(Rectangle())
    }
}

// MARK: - Storage

struct StorageView: View {
    @EnvironmentObject private var darkroom: Darkroom
    @Query private var photos: [PhotoRecord]
    @State private var usage: PhotoStore.Usage?
    @State private var confirmDeleteAll = false
    @State private var typed = ""
    @State private var message: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Card {
                        VStack(spacing: 10) {
                            row("Photographs", "\(photos.count)")
                            row("Originals", usage.map { ByteFormat.string($0.originals) } ?? "…")
                            row("Previews and thumbnails", usage.map { ByteFormat.string($0.renders) } ?? "…")
                            row("Temporary exports", usage.map { ByteFormat.string($0.exports) } ?? "…")
                            row("Free on this iPhone", usage.map { ByteFormat.string($0.free) } ?? "…")
                        }
                    }
                    Text("Originals are your negatives and are never altered. Previews can always be rebuilt from them.")
                        .font(Theme.body(12)).foregroundStyle(Theme.secondary)
                    Button("Rebuild previews") {
                        darkroom.store.clearRenderCache(); ImageCache.shared.clear(); darkroom.rebuildMissingRenders()
                        message = "Previews are being rebuilt."; refresh()
                    }.buttonStyle(SecondaryButtonStyle())
                    Button("Clear temporary exports") { darkroom.store.clearExports(); refresh(); message = "Temporary exports cleared." }
                        .buttonStyle(SecondaryButtonStyle())
                    Button("Delete everything in Silver…") { typed = ""; confirmDeleteAll = true }
                        .buttonStyle(SecondaryButtonStyle(color: Theme.danger))
                }
                .padding(16)
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .toast($message)
        .task { refresh() }
        .alert("Delete every photograph, roll and recipe?", isPresented: $confirmDeleteAll) {
            TextField("Type DELETE", text: $typed).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Delete", role: .destructive) {
                if typed.trimmingCharacters(in: .whitespaces).uppercased() == "DELETE" {
                    darkroom.deleteEverything(); refresh(); message = "Everything was deleted from this iPhone."
                } else { message = "Nothing was deleted." }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Originals are removed from this iPhone and can't be recovered. Photographs already saved to Photos or shared albums are not affected.") }
    }

    private func refresh() {
        let store = darkroom.store
        DispatchQueue.global(qos: .utility).async {
            let u = store.usage()
            DispatchQueue.main.async { usage = u }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(Theme.body(14)).foregroundStyle(Theme.text)
            Spacer()
            Text(value).font(Theme.mono(13)).foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - Diagnostics

/// What this iPhone's cameras can really do, so nothing in the app has to pretend.
struct DiagnosticsView: View {
    @EnvironmentObject private var camera: CameraModel

    var body: some View {
        let caps = camera.engine.capabilities
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Selected camera")
                    Card {
                        VStack(spacing: 10) {
                            row("Lens", camera.engine.activeLens.map { $0.isFront ? "Front" : "\($0.title)×" } ?? "None")
                            row("Bayer RAW", caps.supportsBayerRAW ? "Available" : "Not available")
                            row("Apple ProRAW", caps.supportsProRAW ? "Available" : "Not available")
                            row("RAW bracket (Fusion)", caps.maxBracketedFrames >= 2 ? "Up to \(caps.maxBracketedFrames) frames" : "Not available")
                            row("Manual exposure", caps.supportsManualExposure ? "ISO \(Int(caps.minISO))-\(Int(caps.maxISO))" : "Not available")
                            row("Shutter range", caps.supportsManualExposure ? "\(ExposureMath.shutterLabel(caps.minShutter)) - \(ExposureMath.shutterLabel(caps.maxShutter))" : "-")
                            row("Manual focus", caps.supportsManualFocus ? "Available" : "Not available")
                            row("Manual white balance", caps.supportsManualWhiteBalance ? "Available" : "Not available")
                            row("Flash", caps.hasFlash ? "Available" : "Not available")
                        }
                    }
                    Text("Capabilities are read from the camera that is selected in the viewfinder. Switch lens there to check another one.")
                        .font(Theme.body(12)).foregroundStyle(Theme.secondary)

                    SectionHeader(title: "Rendering engine").padding(.top, 6)
                    Card {
                        VStack(spacing: 10) {
                            row("Engine version", "\(RenderEngine.version)")
                            row("GPU", RenderContext.shared.device?.name ?? "Software")
                            ForEach(Array(Kernels.status.enumerated()), id: \.offset) { _, entry in
                                row(entry.name, entry.loaded ? "Ready" : "Unavailable")
                            }
                        }
                    }
                    if !Kernels.allLoaded {
                        Text("Some effects are unavailable on this device and are skipped. Tone and colour are not affected.")
                            .font(Theme.body(12)).foregroundStyle(Theme.amber)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("This iPhone's camera")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(Theme.body(14)).foregroundStyle(Theme.text)
            Spacer()
            Text(value).font(Theme.mono(12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - About and privacy

struct PrivacyView: View {
    private let points: [(String, String)] = [
        ("On your iPhone", "Photographs, originals, edits, rolls and recipes are stored only in Silver's private storage on this device."),
        ("No account needed", "You can use the camera, the editor and export without ever signing in."),
        ("Sharing is explicit", "A photograph is uploaded only to an album you belong to, and only while you have switched a sharing session on or when you add it yourself."),
        ("Originals stay private", "Shared albums receive a developed JPEG. RAW originals are never uploaded to them."),
        ("Location is optional", "It is recorded only if you turn it on, and is removed from exports and shares unless you choose to include it."),
        ("No tracking", "Silver contains no advertising, analytics or tracking code. Scene suggestions are computed on this device."),
        ("No generated pixels", "Silver never uses generative AI to add, remove or invent image content."),
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                        Card {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.0).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text)
                                Text(p.1).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "camera.aperture").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(Theme.champagne)
                    Text("Silver").font(Theme.title(28)).foregroundStyle(Theme.text)
                    Text("Version \(version) · rendering engine \(RenderEngine.version)").font(Theme.mono(12)).foregroundStyle(Theme.secondary)
                    Card {
                        Text("Film profiles in Silver are original looks. Where a description mentions a film stock or a process, it names an inspiration only: Silver is not affiliated with, endorsed by, or a measured emulation of any film manufacturer's product.")
                            .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    }
                    SectionHeader(title: "Open-source software").padding(.top, 6)
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("supabase-swift (MIT) and its Swift package dependencies").font(Theme.body(13)).foregroundStyle(Theme.text)
                            Text("Full notices are in LICENSES.md in the project repository.").font(Theme.body(12)).foregroundStyle(Theme.secondary)
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
