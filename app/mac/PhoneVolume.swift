import Darwin
import Foundation

/// How long Finder can wait on this process. The phone call is shorter, so the HTTP reply still goes out.
enum PhoneVolumeTiming {
    static let request: TimeInterval = 4
    static let rpc: TimeInterval = 3
}

/// One row the Finder volume can show. Listing never includes file bytes.
struct PhoneVolumeEntry: Equatable {
    var name: String
    var directory: Bool
    var size: Int64
    var modified: Int64
}

struct PhoneVolumeRequest {
    var method: String
    var path: String
    var depth = "1"
    var range: String?
    var destination: String?
    var body = Data()
}

struct PhoneVolumeResponse: Equatable {
    var status: Int
    var headers: [String: String]
    var body: Data
}

/// The file page and the Finder volume call the same operations through this.
protocol PhoneVolumeStore: AnyObject {
    func children(of phonePath: String) async throws -> [PhoneVolumeEntry]
    func info(at phonePath: String) async throws -> PhoneVolumeEntry?
    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data
    func write(at phonePath: String, data: Data) async throws
    func remove(at phonePath: String) async throws
    func move(from: String, to: String) async throws
    func mkdir(at phonePath: String) async throws
}

/// Loopback WebDAV for one phone. Finder metadata never downloads a file body.
final class PhoneVolumeHandler {
    private var locks: [String: String] = [:]
    /// Names already returned by a directory list. Later property reads use this instead of another phone stat.
    private var known: [String: PhoneVolumeEntry] = [:]
    private let chunk = 65536

    func respond(_ request: PhoneVolumeRequest, store: PhoneVolumeStore) async -> PhoneVolumeResponse {
        let method = request.method.uppercased()
        if method == "OPTIONS" { return options() }
        guard let phone = Self.phonePath(web: request.path) else { return status(403) }
        let name = (phone as NSString).lastPathComponent
        let junk = phone != FileShare.phoneHome && FinderJunk.ignored(name)
        do {
            switch method {
            case "PROPFIND":
                if junk { return status(404) }
                return try await propfind(request, phone: phone, store: store)
            case "GET", "HEAD":
                if junk { return status(404) }
                return try await get(request, phone: phone, store: store, head: method == "HEAD")
            case "PUT":
                if junk { return status(204) }
                try await store.write(at: phone, data: request.body)
                noteMutation(phone)
                return status(201)
            case "DELETE":
                if junk { return status(204) }
                try await store.remove(at: phone)
                noteMutation(phone)
                return status(204)
            case "MKCOL":
                if junk { return status(201) }
                try await store.mkdir(at: phone)
                noteMutation(phone)
                return status(201)
            case "MOVE":
                if junk { return status(204) }
                guard let destWeb = request.destination, let dest = Self.phonePath(web: destWeb) else { return status(400) }
                if FinderJunk.ignored((dest as NSString).lastPathComponent) { return status(204) }
                try await store.move(from: phone, to: dest)
                noteMutation(phone)
                noteMutation(dest)
                return status(204)
            case "LOCK":
                let token = "opaquelocktoken:\(UUID().uuidString)"
                locks[phone] = token
                return xml(200, Self.lockXML(token), extra: ["Lock-Token": "<\(token)>"])
            case "UNLOCK":
                locks[phone] = nil
                return status(204)
            default:
                return status(405)
            }
        } catch {
            return status(502)
        }
    }

    /// `/` is the phone's shared storage root. `..`, Android and the trash are refused.
    static func phonePath(web: String) -> String? {
        let decoded = FileShare.pathFromHeader(web) ?? web
        if decoded.contains("..") || decoded.contains("\\") || decoded.contains("\0") { return nil }
        let normal = (decoded as NSString).standardizingPath
        let full = (normal == "/" || normal.isEmpty) ? FileShare.phoneHome : FileShare.phoneHome + (normal.hasPrefix("/") ? normal : "/" + normal)
        guard FileShare.browseAllowed(full), full == (full as NSString).standardizingPath else { return nil }
        return full
    }

