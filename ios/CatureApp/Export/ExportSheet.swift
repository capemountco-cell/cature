import SwiftUI
import CatureCore

/// Export options and actions for one or more photographs.
struct ExportSheet: View {
    let photos: [PhotoRecord]
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var darkroom: Darkroom
    @Environment(\.dismiss) private var dismiss

    @State private var isWorking = false
    @State private var progress = 0
    @State private var message: String?
    @State private var messageIsError = false
    @State private var share: ShareItems?

    init(photos: [PhotoRecord]) { self.photos = photos }

    var body: some View {
        SheetScaffold(title: photos.count == 1 ? "Export" : "Export \(photos.count) photographs") {
            ScrollView {
                VStack(spacing: 18) {
                    formatSection
                    if settings.export.format.includesRendered { renderSection }
                    metadataSection
                    statusSection
                }
                .padding(16)
            }
            .safeAreaInset(edge: .bottom) { actions }
        }
        .interactiveDismissDisabled(isWorking)
        .sheet(item: $share) { items in
            ShareSheet(items: items.urls)
        }
    }

    // MARK: Sections

    private var formatSection: some View {
        VStack(spacing: 10) {
            SectionHeader(title: "Format")
            Card {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ExportFormat.allCases, id: \.self) { format in
                        optionRow(title: format.title, selected: settings.export.format == format) {
                            settings.export.format = format
                        }
                    }
                    if settings.export.format.includesOriginal {
                        Text("Original files are copied exactly as captured, including any metadata they already contain.")
                            .font(Theme.body(12)).foregroundStyle(Theme.secondary).padding(.top, 4)
                    }
                }
            }
        }
    }

    private var renderSection: some View {
        VStack(spacing: 10) {
            SectionHeader(title: "Developed image")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Size").font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ExportSize.presets, id: \.self) { size in
                                Chip(title: size.title, selected: settings.export.size == size) { settings.export.size = size }
                            }
                        }
                    }
                    if let estimate = estimatedDimensions {
                        Text(estimate).font(Theme.mono(12)).foregroundStyle(Theme.secondary)
                    }
                    Divider().overlay(Theme.divider)
                    Text("Colour space").font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    HStack(spacing: 8) {
                        ForEach(ExportColorSpace.allCases, id: \.self) { space in
                            Chip(title: space.title, selected: settings.export.colorSpace == space) { settings.export.colorSpace = space }
                        }
                    }
                    if settings.export.format == .tiff {
                        Toggle("16-bit TIFF", isOn: $settings.export.deepColor)
                            .font(Theme.body(14)).foregroundStyle(Theme.text).tint(Theme.amber)
                            .frame(minHeight: Theme.minTouch)
                    } else {
                        ParameterSlider(title: "Quality", value: $settings.export.quality, range: 0.5...1, defaultValue: 0.92,
                                        format: { String(format: "%.0f%%", $0 * 100) })
                    }
                }
            }
        }
    }

    private var metadataSection: some View {
        VStack(spacing: 10) {
            SectionHeader(title: "Privacy")
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Include camera details", isOn: $settings.export.includeMetadata)
                        .frame(minHeight: Theme.minTouch)
                    Toggle("Include location", isOn: $settings.export.includeLocation)
                        .frame(minHeight: Theme.minTouch)
                        .disabled(!settings.export.includeMetadata)
                    Text(locationNote).font(Theme.body(12)).foregroundStyle(Theme.secondary)
                }
                .font(Theme.body(14)).foregroundStyle(Theme.text).tint(Theme.amber)
            }
        }
    }

    @ViewBuilder private var statusSection: some View {
        if isWorking {
            HStack(spacing: 10) {
                ProgressView().tint(Theme.champagne)
                Text("Developing \(min(progress + 1, photos.count)) of \(photos.count)…")
                    .font(Theme.body(14)).foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else if let message {
            Text(message)
                .font(Theme.body(14))
                .foregroundStyle(messageIsError ? Theme.danger : Theme.champagne)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button { run(saveToPhotos: true) } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
                .buttonStyle(ThumbPillButtonStyle(primary: true))
            HStack(spacing: 10) {
                Button { dismiss() } label: { Text("Close") }
                    .buttonStyle(ThumbPillButtonStyle(primary: false))
                Button { run(saveToPhotos: false) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(ThumbPillButtonStyle(primary: false))
            }
        }
        .disabled(isWorking || photos.isEmpty)
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
        .background(Theme.background)
    }

    private func optionRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tick(); action() }) {
            HStack {
                Text(title).font(Theme.body(15)).foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Theme.amber : Theme.secondary)
            }
            .frame(minHeight: Theme.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var locationNote: String {
        if !settings.export.includeMetadata { return "No camera details or location are written to developed files." }
        if settings.export.includeLocation {
            let tagged = photos.filter { $0.latitude != nil && $0.longitude != nil }.count
            return tagged == 0 ? "None of these photographs has a saved location." : "\(tagged) of \(photos.count) will include where it was taken."
        }
        return "Location is removed from developed files."
    }

    private var estimatedDimensions: String? {
        guard let first = photos.first, first.width > 0, first.height > 0 else { return nil }
        let s = settings.export.size.scale(forLongEdge: Double(max(first.width, first.height)))
        let w = Int((Double(first.width) * s).rounded()), h = Int((Double(first.height) * s).rounded())
        let mp = Double(w * h) / 1_000_000
        let prefix = photos.count > 1 ? "First photograph: " : ""
        return "\(prefix)\(w) × \(h) px (\(String(format: "%.1f", mp)) MP)"
    }

    // MARK: Export

    private func run(saveToPhotos: Bool) {
        guard !isWorking else { return }
        let jobs = photos.map { ExportService.makeJob(for: $0, darkroom: darkroom) }
        let options = settings.export
        let firstSequence = settings.exportSequence + 1
        let store = darkroom.store
        isWorking = true; progress = 0; message = nil; messageIsError = false
        Task { @MainActor in
            var exported: [ExportedPhoto] = []
            var failure: String?
            for (i, job) in jobs.enumerated() {
                progress = i
                do {
                    exported.append(try await ExportService.export(job, settings: options, sequence: firstSequence + i, store: store))
                } catch {
                    failure = error.localizedDescription
                    break
                }
            }
            settings.exportSequence = firstSequence + max(0, exported.count - 1)
            if let failure, exported.isEmpty {
                finish(failure, error: true); return
            }
            if saveToPhotos {
                do {
                    try await ExportService.saveToPhotos(exported)
                    let n = exported.count
                    Haptics.success()
                    finish(failure ?? (n == 1 ? "Saved to Photos." : "Saved \(n) photographs to Photos."), error: failure != nil)
                } catch {
                    finish(error.localizedDescription, error: true)
                }
            } else {
                finish(failure, error: failure != nil)
                share = ShareItems(urls: exported.flatMap { $0.all })
            }
        }
    }

    private func finish(_ text: String?, error: Bool) {
        isWorking = false
        message = text
        messageIsError = error
        if error { Haptics.warning() }
    }
}
