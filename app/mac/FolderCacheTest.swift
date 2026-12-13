import Foundation

@main
enum FolderCacheTest {
    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("folder-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let camera = "/storage/emulated/0/DCIM/Camera"
        let rows = [FolderSnapshot(name: "a.jpg", directory: false, size: 12, modified: 5)]
        try! FolderCache.save(directory: root, device: "PGT", path: camera, rows: rows)
        precondition(FolderCache.load(directory: root, device: "PGT", path: camera) == rows)
        precondition(FolderCache.load(directory: root, device: "OTHER", path: camera) == nil)
        precondition(FolderCache.load(directory: root, device: "PGT", path: camera + "/nope") == nil)
        precondition(FolderCache.deviceKey(device: "PGT", endpoint: "http://x") == "PGT")
        precondition(FolderCache.deviceKey(device: nil, endpoint: "http://x") == "http://x")
        precondition(FolderCache.deviceKey(device: "", endpoint: "http://x") == "http://x")
        print("FolderCacheTest ok")
    }
}