    /// Inclusive byte range. A missing end reads through the file, but the caller still pages it.
    static func slice(_ header: String, size: Int64) -> (Int64, Int64)? {
        guard size > 0 else { return nil }
        let raw = header.split(separator: "=").last.map(String.init) ?? header
        let part = raw.split(separator: ",").first.map(String.init) ?? raw
        let bits = part.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard bits.count == 2 else { return nil }
        if bits[0].isEmpty {
            guard let suffix = Int64(bits[1].trimmingCharacters(in: .whitespaces)), suffix > 0 else { return nil }
            return (max(0, size - suffix), size - 1)
        }
        guard let start = Int64(bits[0].trimmingCharacters(in: .whitespaces)), start >= 0, start < size else { return nil }
        if bits[1].trimmingCharacters(in: .whitespaces).isEmpty { return (start, size - 1) }
        guard let end = Int64(bits[1].trimmingCharacters(in: .whitespaces)), end >= start else { return nil }
        return (start, min(end, size - 1))
    }

    private func options() -> PhoneVolumeResponse {
        PhoneVolumeResponse(status: 200, headers: [
            "DAV": "1, 2",
            "Allow": "OPTIONS, GET, HEAD, PROPFIND, PUT, DELETE, MOVE, MKCOL, LOCK, UNLOCK",
            "Accept-Ranges": "bytes"
        ], body: Data())
    }

    /// A quota probe is not a listing. webdavfs sends it before readdir, and it must not walk the children.
    private static func quotaOnly(_ body: Data) -> Bool {
        guard !body.isEmpty, let text = String(data: body, encoding: .utf8)?.lowercased(), text.contains("quota") else { return false }
        for word in ["resourcetype", "getcontentlength", "displayname", "appledoubleheader", "creationdate"] {
            if text.contains(word) { return false }
        }
        return true
    }

    private func entry(at phone: String, store: PhoneVolumeStore) async throws -> PhoneVolumeEntry? {
        if phone == FileShare.phoneHome {
            return PhoneVolumeEntry(name: "手机存储", directory: true, size: 0, modified: 0)
        }
        if let cached = known[phone] { return cached }
        guard let found = try await store.info(at: phone) else { return nil }
        known[phone] = found
        return found
    }

    private func noteMutation(_ phone: String) {
        known.removeValue(forKey: phone)
        let parent = (phone as NSString).deletingLastPathComponent
        let prefix = (parent == "/" ? "" : parent) + "/"
        if parent != phone {
            for key in Array(known.keys) where key.hasPrefix(prefix) && !key.dropFirst(prefix.count).contains("/") {
                known.removeValue(forKey: key)
            }
        }
    }

    private func propfind(_ request: PhoneVolumeRequest, phone: String, store: PhoneVolumeStore) async throws -> PhoneVolumeResponse {
        guard let item = try await entry(at: phone, store: store) else { return status(404) }
        let web = request.path.hasPrefix("/") ? request.path : "/" + request.path
        // The first response is the collection webdavfs asked for. Children follow it.
        var rows: [(String, PhoneVolumeEntry)] = [(Self.href(web, directory: item.directory), item)]
        let depth = request.depth.trimmingCharacters(in: .whitespaces).lowercased()
        // A quota probe is Depth 0 and names only quota properties. A directory listing still returns children.
        if Self.quotaOnly(request.body) && depth == "0" {
            return xml(207, Self.multistatus(rows, quota: true))
        }
        if item.directory && depth != "0" {
            let children: [PhoneVolumeEntry]
            do { children = try await store.children(of: phone) }
            catch {
                // An empty 207 is a finished directory. webdavfs would cache that and the volume stays blank.
                return PhoneVolumeResponse(status: 503, headers: ["Content-Length": "0", "Retry-After": "1"], body: Data())
            }
            for child in children where !FinderJunk.ignored(child.name) && child.name != "." && child.name != ".." {
                known[phone + "/" + child.name] = child
                rows.append((Self.href(Self.child(web, child.name), directory: child.directory), child))
            }
        }
        return xml(207, Self.multistatus(rows, quota: Self.quotaOnly(request.body)))
    }

