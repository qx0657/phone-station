import Darwin
import Foundation

/// 经 adb 的 sync 服务列一个共享存储目录。目录项由 adbd 直接生成，不启动 shell，也不执行命令。
/// 复用已经在线的 adb 传输，不另外 connect。符号链接不跟随。
enum AdbDirectory {
    struct Row: Equatable, Sendable {
        var name: String
        var directory: Bool
        var size: Int64
        var modified: Int64
    }

    enum Failure: Error, Equatable, LocalizedError {
        case unavailable
        case tooBig
        case rejected(String)

        var errorDescription: String? {
            switch self {
            case .unavailable: return "本地 adb 暂时列不出这个目录"
            case .tooBig: return "这个目录太大，暂时列不全。"
            case .rejected(let message): return message.isEmpty ? "读不了这个目录" : message
            }
        }
    }

    /// 第一屏大约这么多条就先画出来。返回值仍是完整目录。
    static let paintStride = 200
    private static let maxEntries = 100_000
    private static let maxName = 1024

    static func serialAllowed(_ serial: String) -> Bool {
        !serial.isEmpty && serial.count <= 128 && serial.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            return (value >= 48 && value <= 57) || (value >= 65 && value <= 90) || (value >= 97 && value <= 122)
                || scalar == "." || scalar == "_" || scalar == ":" || scalar == "-"
        }
    }

    static func visible(_ rows: [Row], in folder: String) -> [Row] {
        guard FileShare.browseAllowed(folder) else { return [] }
        return rows.filter { row in
            !row.name.isEmpty && row.name != "." && row.name != ".." && !row.name.contains("/")
                && FileShare.browseAllowed(folder + "/" + row.name)
        }
    }

    static func rows(from data: Data) throws -> [Row] {
        var parser = Parser()
        try parser.append(data)
        guard parser.finished else { throw Failure.rejected("目录数据无效") }
        return parser.rows
    }

    static func list(serial: String, path: String, endpoint: AdbDeviceStream.Endpoint,
                     onBatch: (@Sendable ([Row]) -> Void)? = nil) async throws -> [Row] {
        guard serialAllowed(serial), FileShare.browseAllowed(path) else { throw Failure.rejected("这个路径不能浏览") }
        let gate = Gate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[Row], Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result: Result<[Row], Error>
                    do { result = .success(try blocking(serial: serial, path: path, endpoint: endpoint, gate: gate, onBatch: onBatch)) }
                    catch { result = .failure(error) }
                    gate.finish(cont, result)
                }
            }
        } onCancel: {
            gate.cancel()
        }
    }

    struct Parser {
        private var buffer = Data()
        private(set) var rows: [Row] = []
        private(set) var finished = false

        mutating func append(_ chunk: Data) throws {
            guard !finished else { return }
            buffer.append(chunk)
            while !finished {
                guard buffer.count >= 4 else { return }
                let id = Data(buffer.prefix(4))
                if id == Data("DENT".utf8) {
                    guard buffer.count >= 20 else { return }
                    let namelen = Int(le32(buffer, 16))
                    guard namelen <= maxName else { throw Failure.rejected("目录项无效") }
                    guard buffer.count >= 20 + namelen else { return }
                    let mode = le32(buffer, 4)
                    let size = UInt64(le32(buffer, 8))
                    let mtime = UInt64(le32(buffer, 12))
                    let name = piece(buffer, 20, namelen)
                    buffer.removeFirst(20 + namelen)
                    try accept(mode: mode, size: size, mtime: mtime, name: name)
                } else if id == Data("DNT2".utf8) {
                    guard buffer.count >= 76 else { return }
                    let namelen = Int(le32(buffer, 72))
                    guard namelen <= maxName else { throw Failure.rejected("目录项无效") }
                    guard buffer.count >= 76 + namelen else { return }
                    if le32(buffer, 4) == 0 {
                        let mode = le32(buffer, 24)
                        let size = le64(buffer, 40)
                        let mtime = le64(buffer, 56)
                        let name = piece(buffer, 76, namelen)
                        try accept(mode: mode, size: size, mtime: mtime, name: name)
                    }
                    buffer.removeFirst(76 + namelen)
                } else if id == Data("DONE".utf8) || id == Data("FAIL".utf8) {
                    guard buffer.count >= 8 else { return }
                    let msglen = Int(le32(buffer, 4))
                    guard msglen <= 4096 else { throw Failure.rejected("目录数据无效") }
                    guard buffer.count >= 8 + msglen else { return }
                    let message = piece(buffer, 8, msglen)
                    buffer.removeFirst(8 + msglen)
                    finished = true
                    if id == Data("FAIL".utf8) {
                        let text = String(decoding: message, as: UTF8.self)
                        throw Failure.rejected(text)
                    }
                } else {
                    throw Failure.rejected("目录数据无效")
                }
            }
        }

        private mutating func accept(mode: UInt32, size: UInt64, mtime: UInt64, name: Data) throws {
            guard let text = String(data: name, encoding: .utf8),
                  !text.isEmpty, text != ".", text != "..", !text.contains("/") else { return }
            let kind = mode & 0o170000
            if kind == 0o120000 { return }
            let directory = kind == 0o040000
            guard directory || kind == 0o100000 else { return }
            if rows.count >= maxEntries { throw Failure.tooBig }
            let bytes = size > UInt64(Int64.max) ? Int64.max : Int64(size)
            let seconds = Int64(bitPattern: mtime)
            let modified = seconds > 0 && seconds <= Int64.max / 1000 ? seconds * 1000 : 0
            rows.append(Row(name: text, directory: directory, size: directory ? 0 : bytes, modified: modified))
        }
    }

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var fd: Int32 = -1
        private var cancelled = false
        private var resumed = false

        func arm(_ fd: Int32) -> Bool {
            lock.lock()
            let stop = cancelled
            if !stop { self.fd = fd }
            lock.unlock()
            return !stop
        }

        func release(_ fd: Int32) {
            lock.lock()
            if self.fd == fd { self.fd = -1 }
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let current = fd
            lock.unlock()
            if current >= 0 { _ = Darwin.shutdown(current, SHUT_RDWR) }
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func finish(_ cont: CheckedContinuation<[Row], Error>, _ result: Result<[Row], Error>) {
            lock.lock()
            let already = resumed
            resumed = true
            lock.unlock()
            guard !already else { return }
            switch result {
            case .success(let rows): cont.resume(returning: rows)
            case .failure(let error): cont.resume(throwing: error)
            }
        }
    }

    private static func blocking(serial: String, path: String, endpoint: AdbDeviceStream.Endpoint,
                                gate: Gate, onBatch: (@Sendable ([Row]) -> Void)?) throws -> [Row] {
        if gate.isCancelled { throw CancellationError() }
        do {
            return try transfer(serial: serial, path: path, endpoint: endpoint, version: 2, gate: gate, onBatch: onBatch)
        } catch let failure as Failure {
            switch failure {
            case .unavailable, .tooBig: throw failure
            case .rejected:
                if gate.isCancelled { throw CancellationError() }
                return try transfer(serial: serial, path: path, endpoint: endpoint, version: 1, gate: gate, onBatch: onBatch)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if gate.isCancelled { throw CancellationError() }
            return try transfer(serial: serial, path: path, endpoint: endpoint, version: 1, gate: gate, onBatch: onBatch)
        }
    }

    private static func transfer(serial: String, path: String, endpoint: AdbDeviceStream.Endpoint, version: Int,
                                gate: Gate, onBatch: (@Sendable ([Row]) -> Void)?) throws -> [Row] {
        let fd = try connect(endpoint)
        defer {
            gate.release(fd)
            Darwin.close(fd)
        }
        guard gate.arm(fd) else { throw CancellationError() }
        if gate.isCancelled { throw CancellationError() }
        try service(fd, "host:transport:\(serial)", gate: gate)
        try service(fd, "sync:", gate: gate)
        let ident = version == 2 ? Data("LIS2".utf8) : Data("LIST".utf8)
        var request = ident
        request.append(le(UInt32(path.utf8.count)))
        request.append(contentsOf: path.utf8)
        try sendAll(fd, request, gate: gate)
        var parser = Parser()
        var painted = 0
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while !parser.finished {
            if gate.isCancelled { throw CancellationError() }
            let count = chunk.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.recv(fd, base, raw.count, 0)
            }
            if count == 0 || count < 0 {
                if gate.isCancelled { throw CancellationError() }
                if count < 0 && errno == EINTR { continue }
                throw Failure.rejected("目录数据无效")
            }
            try parser.append(Data(chunk.prefix(count)))
            if let onBatch, parser.rows.count / paintStride > painted {
                painted = parser.rows.count / paintStride
                onBatch(parser.rows)
            }
        }
        return parser.rows
    }

    private static func service(_ fd: Int32, _ command: String, gate: Gate) throws {
        var packet = Data(String(format: "%04x", command.utf8.count).utf8)
        packet.append(contentsOf: command.utf8)
        try sendAll(fd, packet, gate: gate)
        let status = try readExact(fd, 4, gate: gate)
        guard status == Data("OKAY".utf8) else {
            if status == Data("FAIL".utf8) {
                let hex = try readExact(fd, 4, gate: gate)
                let length = Int(String(decoding: hex, as: UTF8.self), radix: 16) ?? 0
                guard length <= 4096 else { throw Failure.rejected("adb 拒绝了目录读取") }
                let body = length > 0 ? try readExact(fd, length, gate: gate) : Data()
                throw Failure.rejected(String(decoding: body, as: UTF8.self))
            }
            throw Failure.rejected("adb 拒绝了目录读取")
        }
    }

    private static func connect(_ endpoint: AdbDeviceStream.Endpoint) throws -> Int32 {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_family = AF_UNSPEC
        hints.ai_protocol = IPPROTO_TCP
        var info: UnsafeMutablePointer<addrinfo>?
        let rc = endpoint.host.withCString { host in
            String(endpoint.port).withCString { port in
                getaddrinfo(host, port, &hints, &info)
            }
        }
        guard rc == 0, let info else { throw Failure.unavailable }
        defer { freeaddrinfo(info) }
        var cursor: UnsafeMutablePointer<addrinfo>? = info
        while let node = cursor {
            let fd = socket(node.pointee.ai_family, node.pointee.ai_socktype, node.pointee.ai_protocol)
            if fd >= 0 {
                var nosig: Int32 = 1
                _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
                if connectReady(fd, node.pointee.ai_addr, node.pointee.ai_addrlen) {
                    var tv = timeval(tv_sec: 20, tv_usec: 0)
                    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                    var nodelay: Int32 = 1
                    _ = setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &nodelay, socklen_t(MemoryLayout<Int32>.size))
                    return fd
                }
                Darwin.close(fd)
            }
            cursor = node.pointee.ai_next
        }
        throw Failure.unavailable
    }

    private static func connectReady(_ fd: Int32, _ addr: UnsafePointer<sockaddr>?, _ len: socklen_t) -> Bool {
        guard let addr else { return false }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let started = Darwin.connect(fd, addr, len)
        var ready = started == 0
        if started != 0 && errno == EINPROGRESS {
            var polled = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let waited = poll(&polled, 1, 3_000)
            var err: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &size)
            ready = waited > 0 && err == 0
        }
        _ = fcntl(fd, F_SETFL, flags)
        return ready
    }

    private static func sendAll(_ fd: Int32, _ data: Data, gate: Gate) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                if gate.isCancelled { throw CancellationError() }
                let count = Darwin.send(fd, base.advanced(by: sent), raw.count - sent, 0)
                if count < 0 {
                    if errno == EINTR { continue }
                    if gate.isCancelled { throw CancellationError() }
                    throw Failure.unavailable
                }
                sent += count
            }
        }
    }

    private static func readExact(_ fd: Int32, _ count: Int, gate: Gate) throws -> Data {
        var out = Data(count: count)
        var got = 0
        while got < count {
            if gate.isCancelled { throw CancellationError() }
            let countRead = out.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.recv(fd, base.advanced(by: got), count - got, 0)
            }
            if countRead < 0 && errno == EINTR { continue }
            if countRead <= 0 {
                if gate.isCancelled { throw CancellationError() }
                throw Failure.rejected("adb 连接中断")
            }
            got += countRead
        }
        return out
    }

    /// Data 的整数下标跟着 startIndex 走，removeFirst 之后不一定从 0 开始。按当前字节偏移拷贝。
    private static func piece(_ data: Data, _ offset: Int, _ count: Int) -> Data {
        guard count > 0 else { return Data() }
        return data.withUnsafeBytes { raw in Data(raw[offset..<(offset + count)]) }
    }

    private static func le(_ value: UInt32) -> Data {
        var le = value.littleEndian
        return Data(bytes: &le, count: 4)
    }

    private static func le32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { fatalError("le32 \(offset) \(data.count)") }
        return data.withUnsafeBytes { raw in
            raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian
        }
    }

    private static func le64(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else { fatalError("le64 \(offset) \(data.count)") }
        return data.withUnsafeBytes { raw in
            raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self).littleEndian
        }
    }
}
