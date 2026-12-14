import Foundation
import Photos
import ImageIO
import CoreGraphics
import UIKit
import CatureCore

enum ExportError: LocalizedError {
    case photosDenied
    case missingOriginal
    case noRAWOriginal
    case renderFailed(String)
    case writeFailed
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .photosDenied: return "Cature isn't allowed to add to your photo library. Allow it in Settings > Privacy > Photos."
        case .missingOriginal: return "The original file for this photograph is missing."
        case .noRAWOriginal: return "This photograph has no RAW original to export."
        case .renderFailed(let m): return "The photograph couldn't be developed: \(m)"
        case .writeFailed: return "The exported file couldn't be written. Check free storage."
        case .saveFailed(let m): return "Saving to Photos failed: \(m)"
        }
    }
}

/// Everything needed to export one photograph, captured on the main actor as plain values.
struct ExportJob: Sendable {
    var snapshot: PhotoSnapshot
    var originalURLs: [URL]
    var hasRAWOriginal: Bool
    var profileName: String
    /// Developed size after geometry (0 if not yet known).
    var outputWidth: Int
    var outputHeight: Int
    var iso: Double?
    var shutterSeconds: Double?
    var aperture: Double?
    var focalLength: Double?
    var lensName: String?
    var latitude: Double?
    var longitude: Double?
}

/// The files written for one photograph.
struct ExportedPhoto: Sendable {
    var rendered: URL?
    var originals: [URL]
    var all: [URL] { (rendered.map { [$0] } ?? []) + originals }
}

/// Full-resolution export. Rendering and file work run off the main actor, one photograph at a time.
enum ExportService {
    @MainActor
    static func makeJob(for photo: PhotoRecord, darkroom: Darkroom) -> ExportJob {
        let urls = photo.originals.map { darkroom.store.originalURL($0) }
        let raw = photo.captureFormat.isRAW || urls.contains { RAWDecoder.isRAW($0) }
        return ExportJob(snapshot: darkroom.snapshot(photo), originalURLs: urls, hasRAWOriginal: raw, profileName: photo.profileName,
                         outputWidth: photo.width, outputHeight: photo.height, iso: photo.iso, shutterSeconds: photo.shutterSeconds,
                         aperture: photo.aperture, focalLength: photo.focalLength, lensName: photo.lensName,
                         latitude: photo.latitude, longitude: photo.longitude)
    }

    /// Develops a full-resolution HEIC copy of a photograph and adds it to the Photos library.
    /// Only called for an explicit export or when the photographer has switched on automatic saving.
    static func saveDevelopedCopyToPhotos(_ snapshot: PhotoSnapshot, settings: ExportSettings) async throws {
        var options = settings
        options.format = .heic
        options.size = .full
        options.deepColor = false
        let job = ExportJob(snapshot: snapshot, originalURLs: snapshot.source.source.urls, hasRAWOriginal: false, profileName: snapshot.profile.name,
                            outputWidth: 0, outputHeight: 0, iso: nil, shutterSeconds: nil, aperture: nil, focalLength: nil, lensName: nil,
                            latitude: nil, longitude: nil)
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .denied || status == .restricted { throw ExportError.photosDenied }
        let exported = try await export(job, settings: options, sequence: Int(snapshot.capturedAt.timeIntervalSince1970) % 10000)
        defer { for url in exported.all { try? FileManager.default.removeItem(at: url) } }
        try await saveToPhotos([exported])
    }

    /// Exports one photograph into the temporary export folder.
    static func export(_ job: ExportJob, settings: ExportSettings, sequence: Int, store: PhotoStore = .shared) async throws -> ExportedPhoto {
        try await Task.detached(priority: .userInitiated) {
            try exportSync(job, settings: settings, sequence: sequence, store: store)
        }.value
    }

    private static func exportSync(_ job: ExportJob, settings: ExportSettings, sequence: Int, store: PhotoStore) throws -> ExportedPhoto {
        let base = settings.fileName(sequence: sequence, date: job.snapshot.capturedAt, profileName: job.profileName)
        var result = ExportedPhoto(rendered: nil, originals: [])
        let fm = FileManager.default

        if settings.format.includesOriginal {
            if job.hasRAWOriginal {
                for (i, src) in job.originalURLs.enumerated() {
                    guard fm.fileExists(atPath: src.path) else { throw ExportError.missingOriginal }
                    let name = job.originalURLs.count > 1 ? "\(base)_\(i + 1)" : base
                    let ext = src.pathExtension.isEmpty ? "dng" : src.pathExtension.lowercased()
                    let dst = store.exportURL(name: name, ext: ext)
                    do { try fm.copyItem(at: src, to: dst) } catch { throw ExportError.writeFailed }
                    result.originals.append(dst)
                }
            } else if settings.format == .originalRAW {
                throw ExportError.noRAWOriginal
            }
        }

        if settings.format.includesRendered {
            for src in job.originalURLs where !fm.fileExists(atPath: src.path) {
                _ = src
                throw ExportError.missingOriginal
            }
            let deep = settings.deepColor && settings.format == .tiff
            let limit = renderLimit(for: job, size: settings.size)
            var image: CGImage
            do {
                image = try DevelopEngine.shared.develop(job.snapshot.source.source, profile: job.snapshot.profile, edits: job.snapshot.edits,
                                                         seedID: job.snapshot.id.uuidString, capturedAt: job.snapshot.capturedAt,
                                                         maxLongEdge: limit, colorSpace: settings.colorSpace, deep: deep).image
            } catch {
                throw ExportError.renderFailed(error.localizedDescription)
            }
            if case .longEdge(let p) = settings.size, max(image.width, image.height) > p {
                image = downscaled(image, longEdge: p) ?? image
            }
            let metadata = settings.includeMetadata ? metadataDictionary(job, includeLocation: settings.includeLocation) : [:]
            let data: Data
            do {
                data = try DevelopEngine.shared.encode(image, format: settings.format, quality: settings.quality, metadata: metadata)
            } catch {
                throw ExportError.renderFailed(error.localizedDescription)
            }
            // The encoder falls back to JPEG where HEIC is unavailable; name the file for what it really is.
            var ext = settings.format.fileExtension
            if data.count > 2, data[data.startIndex] == 0xFF, data[data.startIndex + 1] == 0xD8 { ext = "jpg" }
            let dst = store.exportURL(name: base, ext: ext)
            do { try data.write(to: dst, options: .atomic) } catch { throw ExportError.writeFailed }
            result.rendered = dst
        }
        return result
    }

