import Foundation
import SwiftData
import UIKit
import CoreImage
import CoreLocation
import CatureCore

/// One frame handed over by the camera.
struct CapturedFrame {
    var data: Data
    var isRAW: Bool
    var bias: Double
}

/// Everything the camera knows about a capture.
struct CaptureResult {
    var frames: [CapturedFrame]
    var format: CaptureFormat
    var mode: CaptureMode
    var capturedAt: Date = Date()
    var iso: Double?
    var shutterSeconds: Double?
    var aperture: Double?
    var focalLength: Double?
    var lensName: String?
    var whiteBalanceKelvin: Double?
    var location: CLLocation?
    var fallbackReason: String?
}

/// A value snapshot of a photograph, safe to hand to background rendering.
struct PhotoSnapshot: Sendable {
    var id: UUID
    var source: DevelopSourceBox
    var profile: FilmProfile
    var edits: EditParameters
    var capturedAt: Date
    var renderVersion: Int
}

/// `DevelopSource` wrapper that is safe to send across tasks (URLs and numbers only).
struct DevelopSourceBox: @unchecked Sendable { var source: DevelopSource }

enum DarkroomError: LocalizedError {
    case storageFull, unreadable, missingOriginal
    var errorDescription: String? {
        switch self {
        case .storageFull: return "There isn't enough free storage to save this photograph."
        case .unreadable: return "This file couldn't be read as an image."
        case .missingOriginal: return "The original file for this photograph is missing."
        }
    }
}

/// The library: saves captures, keeps originals untouched, renders previews and applies edits.
@MainActor
final class Darkroom: ObservableObject {
    let container: ModelContainer
    let store: PhotoStore
    var context: ModelContext { container.mainContext }

    /// Incremented whenever renders change, so image views reload.
    @Published private(set) var renderTick = 0
    /// Photos whose preview is being developed right now.
    @Published private(set) var developing: Set<UUID> = []

    private let renderQueue = DispatchQueue(label: "com.cature.darkroom.render", qos: .userInitiated)

    init(container: ModelContainer, store: PhotoStore = .shared) {
        self.container = container
        self.store = store
    }

    // MARK: Sources

    func source(for photo: PhotoRecord) -> DevelopSource {
        let urls = photo.originals.map { store.originalURL($0) }
        switch photo.captureFormat {
        case .bracketedRAW where urls.count > 1:
            return .bracket(urls, biases: photo.bracketBiases)
        case .bayerRAW, .proRAW, .bracketedRAW:
            return .raw(urls.first ?? store.originalURL("missing"))
        case .processedHEIC, .imported:
            let u = urls.first ?? store.originalURL("missing")
            return RAWDecoder.isRAW(u) ? .raw(u) : .processed(u)
        }
    }

    func snapshot(_ photo: PhotoRecord) -> PhotoSnapshot {
        PhotoSnapshot(id: photo.id, source: DevelopSourceBox(source: source(for: photo)), profile: photo.profile, edits: photo.edits,
                      capturedAt: photo.capturedAt, renderVersion: photo.renderVersion)
    }

    // MARK: Ingest

    /// Saves a capture: originals first (atomically), then the database row, then renders in the background.
    @discardableResult
    func ingest(_ capture: CaptureResult, profile: FilmProfile, edits: EditParameters, roll: FilmRollRecord?) throws -> PhotoRecord {
        let id = UUID()
        let (names, bytes) = try Darkroom.writeOriginals(capture, id: id, store: store)
        return record(capture, id: id, names: names, bytes: bytes, profile: profile, edits: edits, roll: roll)
    }

    /// Same as `ingest`, with the originals (often tens of megabytes of RAW) written off the
    /// main thread so the camera stays responsive right after the shutter.
    @discardableResult
    func ingestInBackground(_ capture: CaptureResult, profile: FilmProfile, edits: EditParameters, roll: FilmRollRecord?) async throws -> PhotoRecord {
        let id = UUID()
        let store = self.store
        let (names, bytes) = try await Task.detached(priority: .userInitiated) {
            try Darkroom.writeOriginals(capture, id: id, store: store)
        }.value
        return record(capture, id: id, names: names, bytes: bytes, profile: profile, edits: edits, roll: roll)
    }

