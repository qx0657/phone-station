import Foundation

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
                return status(201)
            case "DELETE":
                if junk { return status(204) }
                try await store.remove(at: phone)
                return status(204)
            case "MKCOL":
                if junk { return status(201) }
                try await store.mkdir(at: phone)
                return status(201)
            case "MOVE":
                if junk { return status(204) }
                guard let destWeb = request.destination, let dest = Self.phonePath(web: destWeb) else { return status(400) }
                if FinderJunk.ignored((dest as NSString).lastPathComponent) { return status(204) }
                try await store.move(from: phone, to: dest)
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

    private func propfind(_ request: PhoneVolumeRequest, phone: String, store: PhoneVolumeStore) async throws -> PhoneVolumeResponse {
        let item: PhoneVolumeEntry
        if phone == FileShare.phoneHome {
            item = PhoneVolumeEntry(name: "手机存储", directory: true, size: 0, modified: 0)
        } else if let found = try await store.info(at: phone) {
            item = found
        } else {
            return status(404)
        }
        let web = request.path.hasPrefix("/") ? request.path : "/" + request.path
        var rows: [(String, PhoneVolumeEntry)] = [(Self.href(web, directory: item.directory), item)]
        let depth = request.depth.trimmingCharacters(in: .whitespaces).lowercased()
        if item.directory && depth != "0" {
            let children = try await store.children(of: phone)
            for child in children where !FinderJunk.ignored(child.name) && child.name != "." && child.name != ".." {
                let href = Self.href(Self.child(web, child.name), directory: child.directory)
                rows.append((href, child))
            }
        }
        return xml(207, Self.multistatus(rows))
    }

    private func get(_ request: PhoneVolumeRequest, phone: String, store: PhoneVolumeStore, head: Bool) async throws -> PhoneVolumeResponse {
        guard let item = try await store.info(at: phone), !item.directory else { return status(404) }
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

    private static func href(_ path: String, directory: Bool) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map { FileShare.pathHeader(String($0)) }
        var href = "/" + parts.joined(separator: "/")
        if directory && !href.hasSuffix("/") { href += "/" }
        if href.isEmpty { href = "/" }
        return href
    }

    private static func multistatus(_ rows: [(String, PhoneVolumeEntry)]) -> String {
        var xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">"
        for (href, item) in rows {
            let kind = item.directory ? "<D:collection/>" : ""
            xml += "<D:response><D:href>\(escape(href))</D:href><D:propstat><D:prop>"
            xml += "<D:displayname>\(escape(item.name))</D:displayname>"
            xml += "<D:resourcetype>\(kind)</D:resourcetype>"
            if !item.directory { xml += "<D:getcontentlength>\(item.size)</D:getcontentlength>" }
            if item.modified > 0 { xml += "<D:getlastmodified>\(httpDate(item.modified))</D:getlastmodified>" }
            xml += "</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
        }
        xml += "</D:multistatus>"
        return xml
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
