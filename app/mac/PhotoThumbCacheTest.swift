import Foundation

@main
enum PhotoThumbCacheTest {
    static func main() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { try await run() }
            catch { fatalError(String(describing: error)) }
            done.signal()
        }
        done.wait()
    }

    private static func run() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("photo-thumbs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])
        let encoded = jpeg.base64EncodedString()
        let path = "/storage/emulated/0/DCIM/Camera/a.jpg"
        var calls = 0
        let fetch = PhotoThumbnailFetch(directory: directory) { name, args in
            calls += 1
            precondition(name == "media_thumbnail")
            precondition(args["format"] as? String == "jpeg")
            precondition(args["path"] as? String == path)
            return ["path": path, "decoded": true, "mime": "image/jpeg", "base64": encoded]
        }
        PhotoThumbCache.absorb([
            ["path": path, "modified": 5, "bytes": 9, "name": "a.jpg",
             "thumbnail": ["decoded": true, "mime": "image/jpeg", "base64": encoded, "source": "system"]]
        ], directory: directory)
        let embedded = try await fetch.load(path: path, modified: 5, bytes: 9)
        precondition(embedded?.data == jpeg && embedded?.mime == "image/jpeg")
        let again = try await fetch.load(path: path, modified: 5, bytes: 9)
        precondition(again?.data == jpeg)
        precondition(calls == 0, "a page thumbnail already on disk must not call the phone")
        let changed = try await fetch.load(path: path, modified: 6, bytes: 9)
        precondition(changed?.data == jpeg)
        precondition(calls == 1, "a changed mtime still asks the phone once")
        let cached = try await fetch.load(path: path, modified: 6, bytes: 9)
        precondition(cached?.data == jpeg)
        precondition(calls == 1, "the second load of an unchanged photo does not call the phone")
        let key = PhotoThumbCache.Key(path: path, modified: 6, bytes: 9)
        precondition(PhotoThumbCache.fileName(for: key).count == 64 + ".thumb".count)
        precondition(PhotoThumbCache.fileName(for: key) != PhotoThumbCache.fileName(for: PhotoThumbCache.Key(path: path, modified: 5, bytes: 9)))
        print("PhotoThumbCacheTest ok")
    }
}
