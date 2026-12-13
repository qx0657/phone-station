import Darwin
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
    static func main() async throws {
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

        let silent = SilentVolume()
        let server = try PhoneVolumeServer(store: silent, timeout: 0.4)
        defer { server.stop() }
        let lockReply = exchange(port: server.port, method: "LOCK", path: "/DCIM/Camera/note.txt", timeout: 2)
        precondition(lockReply.status == 200, "lock status \(lockReply.status)")
        let started = Date()
        let propfind = exchange(port: server.port, method: "PROPFIND", path: "/DCIM/Camera", timeout: 2)
        let elapsed = Date().timeIntervalSince(started)
        precondition(propfind.status == 503, "propfind status \(propfind.status) body \(propfind.text)")
        precondition(propfind.text.contains("Content-Length"), "propfind was not a finished response")
        precondition(elapsed < 1.5, "propfind waited \(elapsed)s")
        let headReply = exchange(port: server.port, method: "HEAD", path: "/DCIM/Camera/wide.jpg", timeout: 2)
        precondition(headReply.status == 503, "head status \(headReply.status)")
        print("PhoneVolumeTest ok")
    }

    /// A raw socket. This test never mounts a volume and never calls FileManager.
    private static func exchange(port: UInt16, method: String, path: String, timeout: TimeInterval) -> (status: Int, text: String) {
        let done = DispatchSemaphore(value: 0)
        var status = 0
        var text = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            precondition(fd >= 0)
            defer { close(fd) }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var wait = timeval(tv_sec: Int(timeout), tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            precondition(connected == 0)
            let request = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nDepth: 1\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            let sent = request.withCString { Darwin.send(fd, $0, strlen($0), 0) }
            precondition(sent > 0)
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = recv(fd, &buffer, buffer.count, 0)
            text = count > 0 ? String(bytes: buffer.prefix(count), encoding: .isoLatin1) ?? "" : ""
            status = Int(text.split(separator: " ").dropFirst().first ?? "") ?? 0
            done.signal()
        }
        precondition(done.wait(timeout: .now() + timeout + 0.5) == .success, "\(method) blocked the caller")
        return (status, text)
    }
}

/// The phone never answers. The server must still finish the HTTP response.
private final class SilentVolume: PhoneVolumeStore {
    private func stall() async throws -> Never {
        try await Task.sleep(nanoseconds: 60_000_000_000)
        throw CancellationError()
    }
    func children(of phonePath: String) async throws -> [PhoneVolumeEntry] { try await stall() }
    func info(at phonePath: String) async throws -> PhoneVolumeEntry? { try await stall() }
    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data { try await stall() }
    func write(at phonePath: String, data: Data) async throws { try await stall() }
    func remove(at phonePath: String) async throws { try await stall() }
    func move(from: String, to: String) async throws { try await stall() }
    func mkdir(at phonePath: String) async throws { try await stall() }
}
