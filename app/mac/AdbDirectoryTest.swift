import Darwin
import Foundation

private func le32(_ value: UInt32) -> Data {
    var le = value.littleEndian
    return Data(bytes: &le, count: 4)
}

private func le64(_ value: UInt64) -> Data {
    var le = value.littleEndian
    return Data(bytes: &le, count: 8)
}

private func dentV1(name: String, mode: UInt32, size: UInt32, mtime: UInt32) -> Data {
    var data = Data("DENT".utf8)
    data.append(le32(mode))
    data.append(le32(size))
    data.append(le32(mtime))
    let bytes = Data(name.utf8)
    data.append(le32(UInt32(bytes.count)))
    data.append(bytes)
    return data
}

private func dentV2(name: String, mode: UInt32, size: UInt64, mtime: Int64) -> Data {
    var data = Data("DNT2".utf8)
    data.append(le32(0))
    data.append(le64(1))
    data.append(le64(2))
    data.append(le32(mode))
    data.append(le32(1))
    data.append(le32(0))
    data.append(le32(0))
    data.append(le64(size))
    data.append(le64(0))
    data.append(le64(UInt64(bitPattern: mtime)))
    data.append(le64(UInt64(bitPattern: mtime)))
    let bytes = Data(name.utf8)
    data.append(le32(UInt32(bytes.count)))
    data.append(bytes)
    return data
}

private func donePacket() -> Data { Data("DONE".utf8) + le32(0) }

private func failPacket(_ message: String) -> Data {
    let bytes = Data(message.utf8)
    return Data("FAIL".utf8) + le32(UInt32(bytes.count)) + bytes
}

private final class SyncStub {
    let port: UInt16
    private let listenFd: Int32
    private let queue = DispatchQueue(label: "adb-directory-stub")
    private let lock = NSLock()
    private var failV2 = false
    private var seen: [String] = []

    init(failV2: Bool) throws {
        self.failV2 = failV2
        let opened = Self.listen()
        listenFd = opened.fd
        port = opened.port
        let connections = failV2 ? 2 : 1
        queue.async { [self] in
            for _ in 0..<connections { self.serveOne() }
        }
    }

    private static func listen() -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        precondition(fd >= 0, "socket")
        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        precondition(bound == 0, "bind")
        precondition(Darwin.listen(fd, 4) == 0, "listen")
        var got = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        precondition(named == 0, "getsockname")
        return (fd, UInt16(bigEndian: got.sin_port))
    }

    func requests() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }

    private func serveOne() {
        let client = accept(listenFd, nil, nil)
        guard client >= 0 else { return }
        defer { Darwin.close(client) }
        guard readService(client) != nil, readService(client) != nil else { return }
        guard let ident = readExact(client, 4), let rawLength = readExact(client, 4) else { return }
        let length = Int(rawLength.withUnsafeBytes { UInt32(littleEndian: $0.load(as: UInt32.self)) })
        guard length <= 4096, readExact(client, length) != nil else { return }
        let id = String(decoding: ident, as: UTF8.self)
        lock.lock()
        seen.append(id)
        let reject = failV2 && id == "LIS2"
        lock.unlock()
        if reject {
            _ = writeAll(client, failPacket("no"))
            return
        }
        let row = id == "LIS2"
            ? dentV2(name: "note.txt", mode: 0o100644, size: 5, mtime: 1_700_000_000)
            : dentV1(name: "note.txt", mode: 0o100644, size: 5, mtime: 1_700_000_000)
        _ = writeAll(client, row + donePacket())
    }

    private func readService(_ fd: Int32) -> String? {
        guard let hex = readExact(fd, 4), let count = Int(String(decoding: hex, as: UTF8.self), radix: 16),
              count <= 4096, let body = readExact(fd, count) else { return nil }
        guard writeAll(fd, Data("OKAY".utf8)) else { return nil }
        return String(decoding: body, as: UTF8.self)
    }

    private func readExact(_ fd: Int32, _ count: Int) -> Data? {
        var out = Data(count: count)
        var got = 0
        while got < count {
            let n = out.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.recv(fd, base.advanced(by: got), count - got, 0)
            }
            if n <= 0 { return nil }
            got += n
        }
        return out
    }

    private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(fd, base.advanced(by: sent), raw.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    func stop() { Darwin.close(listenFd) }
}