    /// Writes a capture's frames atomically: all of them, or none. Any thread.
    nonisolated private static func writeOriginals(_ capture: CaptureResult, id: UUID, store: PhotoStore) throws -> ([String], Int64) {
        guard store.hasRoomForCapture else { throw DarkroomError.storageFull }
        guard !capture.frames.isEmpty else { throw DarkroomError.unreadable }
        var names: [String] = []
        var bytes: Int64 = 0
        do {
            for (i, frame) in capture.frames.enumerated() {
                let name = "\(id.uuidString)_\(i).\(frame.isRAW ? "dng" : "heic")"
                try store.writeOriginal(frame.data, name: name)
                names.append(name); bytes += Int64(frame.data.count)
            }
        } catch {
            store.deleteOriginals(names)
            throw DarkroomError.storageFull
        }
        return (names, bytes)
    }

    private func record(_ capture: CaptureResult, id: UUID, names: [String], bytes: Int64,
                        profile: FilmProfile, edits: EditParameters, roll: FilmRollRecord?) -> PhotoRecord {
        let photo = PhotoRecord(id: id, capturedAt: capture.capturedAt, originalNames: names, bracketBiases: capture.frames.map(\.bias),
                                format: capture.format, mode: capture.mode, profile: profile, edits: edits, byteSize: bytes)
        photo.iso = capture.iso
        photo.shutterSeconds = capture.shutterSeconds
        photo.aperture = capture.aperture
        photo.focalLength = capture.focalLength
        photo.lensName = capture.lensName
        photo.whiteBalanceKelvin = capture.whiteBalanceKelvin
        if let loc = capture.location { photo.latitude = loc.coordinate.latitude; photo.longitude = loc.coordinate.longitude }
        photo.fusionNote = capture.fallbackReason
        if let roll {
            photo.rollID = roll.id
            roll.exposuresTaken += 1
            let state = roll.state
            switch roll.policy {
            case .immediate: break
            case .whenRollCompletes: photo.awaitingRoll = !state.isComplete
            case .afterDelay: photo.developsAt = state.developsAt(capturedAt: capture.capturedAt)
            }
            if state.isFull { finish(roll) }
        }
        context.insert(photo)
        try? context.save()
        refreshRenders(for: photo)
        return photo
    }

    /// Imports an image file (RAW or processed) from the photo picker or Files.
    @discardableResult
    func importImage(data: Data, fileExtension: String, profile: FilmProfile) throws -> PhotoRecord {
        guard store.hasRoomForCapture else { throw DarkroomError.storageFull }
        let ext = fileExtension.lowercased().isEmpty ? "jpg" : fileExtension.lowercased()
        let id = UUID()
        let name = "\(id.uuidString)_0.\(ext)"
        let url = try store.writeOriginal(data, name: name)
        let isRAW = RAWDecoder.isRAW(url)
        guard isRAW ? RAWDecoder.nativeSize(url) != nil : RAWDecoder.loadProcessed(url, maxLongEdge: 64) != nil else {
            store.deleteOriginals([name])
            throw DarkroomError.unreadable
        }
        let props = RAWDecoder.imageProperties(url)
        let exif = props["{Exif}"] as? [String: Any] ?? [:]
        var captured = Date()
        if let s = exif["DateTimeOriginal"] as? String {
            let f = DateFormatter(); f.dateFormat = "yyyy:MM:dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
            captured = f.date(from: s) ?? captured
        }
        let photo = PhotoRecord(id: id, capturedAt: captured, originalNames: [name], format: .imported, mode: .standard,
                                profile: profile, edits: EditParameters(), byteSize: Int64(data.count))
        photo.iso = (exif["ISOSpeedRatings"] as? [Double])?.first ?? (exif["ISOSpeedRatings"] as? [Int]).flatMap { $0.first.map(Double.init) }
        photo.shutterSeconds = exif["ExposureTime"] as? Double
        photo.aperture = exif["FNumber"] as? Double
        photo.focalLength = exif["FocalLength"] as? Double
        photo.lensName = exif["LensModel"] as? String
        context.insert(photo)
        try? context.save()
        refreshRenders(for: photo)
        return photo
    }