    private func get(_ request: PhoneVolumeRequest, phone: String, store: PhoneVolumeStore, head: Bool) async throws -> PhoneVolumeResponse {
        guard let item = try await entry(at: phone, store: store), !item.directory else { return status(404) }
        let span: (Int64, Int64)
        let partial: Bool
        if let range = request.range, let slice = Self.slice(range, size: item.size) {
            span = slice
            partial = true
        } else if item.size == 0 {
            span = (0, -1)
            partial = false
        } else {
            span = (0, item.size - 1)
            partial = false
        }
        let expected = span.1 >= span.0 ? span.1 - span.0 + 1 : 0
        var body = Data()
        if !head && expected > 0 {
            var offset = span.0
            while offset <= span.1 {
                let length = Int(min(Int64(chunk), span.1 - offset + 1))
                let part = try await store.read(at: phone, offset: offset, length: length)
                if part.isEmpty { break }
                body.append(part)
                offset += Int64(part.count)
                if part.count < length { break }
            }
        }
        let sent = head ? expected : Int64(body.count)
        var headers = [
            "Content-Type": "application/octet-stream",
            "Accept-Ranges": "bytes",
            "Content-Length": String(sent)
        ]
        if item.modified > 0 { headers["Last-Modified"] = Self.httpDate(item.modified) }
        if partial {
            let end = span.0 + sent - 1
            headers["Content-Range"] = "bytes \(span.0)-\(end)/\(item.size)"
        }
        return PhoneVolumeResponse(status: partial ? 206 : 200, headers: headers, body: head ? Data() : body)
    }

    private func status(_ code: Int) -> PhoneVolumeResponse {
        PhoneVolumeResponse(status: code, headers: [:], body: Data())
    }

    private func xml(_ code: Int, _ text: String, extra: [String: String] = [:]) -> PhoneVolumeResponse {
        var headers = ["Content-Type": "application/xml; charset=utf-8"]
        for (key, value) in extra { headers[key] = value }
        let body = Data(text.utf8)
        headers["Content-Length"] = String(body.count)
        return PhoneVolumeResponse(status: code, headers: headers, body: body)
    }

    private static func child(_ parent: String, _ name: String) -> String {
        let base = parent == "/" ? "" : parent.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.isEmpty { return "/" + name }
        return "/" + base + "/" + name
    }

