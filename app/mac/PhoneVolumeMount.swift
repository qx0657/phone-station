import Combine
import Darwin
import Foundation

enum VolumeFailure: Error, LocalizedError {
    case offline
    case missing
    var errorDescription: String? {
        switch self {
        case .offline: return "手机未连接"
        case .missing: return "没有这个文件"
        }
    }
}

/// The Finder volume and the file page use the same list, read, write, move and delete calls.
final class StationPhoneStore: PhoneVolumeStore {
    weak var station: Station?
    private let chunk = 32 * 1024

    func children(of phonePath: String) async throws -> [PhoneVolumeEntry] {
        let (station, route, endpoint) = try await context()
        let entries = try await PhoneDirectory.list(folder: phonePath, serial: route.device, endpoint: endpoint) { offset in
            try await station.libraryCall(route, "files_list", [
                "path": phonePath, "offset": offset, "limit": FileShare.browserPage
            ], timeout: 120)
        }
        return entries.map {
            PhoneVolumeEntry(name: $0.name, directory: $0.directory, size: $0.size, modified: $0.modified)
        }
    }

    func info(at phonePath: String) async throws -> PhoneVolumeEntry? {
        if phonePath == FileShare.phoneHome {
            return PhoneVolumeEntry(name: "手机存储", directory: true, size: 0, modified: 0)
        }
        let (station, route, _) = try await context()
        do {
            let reply = try await station.libraryCall(route, "files_stat", ["path": phonePath])
            guard reply["path"] as? String == phonePath, let type = reply["type"] as? String else { return nil }
            let size = (reply["size"] as? NSNumber)?.int64Value ?? 0
            let modified = (reply["mtime"] as? NSNumber)?.int64Value ?? 0
            return PhoneVolumeEntry(name: (phonePath as NSString).lastPathComponent,
                                     directory: type == "directory", size: size, modified: modified)
        } catch {
            if error.localizedDescription.contains("没有这个文件") { return nil }
            throw error
        }
    }

    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data {
        let (station, route, _) = try await context()
        let count = min(max(length, 1), 65536)
        let reply = try await station.libraryCall(route, "files_read", [
            "action": "bytes", "path": phonePath, "offset": NSNumber(value: offset), "length": count
        ], timeout: 60)
        guard let hex = reply["hex"] as? String, let data = PhoneBytes.decode(hex) else {
            throw ClipboardRPC.Failure(message: "手机返回的数据不完整")
        }
        return data
    }

    func write(at phonePath: String, data: Data) async throws {
        let (station, route, _) = try await context()
        var version: String?
        if let reply = try? await station.libraryCall(route, "files_stat", ["path": phonePath]),
           reply["targetVersion"] as? String != nil, reply["type"] as? String == "file" {
            version = reply["targetVersion"] as? String
        }
        if data.isEmpty {
            _ = try await writeChunk(station, route, phonePath, Data(), action: "bytes", version: version)
            return
        }
        var offset = 0
        var action = "bytes"
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            version = try await writeChunk(station, route, phonePath, data.subdata(in: offset..<end), action: action, version: version)
            action = "append-bytes"
            offset = end
        }
    }

    func remove(at phonePath: String) async throws {
        let (station, route, _) = try await context()
        do {
            let stat = try await station.libraryStat(route, path: phonePath)
            _ = try await station.libraryCall(route, "trash_put", ["path": phonePath, "targetVersion": stat.version])
        } catch {
            if error.localizedDescription.contains("没有这个文件") { return }
            throw error
        }
    }

    func move(from: String, to: String) async throws {
        let (station, route, _) = try await context()
        let stat = try await station.libraryStat(route, path: from)
        _ = try await station.libraryCall(route, "files_manage", [
            "action": "move", "path": from, "to": to, "targetVersion": stat.version
        ])
    }

    func mkdir(at phonePath: String) async throws {
        let (station, route, _) = try await context()
        _ = try await station.libraryCall(route, "files_manage", ["action": "mkdir", "path": phonePath])
    }

    private func context() async throws -> (Station, WorkstationReadRoute, AdbDeviceStream.Endpoint?) {
        try await MainActor.run {
            guard let station else { throw VolumeFailure.offline }
            let route = station.workstationReadRoute
            guard route.available else { throw VolumeFailure.offline }
            return (station, route, AdbDeviceStream.Endpoint.configured(ProcessInfo.processInfo.environment))
        }
    }

    private func writeChunk(_ station: Station, _ route: WorkstationReadRoute, _ path: String, _ data: Data,
                            action: String, version: String?) async throws -> String? {
        var args: [String: Any] = ["action": action, "path": path, "hex": PhoneBytes.hex(data)]
        if action == "append-bytes" {
            guard let version else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
            args["targetVersion"] = version
        } else if let version {
            args["targetVersion"] = version
        }
        let reply = try await station.libraryCall(route, "files_write", args, timeout: 120)
        return reply["targetVersion"] as? String ?? version
    }
}

