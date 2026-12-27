import SwiftUI
import CatureCore

/// Save and Send for one or more photographs, with every other option behind Advanced.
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

    /// Simple by default: Save and Send with the best settings. Advanced opens everything else.
    @AppStorage("exportAdvancedOpen") private var advanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if advanced {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        chipRow("Save as", ExportFormat.allCases, selected: settings.export.format,
                                note: settings.export.format == .rawPlusRendered ? "Kept as one photo in Photos. Photographs without RAW save as HEIC." : nil) {
                            settings.export.format = $0
                        }
                        chipRow("Send as", ExportSettings.sendFormats, selected: settings.export.sendFormat, note: nil) {
                            settings.export.sendFormat = $0
                        }
                        developedRows
                        privacyRows
                    }
                }
                .scrollIndicators(.hidden)
            }
            statusSection
            actions
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents(advanced ? [.large] : [.height(simpleHeight)])
        .presentationDragIndicator(.visible)
        .animation(.spring(response: 0.32, dampingFraction: 0.88), value: advanced)
        .interactiveDismissDisabled(isWorking)
        .sheet(item: $share) { items in
            ShareSheet(items: items.urls)
        }
    }

    private var simpleHeight: CGFloat { (message != nil || isWorking) ? 360 : 320 }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Text(photos.count == 1 ? "1 photograph" : "\(photos.count) photographs")
                .font(Theme.body(20, weight: .semibold)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Text(summary).font(Theme.body(14)).foregroundStyle(Theme.secondary).lineLimit(1)
        }
    }

    private var summary: String {
        advanced ? "Advanced" : "\(settings.export.size.title) · \(settings.export.colorSpace.title)"
    }

    private func label(_ format: ExportFormat) -> String {
        format == .originalRAW ? "RAW only" : format.title
    }

    // MARK: Advanced

    private func chipRow(_ title: String, _ formats: [ExportFormat], selected: ExportFormat, note: String?,
                         pick: @escaping (ExportFormat) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(Theme.body(12, weight: .semibold)).foregroundStyle(Theme.secondary)
                .accessibilityAddTraits(.isHeader)
            FlowChips(items: formats.map { format in (label(format), format == selected, { pick(format) }) })
            if let note { Text(note).font(Theme.body(12)).foregroundStyle(Theme.secondary) }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider().overlay(Theme.divider) }
    }

    @ViewBuilder private var developedRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SIZE").font(Theme.body(12, weight: .semibold)).foregroundStyle(Theme.secondary).accessibilityAddTraits(.isHeader)
            FlowChips(items: ExportSize.presets.map { size in (size.title, settings.export.size == size, { settings.export.size = size }) })
            if let estimate = estimatedDimensions { Text(estimate).font(Theme.mono(12)).foregroundStyle(Theme.secondary) }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider().overlay(Theme.divider) }
        VStack(alignment: .leading, spacing: 8) {
            Text("COLOUR").font(Theme.body(12, weight: .semibold)).foregroundStyle(Theme.secondary).accessibilityAddTraits(.isHeader)
            FlowChips(items: ExportColorSpace.allCases.map { space in (space.title, settings.export.colorSpace == space, { settings.export.colorSpace = space }) })
            if settings.export.format == .tiff {
                Toggle("16-bit TIFF", isOn: $settings.export.deepColor)
                    .font(Theme.body(15)).foregroundStyle(Theme.text).tint(Theme.amber).frame(minHeight: Theme.minTouch)
            } else {
                ParameterSlider(title: "Quality", value: $settings.export.quality, range: 0.5...1, defaultValue: 0.92,
                                format: { String(format: "%.0f%%", $0 * 100) })
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider().overlay(Theme.divider) }
    }

    private var privacyRows: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Camera details", isOn: $settings.export.includeMetadata).frame(minHeight: Theme.minTouch)
            Toggle("Location", isOn: $settings.export.includeLocation).frame(minHeight: Theme.minTouch)
                .disabled(!settings.export.includeMetadata)
            Text(locationNote).font(Theme.body(12)).foregroundStyle(Theme.secondary)
        }
        .font(Theme.body(15)).foregroundStyle(Theme.text).tint(Theme.amber)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider().overlay(Theme.divider) }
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

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        if advanced {
            HStack(spacing: 12) {
                Button { run(saveToPhotos: true) } label: { Label("Save", systemImage: "square.and.arrow.down") }
                    .buttonStyle(ThumbPillButtonStyle(primary: true))
                    .accessibilityIdentifier("exportSave")
                Button { run(saveToPhotos: false) } label: { Label("Send", systemImage: "square.and.arrow.up") }
                    .buttonStyle(ThumbPillButtonStyle(primary: false))
                    .accessibilityIdentifier("exportSend")
                Button { Haptics.tap(); advanced = false } label: {
                    Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 56, height: 56).background(Circle().fill(Theme.raised)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to simple options")
                .accessibilityIdentifier("exportSimple")
            }
            .disabled(isWorking || photos.isEmpty)
        } else {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    tile("Save to Photos", detail: label(settings.export.format), icon: "square.and.arrow.down", primary: true, id: "exportSave") {
                        run(saveToPhotos: true)
                    }
                    tile("Send", detail: "\(label(settings.export.sendFormat)) · " + (settings.export.size == .full ? "full size" : settings.export.size.title),
                         icon: "square.and.arrow.up", primary: false, id: "exportSend") {
                        run(saveToPhotos: false)
                    }
                }
                .disabled(isWorking || photos.isEmpty)
                HStack(spacing: 12) {
                    Button { dismiss() } label: { Text("Close") }
                        .buttonStyle(ThumbPillButtonStyle(primary: false))
                        .accessibilityIdentifier("exportClose")
                    Button { Haptics.tap(); advanced = true } label: { Label("Advanced", systemImage: "slider.horizontal.3") }
                        .buttonStyle(ThumbPillButtonStyle(primary: false))
                        .accessibilityIdentifier("exportAdvanced")
                }
            }
        }
    }

    private func tile(_ title: String, detail: String, icon: String, primary: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: icon).font(.system(size: 22, weight: .semibold))
                Spacer(minLength: 8)
                Text(title).font(Theme.body(18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(detail).font(Theme.body(13)).opacity(0.66).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(primary ? Color.black : Theme.text)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(primary ? Theme.text : Theme.raised))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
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
                    exported.append(try await ExportService.export(job, settings: saveToPhotos ? options : options.forSending,
                                                                   sequence: firstSequence + i, store: store))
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

/// Chips that wrap onto as many lines as they need.
struct FlowChips: View {
    let items: [(String, Bool, () -> Void)]

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(items.indices, id: \.self) { i in
                Chip(title: items[i].0, selected: items[i].1, action: items[i].2)
            }
        }
    }
}

/// Lays children left to right, starting a new line when one would overflow.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { y += line + spacing; x = 0; line = 0 }
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}