    // MARK: Rendering

    func thumbURL(_ photo: PhotoRecord) -> URL { store.thumbURL(photo.id, version: photo.renderVersion) }
    func previewURL(_ photo: PhotoRecord) -> URL { store.previewURL(photo.id, version: photo.renderVersion) }

    /// Develops the preview and thumbnail for the current look, off the main thread.
    func refreshRenders(for photo: PhotoRecord, completion: (() -> Void)? = nil) {
        let snap = snapshot(photo)
        let store = self.store
        guard !developing.contains(snap.id) || completion != nil else { return }
        developing.insert(snap.id)
        renderQueue.async { [weak self] in
            let result = Darkroom.renderFiles(snap, store: store)
            Task { @MainActor in
                guard let self else { return }
                self.developing.remove(snap.id)
                if let result, let live = self.photo(id: snap.id) {
                    if live.width == 0 || live.height == 0 { live.width = result.fullSize.0; live.height = result.fullSize.1 }
                    if live.sceneKindRaw == nil { live.sharpnessScore = result.sharpness; live.differenceHash = result.hash }
                    if let note = result.fusionNote, live.captureFormat == .bracketedRAW { live.fusionNote = note }
                    try? self.context.save()
                    if live.renderVersion == snap.renderVersion { store.purgeRenders(for: snap.id, keeping: snap.renderVersion) }
                }
                self.renderTick &+= 1
                completion?()
            }
        }
    }

    struct RenderOutcome { var fullSize: (Int, Int); var sharpness: Double?; var hash: Int64?; var fusionNote: String? }

    /// Renders preview + thumbnail JPEGs. Runs on the render queue.
    nonisolated static func renderFiles(_ snap: PhotoSnapshot, store: PhotoStore) -> RenderOutcome? {
        let engine = DevelopEngine.shared
        guard let (scene, fusion) = try? engine.loadScene(snap.source.source, maxLongEdge: 2048, noiseReduction: snap.edits.noiseReduction) else { return nil }
        let look = ResolvedLook(profile: snap.profile, edits: snap.edits)
        var options = LookRenderer.Options()
        options.seedID = snap.id.uuidString
        options.dateStamp = snap.capturedAt
        let rendered = LookRenderer.shared.render(scene, look: look, options: options)
        guard let cg = RenderContext.shared.cgImage(rendered, colorSpace: RenderContext.displayP3) else { return nil }
        if let data = try? engine.encode(cg, format: .jpeg, quality: 0.9) { store.write(data, to: store.previewURL(snap.id, version: snap.renderVersion)) }
        if let data = engine.thumbnailData(cg, longEdge: 480) { store.write(data, to: store.thumbURL(snap.id, version: snap.renderVersion)) }

        // Light analysis for culling: sharpness and a perceptual hash, from the rendered preview.
        var sharp: Double?; var hash: Int64?
        if let small = RenderContext.shared.rgba8(rendered, maxDimension: 256) {
            var luma = [UInt8](repeating: 0, count: small.width * small.height)
            for i in 0..<(small.width * small.height) {
                let r = Int(small.bytes[i * 4]), g = Int(small.bytes[i * 4 + 1]), b = Int(small.bytes[i * 4 + 2])
                luma[i] = UInt8((r * 54 + g * 183 + b * 19) >> 8)
            }
            sharp = SceneIntelligence.sharpness(luma: luma, width: small.width, height: small.height)
            var tiny = [UInt8](repeating: 0, count: 72)
            for y in 0..<8 { for x in 0..<9 {
                let sx = min(small.width - 1, x * small.width / 9), sy = min(small.height - 1, y * small.height / 8)
                tiny[y * 9 + x] = luma[sy * small.width + sx]
            } }
            hash = Int64(bitPattern: SceneIntelligence.differenceHash(luma9x8: tiny))
        }
        let full = Geometry.outputSize(for: scene.fullSize, crop: snap.edits.crop)
        let note = fusion.map { $0.outcome == .fuse ? $0.reason : "Single frame used: \($0.reason)" }
        return RenderOutcome(fullSize: (Int(full.width.rounded()), Int(full.height.rounded())), sharpness: sharp, hash: hash, fusionNote: note)
    }

