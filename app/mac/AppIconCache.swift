import CryptoKit
import Foundation

/// One row of the app list kept on disk. Icons stay in their own files.
struct AppListEntry: Codable, Equatable {
    var package: String
    var label: String
    var system: Bool
    var enabled: Bool?
    var bytes: Int64?
    var lastUsed: Int64?
    var version: Int64
    var updated: Bool
    var guardReason: String
}

struct AppListCacheKey: Hashable, Codable {
    var endpoint: String
    var device: String
}

enum AppCacheError: Error {
    case name
}

/// PNG icons keyed by package name and version, so a page switch does not download them again.
enum AppIconCache {
    static var directory: URL {
        support.appendingPathComponent("app-icons", isDirectory: true)
    }

    static func store(data: Data, package: String, version: Int64, directory: URL) throws {
        guard let name = fileName(package: package, version: version), data.count >= 8,
              data.starts(with: pngMagic) else { throw AppCacheError.name }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    static func load(package: String, version: Int64, directory: URL) -> Data? {
        guard let name = fileName(package: package, version: version) else { return nil }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
              data.count >= 8, data.starts(with: pngMagic) else { return nil }
        return data
    }

    static func fileName(package: String, version: Int64) -> String? {
        guard version >= 0, !package.isEmpty, package.count <= 200,
              !package.contains("/"), !package.contains("\\"), package != ".", package != "..",
              !package.contains("..") else { return nil }
        return package + "-" + String(version) + ".png"
    }

    private static let pngMagic = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
}

/// The name list for one phone. It has no icon bytes.
enum AppListCache {
    static var directory: URL {
        support.appendingPathComponent("app-lists", isDirectory: true)
    }

    static func store(_ apps: [AppListEntry], key: AppListCacheKey, directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(apps)
        try data.write(to: directory.appendingPathComponent(fileName(for: key)), options: .atomic)
    }

    static func load(key: AppListCacheKey, directory: URL) -> [AppListEntry]? {
        let url = directory.appendingPathComponent(fileName(for: key))
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([AppListEntry].self, from: data)
    }

    static func fileName(for key: AppListCacheKey) -> String {
        let raw = Data((key.endpoint + "\u{0}" + key.device).utf8)
        let digest = SHA256.hash(data: raw)
        return digest.map { String(format: "%02x", $0) }.joined() + ".json"
    }
}

private var support: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSTemporaryDirectory())
    return base.appendingPathComponent("PhoneStation", isDirectory: true)
}
