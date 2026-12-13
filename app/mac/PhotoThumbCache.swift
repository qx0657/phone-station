import CryptoKit
import Foundation

/// Disk cache for one photo thumbnail. The file name is the SHA-256 of path, mtime, and size.
enum PhotoThumbCache {
    struct Key: Hashable {
        var path: String
        var modified: Int64
        var bytes: Int64
    }

    static func folder(endpoint: String, device: String?) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let owner = SHA256.hash(data: Data((endpoint + "\u{0}" + (device ?? "")).utf8))
        let name = owner.map { String(format: "%02x", $0) }.joined()
        return base.appendingPathComponent("PhoneStation/thumbnails", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }

    static func fileName(for key: Key) -> String {
        let raw = Data((key.path + "\u{0}" + String(key.modified) + "\u{0}" + String(key.bytes)).utf8)
        let digest = SHA256.hash(data: raw)
        return digest.map { String(format: "%02x", $0) }.joined() + ".thumb"
    }

    static func store(data: Data, mime: String, key: Key, directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = ["mime": mime, "base64": data.base64EncodedString()]
        let encoded = try JSONSerialization.data(withJSONObject: payload)
        try encoded.write(to: directory.appendingPathComponent(fileName(for: key)), options: .atomic)
    }

    static func load(key: Key, directory: URL) -> (data: Data, mime: String)? {
        let url = directory.appendingPathComponent(fileName(for: key))
        guard let raw = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: raw) as? [String: String],
              let mime = object["mime"], !mime.isEmpty,
              let encoded = object["base64"],
              let data = Data(base64Encoded: encoded), !data.isEmpty else { return nil }
        return (data, mime)
    }

    /// Keep thumbnails that arrived inside a media page, keyed by that item's path, mtime, and size.
    static func absorb(_ rows: [[String: Any]], directory: URL) {
        for row in rows {
            guard let path = row["path"] as? String,
                  let modified = (row["modified"] as? NSNumber)?.int64Value,
                  let bytes = (row["bytes"] as? NSNumber)?.int64Value,
                  let thumb = row["thumbnail"] as? [String: Any],
                  thumb["decoded"] as? Bool == true,
                  let mime = thumb["mime"] as? String,
                  let encoded = thumb["base64"] as? String,
                  let data = Data(base64Encoded: encoded), !data.isEmpty else { continue }
            try? store(data: data, mime: mime, key: Key(path: path, modified: modified, bytes: bytes), directory: directory)
        }
    }
}

/// A second load of the same path, mtime, and size reads the disk cache and does not call the phone.
struct PhotoThumbnailFetch {
    var directory: URL
    var call: (_ name: String, _ arguments: [String: Any]) async throws -> [String: Any]

    func load(path: String, modified: Int64, bytes: Int64) async throws -> (data: Data, mime: String)? {
        let key = PhotoThumbCache.Key(path: path, modified: modified, bytes: bytes)
        if let cached = PhotoThumbCache.load(key: key, directory: directory) {
            return cached
        }
        let reply = try await call("media_thumbnail", ["path": path, "format": "jpeg"])
        guard (reply["path"] as? String).map({ $0 == path }) != false,
              reply["decoded"] as? Bool == true,
              let mime = reply["mime"] as? String, ["image/jpeg", "image/png"].contains(mime),
              let encoded = (reply["base64"] ?? reply["png"]) as? String,
              encoded.utf8.count <= 700_000,
              let data = Data(base64Encoded: encoded), !data.isEmpty else { return nil }
        try? PhotoThumbCache.store(data: data, mime: mime, key: key, directory: directory)
        return (data, mime)
    }
}
