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

/// Shows a picture from the shared bucket, downloading it with the signed-in user's session.
struct RemoteImage: View {
    let path: String
    var fill = true
    @EnvironmentObject private var backend: Backend
    @State private var image: UIImage?
    @State private var failed = false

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
                    .accessibilityLabel("Couldn't load this photograph")
            } else {
                ProgressView().tint(Theme.secondary)
            }
        }
        .task(id: path) { await load() }
    }

    private func load() async {
        if let hit = RemoteImageStore.shared.cached(path) { image = hit; failed = false; return }
        image = nil; failed = false
        do {
            let data = try await backend.download(path: path)
            if let made = RemoteImageStore.shared.store(data, for: path) { image = made } else { failed = true }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
