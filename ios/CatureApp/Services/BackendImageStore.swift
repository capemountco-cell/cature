import UIKit
import SwiftUI
import CryptoKit

/// Memory + disk cache for pictures downloaded from the private shared bucket.
/// Files live in Caches (the system may purge them; they can always be fetched again).
final class RemoteImageStore {
    static let shared = RemoteImageStore()
    private let memory = NSCache<NSString, UIImage>()
    private let folder: URL
    private let fm = FileManager.default

    init() {
        memory.totalCostLimit = 96 * 1024 * 1024
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        folder = caches.appendingPathComponent("CatureShared", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func fileURL(_ path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(digest).appendingPathExtension("img")
    }

    func cached(_ path: String) -> UIImage? {
        if let hit = memory.object(forKey: path as NSString) { return hit }
        guard let image = UIImage(contentsOfFile: fileURL(path).path) else { return nil }
        memory.setObject(image, forKey: path as NSString, cost: cost(image))
        return image
    }

    @discardableResult
    func store(_ data: Data, for path: String) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        try? data.write(to: fileURL(path), options: .atomic)
        memory.setObject(image, forKey: path as NSString, cost: cost(image))
        return image
    }

    func forget(_ paths: [String]) {
        for p in paths {
            memory.removeObject(forKey: p as NSString)
            try? fm.removeItem(at: fileURL(p))
        }
    }

    func clear() {
        memory.removeAllObjects()
        try? fm.removeItem(at: folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func cost(_ image: UIImage) -> Int { Int(image.size.width * image.size.height * image.scale * image.scale * 4) }
}

/// Shows a picture from one of the private buckets, downloading it with the signed-in user's session.
/// `version` is only part of the cache key: pass something that changes when a file is replaced in place.
struct RemoteImage: View {
    let path: String
    var fill = true
    var bucket = Backend.sharedBucket
    var version: String?
    @EnvironmentObject private var backend: Backend
    @State private var image: UIImage?
    @State private var failed = false

    private var cacheKey: String {
        if bucket == Backend.sharedBucket && version == nil { return path }
        return bucket + ":" + path + "#" + (version ?? "")
    }

    var body: some View {
        ZStack {
            Theme.surface
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else if failed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Couldn't load this picture")
            } else {
                ProgressView().tint(Theme.secondary)
            }
        }
        .task(id: cacheKey) { await load() }
    }

    private func load() async {
        let key = cacheKey
        if let hit = RemoteImageStore.shared.cached(key) { image = hit; failed = false; return }
        image = nil; failed = false
        do {
            let data = try await backend.download(path: path, bucket: bucket)
            if let made = RemoteImageStore.shared.store(data, for: key) { image = made } else { failed = true }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// A member's picture, or a neutral placeholder when they haven't set one.
struct AvatarView: View {
    let path: String?
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let path, !path.isEmpty {
                RemoteImage(path: path, bucket: Backend.avatarsBucket)
            } else {
                ZStack {
                    Theme.raised
                    Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(Theme.champagne)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// An album's cover, or the film icon when it has none.
struct AlbumCoverView: View {
    let album: AlbumRow
    var size: CGFloat = 52

    var body: some View {
        Group {
            if let path = album.coverPath, !path.isEmpty {
                RemoteImage(path: path, bucket: Backend.coversBucket, version: album.coverVersion)
            } else {
                ZStack {
                    Theme.raised
                    Image(systemName: album.isArchived ? "archivebox" : "film.stack").foregroundStyle(Theme.champagne)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}
