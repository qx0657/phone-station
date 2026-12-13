import Foundation

@main
enum AppIconCacheTest {
    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("app-icons-\(UUID().uuidString)", isDirectory: true)
        let icons = root.appendingPathComponent("icons", isDirectory: true)
        let lists = root.appendingPathComponent("lists", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00])
        try! AppIconCache.store(data: png, package: "com.example.app", version: 3, directory: icons)
        precondition(AppIconCache.load(package: "com.example.app", version: 3, directory: icons) == png)
        precondition(AppIconCache.load(package: "com.example.app", version: 4, directory: icons) == nil, "another version misses")
        precondition(AppIconCache.load(package: "com.other.app", version: 3, directory: icons) == nil, "another package misses")
        precondition(AppIconCache.fileName(package: "../escape", version: 1) == nil)
        let entry = AppListEntry(package: "com.example.app", label: "示例", system: false, enabled: false,
                                  bytes: 12, lastUsed: nil, version: 3, updated: false, guardReason: "")
        let key = AppListCacheKey(endpoint: "http://127.0.0.1:18765", device: "phone-a")
        try! AppListCache.store([entry], key: key, directory: lists)
        precondition(AppListCache.load(key: key, directory: lists) == [entry])
        let other = AppListCacheKey(endpoint: key.endpoint, device: "phone-b")
        precondition(AppListCache.load(key: other, directory: lists) == nil, "another phone misses")
        precondition(AppListCache.fileName(for: key) != AppListCache.fileName(for: other))
        print("AppIconCacheTest ok")
    }
}