    // MARK: Original look

    /// The same capture with no film look and no adjustments. The framing (crop, straighten, turns) is kept,
    /// so the picture does not jump when the library swaps between the two.
    nonisolated static func originalLookSnapshot(_ snap: PhotoSnapshot) -> PhotoSnapshot {
        var plain = snap
        plain.profile = .neutral
        var edits = EditParameters()
        edits.crop = snap.edits.crop
        plain.edits = edits
        return plain
    }

    /// Identifies the framing an original-look render was made for (stable across launches).
    nonisolated static func originalLookKey(_ crop: CropParameters) -> String {
        let c = crop.sanitized
        let parts: [Double] = [c.x, c.y, c.width, c.height, c.straighten, Double(c.quarterTurns),
                               c.flipHorizontal ? 1 : 0, c.flipVertical ? 1 : 0, c.perspectiveH, c.perspectiveV]
        var hash: UInt64 = 0xcbf29ce484222325
        for value in parts {
            var bits = Int64((value * 10_000).rounded()).littleEndian
            withUnsafeBytes(of: &bits) { for byte in $0 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 } }
        }
        return String(hash, radix: 36)
    }

    func originalLookURL(_ photo: PhotoRecord, thumb: Bool) -> URL {
        store.originalLookURL(photo.id, key: Darkroom.originalLookKey(photo.edits.crop), thumb: thumb)
    }

    /// Renders the original-look preview and thumbnail. Runs on the render queue.
    @discardableResult
    nonisolated static func renderOriginalLook(_ snap: PhotoSnapshot, store: PhotoStore) -> Bool {
        let plain = originalLookSnapshot(snap)
        let engine = DevelopEngine.shared
        guard let (scene, _) = try? engine.loadScene(plain.source.source, maxLongEdge: 2048, noiseReduction: plain.edits.noiseReduction) else { return false }
        var options = LookRenderer.Options()
        options.seedID = plain.id.uuidString
        let rendered = LookRenderer.shared.render(scene, look: ResolvedLook(profile: plain.profile, edits: plain.edits), options: options)
        guard let cg = RenderContext.shared.cgImage(rendered, colorSpace: RenderContext.displayP3) else { return false }
        let key = originalLookKey(plain.edits.crop)
        store.purgeOriginalLooks(for: plain.id, keeping: nil)
        guard let preview = try? engine.encode(cg, format: .jpeg, quality: 0.9) else { return false }
        store.write(preview, to: store.originalLookURL(plain.id, key: key, thumb: false))
        if let small = engine.thumbnailData(cg, longEdge: 480) { store.write(small, to: store.originalLookURL(plain.id, key: key, thumb: true)) }
        return true
    }

    /// The photograph as it was captured, before any look. Cached on disk after the first request.
    func originalLookImage(for photo: PhotoRecord, thumb: Bool) async -> UIImage? {
        let url = originalLookURL(photo, thumb: thumb)
        if let cached = await RenderLoader.image(at: url) { return cached }
        let snap = snapshot(photo)
        let store = self.store
        let made: Bool = await withCheckedContinuation { continuation in
            renderQueue.async { continuation.resume(returning: Darkroom.renderOriginalLook(snap, store: store)) }
        }
        return made ? await RenderLoader.image(at: url) : nil
    }

    // MARK: Editing

    /// Commits a new look. The original file is untouched; only parameters change.
    func apply(edits: EditParameters, profile: FilmProfile, to photo: PhotoRecord) {
        photo.edits = edits
        photo.setProfile(profile)
        photo.renderVersion += 1
        photo.width = 0; photo.height = 0
        try? context.save()
        refreshRenders(for: photo, completion: {})
    }

    func revertToOriginal(_ photo: PhotoRecord) {
        let edits = photo.originalEditsData.flatMap { try? JSONDecoder().decode(EditParameters.self, from: $0) } ?? EditParameters()
        let profile = ProfileLibrary.profile(id: photo.originalProfileID ?? "") ?? photo.profile
        apply(edits: edits, profile: profile, to: photo)
    }

    func toggleFavorite(_ photo: PhotoRecord) {
        photo.isFavorite.toggle()
        try? context.save()
    }

    func delete(_ photos: [PhotoRecord]) {
        for p in photos {
            store.deleteOriginals(p.originals)
            store.purgeRenders(for: p.id)
            context.delete(p)
        }
        try? context.save()
        renderTick &+= 1
    }

    /// The newest photograph that may be shown, from this session or an earlier one.
    /// Frames still waiting to develop (a loaded roll, a delay) are skipped.
    func latestDevelopedPhoto() -> PhotoRecord? {
        var d = FetchDescriptor<PhotoRecord>(sortBy: [SortDescriptor(\.capturedAt, order: .reverse)])
        d.fetchLimit = 40
        let recent: [PhotoRecord] = (try? context.fetch(d)) ?? []
        return recent.first { $0.isDeveloped() }
    }

    func photo(id: UUID) -> PhotoRecord? {
        var d = FetchDescriptor<PhotoRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    // MARK: Film rolls

    var activeRoll: FilmRollRecord? {
        var d = FetchDescriptor<FilmRollRecord>(predicate: #Predicate { $0.isActive })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func load(_ roll: FilmRollRecord?) {
        let all = (try? context.fetch(FetchDescriptor<FilmRollRecord>())) ?? []
        for r in all { r.isActive = false }
        if let roll, roll.state.canExpose { roll.isActive = true }
        try? context.save()
        objectWillChange.send()
    }

    /// Rewinds a roll: no more exposures, and frames waiting for the roll become visible.
    func finish(_ roll: FilmRollRecord) {
        roll.finishedAt = roll.finishedAt ?? Date()
        roll.isActive = false
        let rollID = roll.id
        let d = FetchDescriptor<PhotoRecord>(predicate: #Predicate { $0.rollID == rollID })
        for p in (try? context.fetch(d)) ?? [] where p.awaitingRoll { p.awaitingRoll = false }
        try? context.save()
        renderTick &+= 1
    }

    func delete(_ roll: FilmRollRecord, includingPhotos: Bool) {
        let rollID = roll.id
        let d = FetchDescriptor<PhotoRecord>(predicate: #Predicate { $0.rollID == rollID })
        let photos = (try? context.fetch(d)) ?? []
        if includingPhotos { delete(photos) } else { for p in photos { p.rollID = nil; p.awaitingRoll = false; p.developsAt = nil } }
        context.delete(roll)
        try? context.save()
    }

    // MARK: Recipes

    @discardableResult
    func save(recipe: Recipe, origin: String = "created") -> RecipeRecord {
        let rid = recipe.id
        var d = FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.id == rid })
        d.fetchLimit = 1
        if let existing = try? context.fetch(d).first {
            existing.update(recipe)
            try? context.save()
            return existing
        }
        let rec = RecipeRecord(recipe: recipe, origin: origin)
        context.insert(rec)
        try? context.save()
        return rec
    }

    func delete(_ recipe: RecipeRecord) {
        context.delete(recipe)
        try? context.save()
    }

    // MARK: Maintenance

    /// Rebuilds missing renders (after a cache clear or a restore from backup).
    func rebuildMissingRenders() {
        let all = (try? context.fetch(FetchDescriptor<PhotoRecord>())) ?? []
        for p in all where !store.exists(thumbURL(p)) { refreshRenders(for: p) }
    }

    func deleteEverything() {
        for p in (try? context.fetch(FetchDescriptor<PhotoRecord>())) ?? [] { store.deleteOriginals(p.originals); context.delete(p) }
        for r in (try? context.fetch(FetchDescriptor<FilmRollRecord>())) ?? [] { context.delete(r) }
        for r in (try? context.fetch(FetchDescriptor<RecipeRecord>())) ?? [] { context.delete(r) }
        for r in (try? context.fetch(FetchDescriptor<UploadJobRecord>())) ?? [] { context.delete(r) }
        try? context.save()
        store.clearRenderCache()
        ImageCache.shared.clear()
        renderTick &+= 1
    }
}
