import CryptoKit
import Foundation

/// One directory row stored on disk. Separate from the view model so a test can round-trip it.
struct FolderSnapshot: Codable, Equatable {
    var name: String
    var directory: Bool
    var size: Int64
    var modified: Int64
}

/// Directory lists kept per device and path. The file page paints this, then checks the phone.
enum FolderCache {
    struct Record: Codable, Equatable {
        var device: String
        var path: String
        var rows: [FolderSnapshot]
    }

    static func load(directory: URL, device: String, path: String) -> [FolderSnapshot]? {
        let file = fileURL(directory: directory, device: device, path: path)
        guard let data = try? Data(contentsOf: file),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.device == device, record.path == path else { return nil }
        return record.rows
    }

    static func save(directory: URL, device: String, path: String, rows: [FolderSnapshot]) throws {
        let file = fileURL(directory: directory, device: device, path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let record = Record(device: device, path: path, rows: rows)
        let data = try JSONEncoder().encode(record)
        try data.write(to: file, options: .atomic)
    }

    static let deviceDefaultsKey = "phone-station.folder-device"

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Phone Station/folders", isDirectory: true)
    }

    static func deviceKey(device: String?, endpoint: String) -> String {
        if let device, !device.isEmpty { return device }
        return endpoint
    }

    /// Offline relaunch has no serial. The last device key still finds that phone's lists.
    static func resolvedDevice(device: String?, endpoint: String) -> String {
        if let device, !device.isEmpty { return device }
        if let saved = UserDefaults.standard.string(forKey: deviceDefaultsKey), !saved.isEmpty { return saved }
        return endpoint
    }

    static func rememberDevice(_ device: String) {
        guard !device.isEmpty else { return }
        UserDefaults.standard.set(device, forKey: deviceDefaultsKey)
    }

    static func fileURL(directory: URL, device: String, path: String) -> URL {
        var hasher = SHA256()
        hasher.update(data: Data(device.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: Data(path.utf8))
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + ".json")
    }
}