/// Loopback WebDAV on 127.0.0.1. The file page keeps working when this volume is absent.
@MainActor
final class PhoneVolumeController: ObservableObject {
    @Published private(set) var root: URL?
    private let store = StationPhoneStore()
    private var server: PhoneVolumeServer?
    private var mountedName: String?
    private var failedName: String?
    private var generation = 0
    private var watch = Set<AnyCancellable>()
    private weak var station: Station?
    private let blocked = ["手机未连接", "正在连接手机…", "手机工位已暂停"]

    func attach(_ station: Station) {
        self.station = station
        store.station = station
        station.mcp.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.sync() }
        }.store(in: &watch)
        station.link.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.sync() }
        }.store(in: &watch)
        sync()
    }

    func retry() {
        failedName = nil
        sync()
    }

    func stop() {
        generation += 1
        let server = self.server
        let root = self.root
        self.server = nil
        self.root = nil
        self.mountedName = nil
        server?.stop()
        if let root { PhoneVolumeMount.unmount(root) }
    }

    private func sync() {
        guard let station else { return }
        switch station.workstationConnection.phase {
        case .offline, .paused:
            if server != nil || root != nil { stop() }
            return
        case .checking:
            // A status refresh says 「正在连接」without dropping the phone. Keep the volume.
            return
        case .online:
            break
        }
        let raw = station.workstationDeviceName
        if blocked.contains(raw) { return }
        // The headline falls back to 「已配对手机」between model reads. Don't remount onto a dead port.
        let name = raw == "已配对手机" && mountedName != nil && mountedName != "已配对手机" ? mountedName! : raw
        if mountedName == name, server != nil { return }
        if failedName == name { return }
        start(name)
    }

    private func start(_ name: String) {
        generation += 1
        let token = generation
        server?.stop()
        if let root { PhoneVolumeMount.unmount(root) }
        server = nil
        root = nil
        mountedName = name
        do {
            let started = try PhoneVolumeServer(store: store)
            server = started
            let port = started.port
            Task.detached {
                let mounted = PhoneVolumeMount.mount(name: name, port: port)
                await MainActor.run { [weak self] in
                    guard let self, token == self.generation else {
                        started.stop()
                        if let mounted { PhoneVolumeMount.unmount(mounted) }
                        return
                    }
                    if let mounted {
                        self.root = mounted
                        self.failedName = nil
                    } else {
                        started.stop()
                        if self.server === started { self.server = nil }
                        self.failedName = name
                    }
                }
            }
        } catch {
            failedName = name
        }
    }
}

enum PhoneVolumeMount {
    static func node(named name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Phone Station/Volumes", isDirectory: true)
            .appendingPathComponent(safe, isDirectory: true)
    }

    static func mount(name: String, port: UInt16) -> URL? {
        let node = node(named: name)
        do { try FileManager.default.createDirectory(at: node, withIntermediateDirectories: true) } catch { return nil }
        // A previous name can still be mounted on a port this process already closed.
        if let kids = try? FileManager.default.contentsOfDirectory(at: node.deletingLastPathComponent(), includingPropertiesForKeys: nil) {
            for kid in kids { unmount(kid) }
        }
        unmount(node)
        let ok = run("/sbin/mount_webdav", ["-S", "-v", name, "http://127.0.0.1:\(port)/", node.path])
        return ok ? node : nil
    }

