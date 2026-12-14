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
        store.dirs.insert("/storage/emulated/0/Download")
        store.dirs.insert(camera)
        store.files[camera + "/wide.jpg"] = Data(repeating: 7, count: 100)
        store.files[camera + "/.DS_Store"] = Data("junk".utf8)
        let handler = PhoneVolumeHandler()

        let listed = await handler.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/DCIM/Camera", depth: "1"), store: store)
        let xml = String(decoding: listed.body, as: UTF8.self)
        precondition(listed.status == 207)
        precondition(xml.contains("wide.jpg"))
        precondition(!xml.contains(".DS_Store"))
        precondition(xml.contains("<D:getcontentlength>100</D:getcontentlength>"))
        precondition(xml.contains("getlastmodified"))
        precondition(!xml.contains("appledoubleheader"))
        precondition(store.reads.isEmpty)

        let counted = CountingVolume(inner: store)
        let cached = PhoneVolumeHandler()
        let again = await cached.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/DCIM/Camera", depth: "1"), store: counted)
        precondition(again.status == 207)
        precondition(counted.childPaths == [camera])
        precondition(counted.infoPaths == [camera])
        let child = await cached.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/DCIM/Camera/wide.jpg", depth: "0"), store: counted)
        precondition(child.status == 207)
        precondition(String(decoding: child.body, as: UTF8.self).contains("wide.jpg"))
        precondition(counted.infoPaths == [camera], "child property read called \(counted.infoPaths)")
        let cachedHead = await cached.respond(PhoneVolumeRequest(method: "HEAD", path: "/DCIM/Camera/wide.jpg"), store: counted)
        precondition(cachedHead.status == 200 && cachedHead.headers["Content-Length"] == "100")
        precondition(counted.infoPaths == [camera])
        let appleFind = await cached.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/DCIM/Camera/._wide.jpg", depth: "0"), store: counted)
        precondition(appleFind.status == 404)
        precondition(counted.infoPaths == [camera])
        let quotaBody = Data("<?xml version=\"1.0\" encoding=\"utf-8\"?><D:propfind xmlns:D=\"DAV:\"><D:prop><D:quota-available-bytes/><D:quota-used-bytes/><D:quota/><D:quotaused/></D:prop></D:propfind>".utf8)
        let beforeChildren = counted.childPaths.count
        let quota = await cached.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/", depth: "0", body: quotaBody), store: counted)
        let quotaXML = String(decoding: quota.body, as: UTF8.self)
        precondition(quota.status == 207)
        precondition(quotaXML.contains("quota-available-bytes"))
        precondition(!quotaXML.contains("<D:href>/DCIM/</D:href>"))
        precondition(quota.headers["Content-Length"] == String(quota.body.count))
        precondition(counted.childPaths.count == beforeChildren, "depth 0 quota probe listed children")
        let readdirBody = Data("<?xml version=\"1.0\" encoding=\"utf-8\"?><D:propfind xmlns:D=\"DAV:\"><D:prop><D:getlastmodified/><D:getcontentlength/><D:creationdate/><D:resourcetype/></D:prop></D:propfind>".utf8)
        let listedRoot = await cached.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/", depth: "1", body: readdirBody), store: counted)
        let rootXML = String(decoding: listedRoot.body, as: UTF8.self)
        precondition(listedRoot.status == 207)
        precondition(listedRoot.headers["Content-Length"] == String(listedRoot.body.count))
        precondition(rootXML.contains("<D:displayname>DCIM</D:displayname>"))
        precondition(rootXML.contains("<D:displayname>Download</D:displayname>"))
        let rootHref = rootXML.range(of: "<D:href>/</D:href>")
        let downloadHref = rootXML.range(of: "<D:href>/Download/</D:href>")
        let dcimHref = rootXML.range(of: "<D:href>/DCIM/</D:href>")
        precondition(rootHref != nil && downloadHref != nil && dcimHref != nil)
        precondition(rootHref!.lowerBound < downloadHref!.lowerBound && rootHref!.lowerBound < dcimHref!.lowerBound)
        precondition(rootXML.contains("<D:collection/>"))
        precondition(!rootXML.contains("http://"))
        precondition(counted.childPaths.contains("/storage/emulated/0"), "depth 1 did not list the root")
        let quotaListed = await cached.respond(PhoneVolumeRequest(method: "PROPFIND", path: "/", depth: "1", body: quotaBody), store: counted)
        precondition(String(decoding: quotaListed.body, as: UTF8.self).contains("<D:href>/DCIM/</D:href>"))

        let closed = ClosedVolume()
        let failed = await PhoneVolumeHandler().respond(PhoneVolumeRequest(method: "PROPFIND", path: "/DCIM", depth: "1"), store: closed)
        precondition(failed.status == 503, "timed out listing status \(failed.status)")
        precondition(failed.headers["Content-Length"] == "0")
        precondition(!String(decoding: failed.body, as: UTF8.self).contains("wide.jpg"))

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

        let socketServer = try PhoneVolumeServer(store: store, timeout: 2)
        defer { socketServer.stop() }
        let socketReply = exchange(port: socketServer.port, method: "PROPFIND", path: "/", timeout: 2)
        precondition(socketReply.status == 207, "socket propfind \(socketReply.status)")
        precondition(socketReply.text.contains("Connection: keep-alive"))
        precondition(socketReply.text.contains("<D:href>/</D:href>"))
        precondition(socketReply.text.contains("<D:href>/DCIM/</D:href>"))
        precondition(socketReply.text.contains("<D:href>/Download/</D:href>"))
        let marked = socketReply.text.replacingOccurrences(of: "\r\n", with: "\n")
        let pieces = marked.split(separator: "\n\n", maxSplits: 1, omittingEmptySubsequences: false)
        precondition(pieces.count == 2)
        let lengthLine = pieces[0].split(separator: "\n").first { $0.hasPrefix("Content-Length:") }
        let length = Int(lengthLine?.split(separator: " ").last ?? "")
        precondition(length == pieces[1].unicodeScalars.count, "Content-Length \(String(describing: length)) body \(pieces[1].unicodeScalars.count)")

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
        do {
            let refused = try PhoneVolumeServer(store: store, timeout: 0.2, listenPort: 1)
            refused.stop()
            preconditionFailure("a privileged port must not mount")
        } catch is PhoneVolumeUnavailable {}
        socketServer.stop()
        socketServer.stop()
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
            var collected = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while collected.count < 64 * 1024 {
                let count = recv(fd, &buffer, buffer.count, 0)
                if count <= 0 { break }
                collected.append(buffer, count: count)
                if let end = collected.range(of: Data("\r\n\r\n".utf8)) {
                    let header = String(data: collected.prefix(end.lowerBound), encoding: .isoLatin1) ?? ""
                    let line = header.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                    let length = Int(line?.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                    if collected.count >= end.upperBound + length { break }
                }
            }
            text = String(data: collected, encoding: .isoLatin1) ?? ""
            status = Int(text.split(separator: " ").dropFirst().first ?? "") ?? 0
            done.signal()
        }
        precondition(done.wait(timeout: .now() + timeout + 0.5) == .success, "\(method) blocked the caller")
        return (status, text)
    }
}