    /// The href uses the same absolute path webdavfs put on the request line. A collection ends with a slash.
    private static func href(_ path: String, directory: Bool) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map { FileShare.pathHeader(String($0)) }
        var href = "/" + parts.joined(separator: "/")
        if directory && !href.hasSuffix("/") { href += "/" }
        if href.isEmpty { href = "/" }
        return href
    }

    private static func multistatus(_ rows: [(String, PhoneVolumeEntry)], quota: Bool = false) -> String {
        var xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">"
        for (href, item) in rows {
            let kind = item.directory ? "<D:collection/>" : ""
            xml += "<D:response><D:href>\(escape(href))</D:href><D:propstat><D:prop>"
            xml += "<D:displayname>\(escape(item.name))</D:displayname>"
            if quota {
                xml += "<D:quota-available-bytes>0</D:quota-available-bytes>"
                xml += "<D:quota-used-bytes>0</D:quota-used-bytes>"
                xml += "<D:quota>0</D:quota><D:quotaused>0</D:quotaused>"
            }
            xml += "<D:resourcetype>\(kind)</D:resourcetype>"
            if !item.directory { xml += "<D:getcontentlength>\(item.size)</D:getcontentlength>" }
            if item.modified > 0 {
                xml += "<D:getlastmodified>\(httpDate(item.modified))</D:getlastmodified>"
                xml += "<D:creationdate>\(isoDate(item.modified))</D:creationdate>"
            }
            xml += "</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
        }
        xml += "</D:multistatus>"
        return xml
    }

    private static func isoDate(_ ms: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    private static func lockXML(_ token: String) -> String {
        "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:prop xmlns:D=\"DAV:\"><D:lockdiscovery><D:activelock>"
            + "<D:locktype><D:write/></D:locktype><D:lockscope><D:exclusive/></D:lockscope><D:depth>0</D:depth>"
            + "<D:timeout>Second-600</D:timeout><D:locktoken><D:href>\(escape(token))</D:href></D:locktoken>"
            + "</D:activelock></D:lockdiscovery></D:prop>"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func httpDate(_ ms: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

}

/// Loopback HTTP/1.1. Finder calls are answered on `calls`. The socket thread waits at most `timeout`
/// and then writes a finished 503. It does not stat or open the mount.
final class PhoneVolumeServer: @unchecked Sendable {
    let port: UInt16
    private let store: PhoneVolumeStore
    private let handler = PhoneVolumeHandler()
    private let timeout: TimeInterval
    private let lock = NSLock()
    private let calls = DispatchQueue(label: "com.qx0657.phonestation.finder-webdav", qos: .userInitiated)
    private var listenFD: Int32 = -1
    private var clients: [Int32] = []
    private var stopped = false
    private let callLock = NSLock()

    init(store: PhoneVolumeStore, timeout: TimeInterval = PhoneVolumeTiming.request, listenPort: UInt16 = 0) throws {
        self.store = store
        self.timeout = timeout
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PhoneVolumeUnavailable.offline }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = listenPort.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw PhoneVolumeUnavailable.offline
        }
        var got = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else {
            close(fd)
            throw PhoneVolumeUnavailable.offline
        }
        listenFD = fd
        port = UInt16(bigEndian: got.sin_port)
        DispatchQueue.global(qos: .userInitiated).async { self.acceptLoop(fd) }
    }

    func stop() {
        lock.lock()
        stopped = true
        if listenFD >= 0 { shutdown(listenFD, SHUT_RDWR) }
        for client in clients { shutdown(client, SHUT_RDWR) }
        lock.unlock()
    }

    private func acceptLoop(_ fd: Int32) {
        defer {
            lock.lock()
            listenFD = -1
            close(fd)
            lock.unlock()
        }
        while !isStopped {
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(fd, $0, &length) }
            }
            if client < 0 { break }
            var yes: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            var wait = timeval(tv_sec: 8, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            lock.lock()
            if stopped {
                lock.unlock()
                close(client)
                break
            }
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
            lock.lock()
            clients.removeAll { $0 == fd }
            close(fd)
            lock.unlock()
        }
        // webdavfs reads one response, then sends the Depth 1 PROPFIND on the same socket.
        var pending = Data()
        while !isStopped {
            guard let incoming = readRequest(fd, pending: &pending) else { return }
            callLock.lock()
            let keep = handle(fd, incoming)
            callLock.unlock()
            if !keep || incoming.close { return }
        }
    }

    /// One phone call at a time. The caller holds `callLock`. The wait is capped by `timeout`.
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
        let flight = PhoneVolumeFlight()
        let ready = DispatchSemaphore(value: 0)
        calls.async {
            flight.task = Task.detached(priority: .userInitiated) {
                flight.value = await self.handler.respond(request, store: self.store)
                flight.done.signal()
            }
            ready.signal()
        }
        ready.wait()
        if flight.done.wait(timeout: .now() + timeout) == .timedOut {
            flight.task?.cancel()
            return PhoneVolumeResponse(status: 503, headers: ["Content-Length": "0"], body: Data())
        }
        return flight.value ?? PhoneVolumeResponse(status: 502, headers: [:], body: Data())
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
        let flight = PhoneVolumeRead()
        let ready = DispatchSemaphore(value: 0)
        calls.async {
            flight.task = Task.detached(priority: .userInitiated) {
                do { flight.value = try await self.store.read(at: path, offset: offset, length: length) }
                catch { flight.error = error }
                flight.done.signal()
            }
            ready.signal()
        }
        ready.wait()
        if flight.done.wait(timeout: .now() + timeout) == .timedOut {
            flight.task?.cancel()
            throw PhoneVolumeUnavailable.offline
        }
        if let error = flight.error { throw error }
        return flight.value ?? Data()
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
        // A Connection: close response makes webdavfs discard the body it already started reading.
        headers["Connection"] = "keep-alive"
        for (key, value) in headers { text += "\(key): \(value)\r\n" }
        text += "\r\n"
        var packet = Data(text.utf8)
        if includeBody, !response.body.isEmpty { packet.append(response.body) }
        return send(fd, packet)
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

    private func readRequest(_ fd: Int32, pending: inout Data) -> Incoming? {
        var data = pending
        pending.removeAll(keepingCapacity: true)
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
        if body.count > advertised {
            pending.append(body.dropFirst(advertised))
            body = body.prefix(advertised)
        }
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
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }
}

enum PhoneVolumeUnavailable: Error {
    case offline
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

private final class PhoneVolumeFlight: @unchecked Sendable {
    var value: PhoneVolumeResponse?
    var task: Task<Void, Never>?
    let done = DispatchSemaphore(value: 0)
}

private final class PhoneVolumeRead: @unchecked Sendable {
    var value: Data?
    var error: Error?
    var task: Task<Void, Never>?
    let done = DispatchSemaphore(value: 0)
}

enum PhoneBytes {
    static func decode(_ hex: String) -> Data? {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var bytes = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let value = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(value)
            index = next
        }
        return bytes
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }
}
