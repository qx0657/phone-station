import AppKit
import Foundation
import ImageIO

extension WorkstationReadRoute {
    /// Pages keep their results per phone; the token and channel only decide how the next read travels.
    var cacheKey: LibraryCacheKey { LibraryCacheKey(endpoint: endpoint, device: device) }
}

/// Results of the Files, Photos, Apps and Cleanup pages, kept while the main window switches pages.
/// Files and trash reread after 30 seconds, apps after 5 minutes. Photos keep the last groups until the user refreshes or a file change.
@MainActor
final class LibraryCache {
    /// Folders change often, so a revisit after 30 seconds rereads behind the shown list.
    let folders = LibraryStore<String, [PhoneEntry]>(maxAge: 30, capacity: 40)
    let trash = LibraryStore<String, [TrashRow]>(maxAge: 30)
    /// The installed app list changes rarely and its icons are expensive to fetch.
    let apps = LibraryStore<String, [PhoneApp]>(maxAge: 300)
    let appIcons = LibraryShelf<Data>(capacity: 1_500)
    let appImages = AppImageCache()
    /// Survives leaving the apps page, so a transfer that finishes installing is not started twice.
    var installingAPK: UUID?
    /// A storage scan walks the whole phone. It runs on the first visit and then only when the user rescans.
    let storage = LibraryStore<String, StorageReport>(maxAge: nil)

    var appsScope = "user"
    var appsOrder = "name"
    var photoReview = false
    private(set) var photoAlbum = "all"
    private var photoModel: PhotoLibraryModel?
    private var photoOwner: LibraryCacheKey?

    /// The photo library keeps loaded pages, thumbnails and the last review for one phone.
    func photos(for owner: LibraryCacheKey) -> PhotoLibraryModel {
        if let photoModel, photoOwner == owner { return photoModel }
        photoModel?.cancel()
        let model = PhotoLibraryModel(
            thumbnailDirectory: PhotoThumbCache.folder(endpoint: owner.endpoint, device: owner.device),
            preference: .preferV2)
        photoModel = model
        photoOwner = owner
        photoAlbum = "all"
        return model
    }

    func rememberAlbum(_ album: String, owner: LibraryCacheKey) {
        if owner == photoOwner { photoAlbum = album }
    }

    /// A file moved, restored or trashed from one page also changes what the others show.
    func phoneFilesChanged(_ owner: LibraryCacheKey, except folder: String? = nil) {
        folders.expire(owner: owner, except: folder)
        trash.expire(owner: owner)
        photoModel.map { model in if photoOwner == owner { model.expire() } }
    }
}

enum AppIconDecode {
    nonisolated static func image(_ data: Data) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// Decoded app icons for the open window. Disk hits stay off the main thread; visible cells are queued first.
@MainActor
final class AppImageCache: ObservableObject {
    @Published private(set) var images: [String: NSImage] = [:]
    var fetch: (@MainActor ([String]) async throws -> [String: Data])?
    var directory: URL = AppIconCache.directory
    private var owner: LibraryCacheKey?
    private var wanted: [String: Int64] = [:]
    private var loadedVersion: [String: Int64] = [:]
    private var queue: [String] = []
    private var inflight: Set<String> = []
    private var tries: [String: Int] = [:]
    private var flight = 0

    func adopt(_ next: LibraryCacheKey) {
        guard next != owner else { return }
        images = [:]
        wanted = [:]
        loadedVersion = [:]
        queue = []
        inflight = []
        tries = [:]
        owner = next
    }

    func resetTries() { tries = [:] }

    func image(package: String, version: Int64, owner: LibraryCacheKey) -> NSImage? {
        guard owner == self.owner, loadedVersion[package] == version else { return nil }
        return images[package]
    }

    func want(package: String, version: Int64, owner: LibraryCacheKey) {
        adopt(owner)
        if loadedVersion[package] == version, images[package] != nil { return }
        let same = wanted[package] == version
        wanted[package] = version
        if inflight.contains(package), same { return }
        if let index = queue.firstIndex(of: package) {
            if same { return }
            queue.remove(at: index)
        }
        queue.append(package)
        pump()
    }

    private func pump() {
        while flight < 2, !queue.isEmpty {
            var batch: [(String, Int64)] = []
            while batch.count < 12, !queue.isEmpty {
                let package = queue.removeFirst()
                guard let version = wanted[package] else { continue }
                batch.append((package, version))
            }
            guard !batch.isEmpty else { return }
            flight += 1
            let owner = self.owner
            let directory = self.directory
            let work = batch
            for item in work { inflight.insert(item.0) }
            Task { @MainActor in
                defer {
                    for item in work { self.inflight.remove(item.0) }
                    self.flight -= 1
                    self.pump()
                }
                let hits = await Task.detached(priority: .userInitiated) {
                    work.compactMap { package, version -> (String, Int64, CGImage)? in
                        guard let data = AppIconCache.load(package: package, version: version, directory: directory),
                              let image = AppIconDecode.image(data) else { return nil }
                        return (package, version, image)
                    }
                }.value
                let hitNames = Set(hits.map(\.0))
                let missing = work.filter { !hitNames.contains($0.0) }
                var downloaded: [(String, Int64, Data)] = []
                var failed = false
                if !missing.isEmpty {
                    if let fetch = self.fetch {
                        do {
                            let found = try await fetch(missing.map(\.0))
                            for (package, version) in missing {
                                if let data = found[package] { downloaded.append((package, version, data)) }
                            }
                        } catch {
                            failed = true
                        }
                    } else {
                        failed = true
                    }
                }
                let fetched = await Task.detached(priority: .userInitiated) {
                    downloaded.compactMap { package, version, data -> (String, Int64, CGImage)? in
                        try? AppIconCache.store(data: data, package: package, version: version, directory: directory)
                        guard let image = AppIconDecode.image(data) else { return nil }
                        return (package, version, image)
                    }
                }.value
                guard self.owner == owner else { return }
                var next = self.images
                for (package, version, cg) in hits + fetched where self.wanted[package] == version {
                    next[package] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                    self.loadedVersion[package] = version
                    self.wanted[package] = nil
                    self.tries[package] = nil
                }
                if next.count != self.images.count || !fetched.isEmpty || !hits.isEmpty { self.images = next }
                if failed {
                    for (package, _) in missing {
                        let count = (self.tries[package] ?? 0) + 1
                        self.tries[package] = count
                        if count < 2, !self.queue.contains(package) { self.queue.append(package) }
                        else { self.wanted[package] = nil }
                    }
                } else {
                    for (package, _) in missing where !downloaded.contains(where: { $0.0 == package }) {
                        self.wanted[package] = nil
                    }
                }
            }
        }
    }
}
