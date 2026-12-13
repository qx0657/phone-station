import Foundation

private final class MemoryVolume: PhoneVolumeStore {
    var files: [String: Data] = [:]
    var dirs: Set<String> = ["/storage/emulated/0"]
    var reads: [(String, Int64, Int)] = []
    var writes: [String] = []
    func children(of phonePath: String) async throws -> [PhoneVolumeEntry] {
        let prefix = phonePath == "/storage/emulated/0" ? phonePath + "/" : phonePath + "/"
        var names = Set<String>()
        for path in files.keys where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count)
            if let name = rest.split(separator: "/").first { names.insert(String(name)) }
        }
        for path in dirs where path.hasPrefix(prefix) && path != phonePath {
            let rest = path.dropFirst(prefix.count)
            if let name = rest.split(separator: "/").first { names.insert(String(name)) }
        }
        return names.sorted().map { name in
            let path = prefix + name
            if let data = files[path] {
                return PhoneVolumeEntry(name: name, directory: false, size: Int64(data.count), modified: 1_000)
            }
            return PhoneVolumeEntry(name: name, directory: true, size: 0, modified: 1_000)
        }
    }
    func info(at phonePath: String) async throws -> PhoneVolumeEntry? {
        if dirs.contains(phonePath) {
            return PhoneVolumeEntry(name: (phonePath as NSString).lastPathComponent, directory: true, size: 0, modified: 1_000)
        }
        guard let data = files[phonePath] else { return nil }
        return PhoneVolumeEntry(name: (phonePath as NSString).lastPathComponent, directory: false, size: Int64(data.count), modified: 2_000)
    }
    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data {
        reads.append((phonePath, offset, length))
        guard let data = files[phonePath], offset >= 0, offset <= Int64(data.count) else { return Data() }
        let start = Int(offset)
        let end = min(data.count, start + length)
        return data.subdata(in: start..<end)
    }
    func write(at phonePath: String, data: Data) async throws { writes.append(phonePath); files[phonePath] = data }
    func remove(at phonePath: String) async throws { files[phonePath] = nil; dirs.remove(phonePath) }
    func move(from: String, to: String) async throws {
        if let data = files.removeValue(forKey: from) { files[to] = data }
        if dirs.remove(from) != nil { dirs.insert(to) }
    }
    func mkdir(at phonePath: String) async throws { dirs.insert(phonePath) }
}

@main
enum PhoneVolumeTest {
    static func main() async {
        let store = MemoryVolume()
        let camera = "/storage/emulated/0/DCIM/Camera"
        store.dirs.insert("/storage/emulated/0/DCIM")
        store.dirs.insert(camera)
        store.files[camera + "/wide.jpg"] = Data(repeating: 7, count: 100)
        store.files[camera + "/.DS_Store"] = Data("junk".utf8)
        let handler = PhoneVolumeHandler()

        let listed = await handler.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/DCIM/Camera", depth: "1"), store: store)
        let xml = String(decoding: listed.body, as: UTF8.self)
        precondition(listed.status == 207)
        precondition(xml.contains("wide.jpg"))
        precondition(!xml.contains(".DS_Store"))
        precondition(store.reads.isEmpty)

        let ranged = await handler.respond(PhoneVolumeRequest(method: "GET", path: "/DCIM/Camera/wide.jpg", range: "bytes=10-19"), store: store)
        precondition(ranged.status == 206)
        precondition(ranged.body == Data(repeating: 7, count: 10))
        precondition(store.reads.count == 1 && store.reads[0].0 == camera + "/wide.jpg" && store.reads[0].1 == 10 && store.reads[0].2 == 10)

        let head = await handler.respond(PhoneVolumeRequest(method: "HEAD", path: "/DCIM/Camera/wide.jpg"), store: store)
        precondition(head.status == 200 && head.body.isEmpty && head.headers["Content-Length"] == "100")
        precondition(store.reads.count == 1)

        let junk = await handler.respond(PhoneVolumeRequest(method: "PUT", path: "/DCIM/Camera/.DS_Store", body: Data("no".utf8)), store: store)
        precondition(junk.status == 204 && store.writes.isEmpty)
        let apple = await handler.respond(PhoneVolumeRequest(method: "PUT", path: "/DCIM/Camera/._wide.jpg", body: Data("no".utf8)), store: store)
        precondition(apple.status == 204 && store.writes.isEmpty)
        let part = await handler.respond(PhoneVolumeRequest(method: "MKCOL", path: "/DCIM/Camera/note.part"), store: store)
        precondition(part.status == 201 && !store.dirs.contains(camera + "/note.part"))

        let put = await handler.respond(PhoneVolumeRequest(method: "PUT", path: "/DCIM/note.txt", body: Data("hi".utf8)), store: store)
        precondition(put.status == 201 && store.files["/storage/emulated/0/DCIM/note.txt"] == Data("hi".utf8))
        let moved = await handler.respond(PhoneVolumeRequest(method: "MOVE", path: "/DCIM/note.txt", destination: "/DCIM/Camera/note.txt"), store: store)
        precondition(moved.status == 204 && store.files[camera + "/note.txt"] == Data("hi".utf8))

        let locked = await handler.respond(PhoneVolumeRequest(method: "LOCK", path: "/DCIM/Camera/note.txt"), store: store)
        precondition(locked.status == 200 && String(decoding: locked.body, as: UTF8.self).contains("opaquelocktoken:"))
        let options = await handler.respond(PhoneVolumeRequest(method: "OPTIONS", path: "/"), store: store)
        precondition(options.headers["DAV"] == "1, 2")
        precondition(PhoneVolumeHandler.phonePath(web: "/Android/data") == nil)
        precondition(PhoneVolumeHandler.phonePath(web: "/") == "/storage/emulated/0")
        print("PhoneVolumeTest ok")
    }
}
