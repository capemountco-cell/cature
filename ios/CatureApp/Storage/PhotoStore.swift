import Foundation
import UIKit

/// File layout for the library. Everything lives in Application Support (backed up, not user-visible):
///
///     Cature/Originals/   untouched RAW / HEIC captures and imports
///     Cature/Previews/    screen-sized renders   {id}_v{renderVersion}.jpg
///     Cature/Thumbs/      grid thumbnails        {id}_v{renderVersion}.jpg
///     Caches/CatureExports/  temporary export files handed to the share sheet
final class PhotoStore {
    static let shared = PhotoStore()

    let root: URL
    let originals: URL
    let previews: URL
    let thumbs: URL
    let exports: URL
    private let fm = FileManager.default

    init(root customRoot: URL? = nil) {
        let base = customRoot ?? (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
        root = base.appendingPathComponent("Cature", isDirectory: true)
        originals = root.appendingPathComponent("Originals", isDirectory: true)
        previews = root.appendingPathComponent("Previews", isDirectory: true)
        thumbs = root.appendingPathComponent("Thumbs", isDirectory: true)
        let caches = customRoot ?? (fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
        exports = caches.appendingPathComponent("CatureExports", isDirectory: true)
        for dir in [originals, previews, thumbs, exports] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // Renders can always be rebuilt from originals, so keep them out of backups.
        for var dir in [previews, thumbs] {
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
    }

    func originalURL(_ name: String) -> URL { originals.appendingPathComponent(name) }
    func previewURL(_ id: UUID, version: Int) -> URL { previews.appendingPathComponent("\(id.uuidString)_v\(version).jpg") }
    func thumbURL(_ id: UUID, version: Int) -> URL { thumbs.appendingPathComponent("\(id.uuidString)_v\(version).jpg") }

    /// Writes atomically; a crash mid-write never leaves a truncated original.
    @discardableResult
    func writeOriginal(_ data: Data, name: String) throws -> URL {
        let url = originalURL(name)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    func write(_ data: Data, to url: URL) {
        try? data.write(to: url, options: .atomic)
    }

    func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    func size(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func deleteOriginals(_ names: [String]) {
        for n in names { try? fm.removeItem(at: originalURL(n)) }
    }

    /// Removes cached renders for a photo; `keeping` preserves the current version.
    func purgeRenders(for id: UUID, keeping version: Int? = nil) {
        let prefix = id.uuidString + "_v"
        for dir in [previews, thumbs] {
            guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for item in items where item.hasPrefix(prefix) {
                if let v = version, item == "\(prefix)\(v).jpg" { continue }
                try? fm.removeItem(at: dir.appendingPathComponent(item))
            }
        }
        // A photograph that is going away takes its "original look" renders with it.
        if version == nil { purgeOriginalLooks(for: id, keeping: nil) }
    }

    /// The capture without any film look or adjustment, framed like the current edit (`key` identifies the framing).
    func originalLookURL(_ id: UUID, key: String, thumb: Bool) -> URL {
        (thumb ? thumbs : previews).appendingPathComponent("\(id.uuidString)_o\(key).jpg")
    }

    func purgeOriginalLooks(for id: UUID, keeping key: String?) {
        let prefix = id.uuidString + "_o"
        for dir in [previews, thumbs] {
            guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for item in items where item.hasPrefix(prefix) {
                if let key, item == "\(prefix)\(key).jpg" { continue }
                try? fm.removeItem(at: dir.appendingPathComponent(item))
            }
        }
    }

    func folderSize(_ url: URL) -> Int64 {
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    struct Usage { var originals: Int64; var renders: Int64; var exports: Int64; var free: Int64 }

    func usage() -> Usage {
        let free = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        return Usage(originals: folderSize(originals), renders: folderSize(previews) + folderSize(thumbs), exports: folderSize(exports), free: free)
    }

    func clearRenderCache() {
        for dir in [previews, thumbs, exports] {
            try? fm.removeItem(at: dir)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    func clearExports() {
        try? fm.removeItem(at: exports)
        try? fm.createDirectory(at: exports, withIntermediateDirectories: true)
    }

    /// A unique file in the export folder.
    func exportURL(name: String, ext: String) -> URL {
        var url = exports.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = exports.appendingPathComponent("\(name)-\(n)").appendingPathExtension(ext); n += 1
        }
        return url
    }

    /// Free space check before a capture or import (RAW brackets can be 100 MB).
    var hasRoomForCapture: Bool { usage().free > 300 * 1024 * 1024 }
}

/// In-memory image cache for thumbnails and previews.
final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.totalCostLimit = 160 * 1024 * 1024 }

    func image(at url: URL) -> UIImage? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(img, forKey: key, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
        return img
    }

    func store(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url.path as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
    }

    func clear() { cache.removeAllObjects() }
}