/// A directory list is remembered. A later property read of a child must not stat the phone.
private final class CountingVolume: PhoneVolumeStore {
    let inner: MemoryVolume
    var infoPaths: [String] = []
    var childPaths: [String] = []
    init(inner: MemoryVolume) { self.inner = inner }
    func children(of phonePath: String) async throws -> [PhoneVolumeEntry] {
        childPaths.append(phonePath)
        return try await inner.children(of: phonePath)
    }
    func info(at phonePath: String) async throws -> PhoneVolumeEntry? {
        infoPaths.append(phonePath)
        if phonePath.hasSuffix("/wide.jpg") { throw CancellationError() }
        return try await inner.info(at: phonePath)
    }
    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data {
        try await inner.read(at: phonePath, offset: offset, length: length)
    }
    func write(at phonePath: String, data: Data) async throws { try await inner.write(at: phonePath, data: data) }
    func remove(at phonePath: String) async throws { try await inner.remove(at: phonePath) }
    func move(from: String, to: String) async throws { try await inner.move(from: from, to: to) }
    func mkdir(at phonePath: String) async throws { try await inner.mkdir(at: phonePath) }
}

/// The directory is known and the child list never arrives. The listing response still finishes.
private final class ClosedVolume: PhoneVolumeStore {
    func children(of phonePath: String) async throws -> [PhoneVolumeEntry] { throw CancellationError() }
    func info(at phonePath: String) async throws -> PhoneVolumeEntry? {
        guard phonePath.hasSuffix("/DCIM") else { return nil }
        return PhoneVolumeEntry(name: "DCIM", directory: true, size: 0, modified: 0)
    }
    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data { Data() }
    func write(at phonePath: String, data: Data) async throws {}
    func remove(at phonePath: String) async throws {}
    func move(from: String, to: String) async throws {}
    func mkdir(at phonePath: String) async throws {}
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