    /// Long-edge limit handed to the developer so a reduced-size export never decodes more than it needs.
    private static func renderLimit(for job: ExportJob, size: ExportSize) -> CGFloat? {
        guard case .longEdge(let p) = size else { return nil }
        let crop = job.snapshot.edits.crop
        let w = Double(job.outputWidth), h = Double(job.outputHeight)
        guard w > 0, h > 0 else {
            // Size unknown: leave room for the crop, the exact size is enforced after rendering.
            return CGFloat(Double(p) / max(0.05, min(crop.width, crop.height)) * 1.4)
        }
        let insetW = max(0.2, 1 - 0.36 * abs(crop.perspectiveV)), insetH = max(0.2, 1 - 0.36 * abs(crop.perspectiveH))
        let sceneLong = max(w / (max(0.05, crop.width) * insetW), h / (max(0.05, crop.height) * insetH))
        let outLong = max(w, h)
        if outLong <= Double(p) { return nil }
        return CGFloat((Double(p) * sceneLong / outLong * 1.03).rounded(.up))
    }

    private static func downscaled(_ image: CGImage, longEdge: Int) -> CGImage? {
        let scale = Double(longEdge) / Double(max(image.width, image.height))
        guard scale < 1 else { return image }
        let w = max(1, Int((Double(image.width) * scale).rounded())), h = max(1, Int((Double(image.height) * scale).rounded()))
        let deep = image.bitsPerComponent == 16
        let info: UInt32 = deep ? (CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
                                : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? RenderContext.sRGB, bitmapInfo: info) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// EXIF / TIFF (and, only when asked, GPS) for the rendered file.
    static func metadataDictionary(_ job: ExportJob, includeLocation: Bool) -> [String: Any] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let date = f.string(from: job.snapshot.capturedAt)

        var exif: [String: Any] = [kCGImagePropertyExifDateTimeOriginal as String: date,
                                   kCGImagePropertyExifDateTimeDigitized as String: date]
        if let v = job.iso, v > 0 { exif[kCGImagePropertyExifISOSpeedRatings as String] = [Int(v.rounded())] }
        if let v = job.shutterSeconds, v > 0 { exif[kCGImagePropertyExifExposureTime as String] = v }
        if let v = job.aperture, v > 0 { exif[kCGImagePropertyExifFNumber as String] = v }
        if let v = job.focalLength, v > 0 { exif[kCGImagePropertyExifFocalLength as String] = v }
        if let v = job.lensName, !v.isEmpty { exif[kCGImagePropertyExifLensModel as String] = v }
        exif[kCGImagePropertyExifUserComment as String] = "Cature - \(job.profileName)"

        var out: [String: Any] = [
            kCGImagePropertyExifDictionary as String: exif,
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFSoftware as String: "Cature",
                                                        kCGImagePropertyTIFFDateTime as String: date],
        ]
        if includeLocation, let lat = job.latitude, let lon = job.longitude {
            out[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: abs(lat),
                kCGImagePropertyGPSLatitudeRef as String: lat >= 0 ? "N" : "S",
                kCGImagePropertyGPSLongitude as String: abs(lon),
                kCGImagePropertyGPSLongitudeRef as String: lon >= 0 ? "E" : "W",
            ]
        }
        return out
    }

    /// Adds exported files to the Photos library using add-only access.
    static func saveToPhotos(_ photos: [ExportedPhoto]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.photosDenied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in photos {
                    let options = PHAssetResourceCreationOptions()
                    options.shouldMoveFile = false
                    var extraOriginals = item.originals
                    if let rendered = item.rendered {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, fileURL: rendered, options: options)
                        if let raw = extraOriginals.first {
                            request.addResource(with: .alternatePhoto, fileURL: raw, options: options)
                            extraOriginals.removeFirst()
                        }
                    }
                    for raw in extraOriginals {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, fileURL: raw, options: options)
                    }
                }
            }
        } catch {
            throw ExportError.saveFailed(error.localizedDescription)
        }
    }
}