@main
enum AdbDirectoryTest {
    static func main() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { try await run() }
            catch { fatalError(String(describing: error)) }
            done.signal()
        }
        let deadline = Date().addingTimeInterval(8)
        while done.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            if Date() > deadline { fatalError("timed out") }
        }
    }

    private static func run() async throws {
        precondition(!AdbDirectory.serialAllowed(""))
        precondition(!AdbDirectory.serialAllowed("has space"))
        precondition(AdbDirectory.serialAllowed("192.0.2.8:5555"))
        let home = FileShare.phoneHome
        let rows = [
            AdbDirectory.Row(name: "Download", directory: true, size: 0, modified: 0),
            AdbDirectory.Row(name: "Android", directory: true, size: 0, modified: 0),
            AdbDirectory.Row(name: ".phonestation-trash", directory: true, size: 0, modified: 0),
        ]
        precondition(AdbDirectory.visible(rows, in: home).map(\.name) == ["Download"])

        var packet = dentV1(name: ".", mode: 0o040755, size: 0, mtime: 1)
        packet.append(dentV1(name: "Docs", mode: 0o040755, size: 4096, mtime: 1_700_000_100))
        packet.append(dentV1(name: "a.txt", mode: 0o100644, size: 12, mtime: 1_700_000_000))
        packet.append(dentV1(name: "link", mode: 0o120777, size: 1, mtime: 1))
        packet.append(donePacket())
        let parsed = try AdbDirectory.rows(from: packet)
        precondition(parsed.count == 2, "symlink and dot stay out")
        precondition(parsed[0] == AdbDirectory.Row(name: "Docs", directory: true, size: 0, modified: 1_700_000_100_000))
        precondition(parsed[1] == AdbDirectory.Row(name: "a.txt", directory: false, size: 12, modified: 1_700_000_000_000))

        let modern = dentV2(name: "b.txt", mode: 0o100644, size: 9, mtime: 1_700_000_000) + donePacket()
        var stream = AdbDirectory.Parser()
        try stream.append(modern.prefix(10))
        precondition(!stream.finished && stream.rows.isEmpty)
        try stream.append(modern.dropFirst(10))
        precondition(stream.finished && stream.rows == [AdbDirectory.Row(name: "b.txt", directory: false, size: 9, modified: 1_700_000_000_000)])

        do {
            _ = try AdbDirectory.rows(from: failPacket("no"))
            preconditionFailure("accepted fail")
        } catch AdbDirectory.Failure.rejected(let message) {
            precondition(message == "no")
        }
        do {
            _ = try AdbDirectory.rows(from: Data("DENT".utf8))
            preconditionFailure("accepted a short packet")
        } catch AdbDirectory.Failure.rejected {}

        let closed = AdbDeviceStream.Endpoint(host: "127.0.0.1", port: 1)
        do {
            _ = try await AdbDirectory.list(serial: "ABC", path: home + "/Download", endpoint: closed)
            preconditionFailure("listed through a closed port")
        } catch AdbDirectory.Failure.unavailable {}

        let direct = try SyncStub(failV2: false)
        defer { direct.stop() }
        let listed = try await AdbDirectory.list(serial: "ABC", path: home + "/Download",
                                                 endpoint: AdbDeviceStream.Endpoint(host: "127.0.0.1", port: direct.port))
        precondition(listed == [AdbDirectory.Row(name: "note.txt", directory: false, size: 5, modified: 1_700_000_000_000)])
        precondition(direct.requests() == ["LIS2"], "a working v2 reply does not open a second sync")

        let fallback = try SyncStub(failV2: true)
        defer { fallback.stop() }
        let older = try await AdbDirectory.list(serial: "ABC", path: home + "/Download",
                                                endpoint: AdbDeviceStream.Endpoint(host: "127.0.0.1", port: fallback.port))
        precondition(older == [AdbDirectory.Row(name: "note.txt", directory: false, size: 5, modified: 1_700_000_000_000)])
        precondition(fallback.requests() == ["LIS2", "LIST"])
    }
}