    static func unmount(_ node: URL) {
        _ = run("/sbin/umount", [node.path])
    }

    private static func run(_ launch: String, _ args: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

/// One HTTP/1.1 listener. Requests are answered one at a time so a listing cannot overlap a write.
final class PhoneVolumeServer: @unchecked Sendable {
    let port: UInt16
    private let store: PhoneVolumeStore
    private let handler = PhoneVolumeHandler()
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var clients: [Int32] = []
    private var stopped = false
    private let callLock = NSLock()

    init(store: PhoneVolumeStore) throws {
        self.store = store
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw VolumeFailure.offline }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw VolumeFailure.offline
        }
        var got = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else {
            close(fd)
            throw VolumeFailure.offline
        }
        listenFD = fd
        port = UInt16(bigEndian: got.sin_port)
        DispatchQueue.global(qos: .userInitiated).async { self.acceptLoop() }
    }

    func stop() {
        lock.lock()
        stopped = true
        let fd = listenFD
        let open = clients
        listenFD = -1
        clients = []
        lock.unlock()
        if fd >= 0 { close(fd) }
        for client in open { close(client) }
    }

    private func acceptLoop() {
        while !isStopped {
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(self.listenFD, $0, &length) }
            }
            if client < 0 { break }
            var yes: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            var wait = timeval(tv_sec: 120, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            lock.lock()
            clients.append(client)
            lock.unlock()
            DispatchQueue.global(qos: .userInitiated).async { self.serve(client) }
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func serve(_ fd: Int32) {
        defer {
            close(fd)
            lock.lock()
            clients.removeAll { $0 == fd }
            lock.unlock()
        }
        while !isStopped {
            guard let incoming = readRequest(fd) else { return }
            callLock.lock()
            let keep = handle(fd, incoming)
            callLock.unlock()
            if !keep || incoming.close { return }
        }
    }

    /// One phone call at a time. The caller holds `callLock`.
    private func handle(_ fd: Int32, _ incoming: Incoming) -> Bool {
        if incoming.method == "GET" {
            var head = incoming
            head.method = "HEAD"
            let probe = ask(head.request)
            if !write(fd, probe, includeBody: false) { return false }
            if probe.status == 200 || probe.status == 206 {
                if !streamBody(fd, incoming.request, probe) { return false }
            }
            return true
        }
        let response = ask(incoming.request)
        return write(fd, response, includeBody: true)
    }

    private func ask(_ request: PhoneVolumeRequest) -> PhoneVolumeResponse {
        let box = ResponseBox()
        let done = DispatchSemaphore(value: 0)
        Task {
            box.value = await self.handler.respond(request, store: self.store)
            done.signal()
        }
        done.wait()
        return box.value ?? PhoneVolumeResponse(status: 502, headers: [:], body: Data())
    }

    private func streamBody(_ fd: Int32, _ request: PhoneVolumeRequest, _ probe: PhoneVolumeResponse) -> Bool {
        guard let phone = PhoneVolumeHandler.phonePath(web: request.path),
              let length = Int64(probe.headers["Content-Length"] ?? ""), length > 0 else { return true }
        let start = contentStart(probe.headers["Content-Range"]) ?? 0
        var offset = start
        var left = length
        while left > 0 {
            let count = Int(min(Int64(65536), left))
            let part: Data
            do {
                let read = try awaitRead(phone, offset, count)
                part = read.count > count ? read.prefix(count) : read
            } catch { return false }
            if part.isEmpty { return false }
            if !send(fd, part) { return false }
            offset += Int64(part.count)
            left -= Int64(part.count)
        }
        return true
    }

    private func awaitRead(_ path: String, _ offset: Int64, _ length: Int) throws -> Data {
        let box = DataBox()
        let done = DispatchSemaphore(value: 0)
        Task {
            do { box.value = try await self.store.read(at: path, offset: offset, length: length) }
            catch { box.error = error }
            done.signal()
        }
        done.wait()
        if let error = box.error { throw error }
        return box.value ?? Data()
    }

    private func contentStart(_ header: String?) -> Int64? {
        guard let header else { return nil }
        let bytes = header.split(separator: " ").last.map(String.init) ?? header
        let start = bytes.split(separator: "-").first.map(String.init) ?? ""
        return Int64(start)
    }

    private func write(_ fd: Int32, _ response: PhoneVolumeResponse, includeBody: Bool) -> Bool {
        var text = "HTTP/1.1 \(response.status) \(reason(response.status))\r\n"
        var headers = response.headers
        if includeBody, headers["Content-Length"] == nil {
            headers["Content-Length"] = String(response.body.count)
        }
        headers["Connection"] = "keep-alive"
        for (key, value) in headers { text += "\(key): \(value)\r\n" }
        text += "\r\n"
        guard send(fd, Data(text.utf8)) else { return false }
        if includeBody, !response.body.isEmpty { return send(fd, response.body) }
        return true
    }

    private func send(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return true }
            var sent = 0
            while sent < data.count {
                let wrote = Darwin.send(fd, base.advanced(by: sent), data.count - sent, 0)
                if wrote <= 0 { return false }
                sent += wrote
            }
            return true
        }
    }

    private func readRequest(_ fd: Int32) -> Incoming? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var split = 0
        while data.count < 64 * 1024 {
            if let range = data.range(of: Data("\r\n\r\n".utf8)) {
                split = range.upperBound
                break
            }
            let count = recv(fd, &buffer, buffer.count, 0)
            if count <= 0 { return nil }
            data.append(buffer, count: count)
        }
        guard split > 0 else { return nil }
        let headerText = String(data: data.prefix(split), encoding: .isoLatin1) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where line.contains(":") {
            let pair = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            headers[pair[0].trimmingCharacters(in: .whitespaces).lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
        }
        let method = String(parts[0])
        var path = String(parts[1])
        if path.hasPrefix("http://") || path.hasPrefix("https://"),
           let encoded = URLComponents(string: path)?.percentEncodedPath, !encoded.isEmpty {
            path = encoded
        }
        if let query = path.firstIndex(of: "?") { path = String(path[..<query]) }
        let expect = headers["expect"]?.lowercased().contains("100") == true
        if expect {
            _ = send(fd, Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
        }
        let advertised = Int(headers["content-length"] ?? "") ?? 0
        if advertised > 64 * 1024 * 1024 {
            _ = write(fd, PhoneVolumeResponse(status: 413, headers: [:], body: Data()), includeBody: true)
            return nil
        }
        var body = Data(data.dropFirst(split))
        while body.count < advertised {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count <= 0 { return nil }
            body.append(buffer, count: count)
        }
        if body.count > advertised { body = body.prefix(advertised) }
        let destination = headers["destination"].flatMap(Self.destinationPath)
        let close = headers["connection"]?.lowercased() == "close" || parts.count > 2 && parts[2].hasPrefix("HTTP/1.0") && headers["connection"]?.lowercased() != "keep-alive"
        return Incoming(method: method, path: path, depth: headers["depth"] ?? "1",
                        range: headers["range"], destination: destination, body: body, close: close)
    }

    private static func destinationPath(_ header: String) -> String? {
        let value = header.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("/") { return value.split(separator: "?").first.map(String.init) }
        if let parts = URLComponents(string: value), !parts.percentEncodedPath.isEmpty { return parts.percentEncodedPath }
        return nil
    }

    private func reason(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 207: return "Multi-Status"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 413: return "Payload Too Large"
        default: return "Error"
        }
    }
}

private struct Incoming {
    var method: String
    var path: String
    var depth: String
    var range: String?
    var destination: String?
    var body: Data
    var close: Bool
    var request: PhoneVolumeRequest {
        PhoneVolumeRequest(method: method, path: path, depth: depth, range: range, destination: destination, body: body)
    }
}

private final class ResponseBox: @unchecked Sendable {
    var value: PhoneVolumeResponse?
}

private final class DataBox: @unchecked Sendable {
    var value: Data?
    var error: Error?
}
