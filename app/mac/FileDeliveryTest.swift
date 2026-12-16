import AppKit
import Darwin
import Foundation
import ImageIO

private final class MemoryDownload: OriginalDownloading, @unchecked Sendable {
    let body: Data
    var error: Error?
    private let lock = NSLock()
    private var calls = 0

    init(body: Data) { self.body = body }

    func stage(_ source: OriginalSource, ticket: OperationTicket, in folder: URL) async throws -> StagedOriginal {
        let failure = noteStart()
        if let failure { throw failure }
        let url = folder.appendingPathComponent("body")
        try body.write(to: url, options: .withoutOverwriting)
        return StagedOriginal(temporaryURL: url, length: Int64(body.count))
    }

    var started: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    private func noteStart() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        return error
    }
}

private final class LoopbackShare: @unchecked Sendable {
    enum Mode { case bytes(Data), short, drop }
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var mode: Mode
    private var requests = 0
    let port: UInt16

    init(mode: Mode) throws {
        self.mode = mode
        let socketFD = socket(AF_INET, SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw POSIXError(.EIO) }
        fd = socketFD
        var yes: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        guard "127.0.0.1".withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else { throw POSIXError(.EIO) }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(socketFD, 16) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var got = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socketFD, $0, &len) }
        }
        guard named == 0 else { throw POSIXError(.EIO) }
        port = UInt16(bigEndian: got.sin_port)
        let server = socketFD
        Thread.detachNewThread { [weak self] in
            while true {
                var client = sockaddr_in()
                var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let accepted = withUnsafeMutablePointer(to: &client) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(server, $0, &clientLen) }
                }
                if accepted < 0 { break }
                self?.serve(accepted)
                close(accepted)
            }
        }
    }

    func setMode(_ mode: Mode) {
        lock.lock()
        self.mode = mode
        lock.unlock()
    }

    var hits: Int {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func stop() {
        shutdown(fd, SHUT_RDWR)
        close(fd)
    }

    private func serve(_ client: Int32) {
        lock.lock()
        requests += 1
        let current = mode
        lock.unlock()
        var header = Data()
        var scratch = [UInt8](repeating: 0, count: 1024)
        while header.range(of: Data([13, 10, 13, 10])) == nil, header.count < 65536 {
            let count = read(client, &scratch, scratch.count)
            if count <= 0 { return }
            header.append(scratch, count: count)
        }
        switch current {
        case .drop:
            return
        case .short:
            let text = Data("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: 8\r\nConnection: close\r\n\r\nhi".utf8)
            text.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var sent = 0
                while sent < text.count {
                    let count = write(client, base.advanced(by: sent), text.count - sent)
                    if count <= 0 { break }
                    sent += count
                }
            }
        case .bytes(let body):
            let head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            _ = head.withCString { write(client, $0, strlen($0)) }
            body.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var sent = 0
                while sent < body.count {
                    let count = write(client, base.advanced(by: sent), body.count - sent)
                    if count <= 0 { break }
                    sent += count
                }
            }
        }
    }
}

@main
enum FileDeliveryTest {
    static func main() {
        let done = DispatchSemaphore(value: 0)
        Task.detached { @MainActor in
            do { try await run() }
            catch { fatalError(String(describing: error)) }
            done.signal()
        }
        while done.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }

    @MainActor
    private static func run() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("phonestation-delivery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let server = try LoopbackShare(mode: .bytes(Data("jpeg-bytes".utf8)))
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: root)
        }
        let owner = OperationOwner(deviceID: "phone-a", generation: UUID())
        let path = "/storage/emulated/0/DCIM/Camera/shot.jpg"
        let endpoint = "http://127.0.0.1:\(server.port)/mcp"

        try await sameLengthVersionChange(owner: owner, path: path, root: root)
        try await shortRead(owner: owner, path: path, endpoint: endpoint, server: server, root: root)
        try await nameCollision(owner: owner, path: path, root: root)
        try await readOnlyDirectory(owner: owner, path: path, root: root)
        try await diskFull(owner: owner, path: path, root: root)
        try await networkDrop(owner: owner, path: path, endpoint: endpoint, server: server, root: root)
        try await deviceChange(owner: owner, path: path, root: root)
        try await finderDrag(owner: owner, path: path, endpoint: endpoint, server: server, root: root)
        try await photoSave(owner: owner, path: path, endpoint: endpoint, server: server, root: root)
        try await trashRefused(owner: owner, path: path, root: root)
        try await productionMoveCopies(owner: owner, path: path, root: root)
        try await crossVolumeCopy(owner: owner, path: path, root: root)
        try previewEdge(root: root)
        print("FileDeliveryTest ok")
    }

    @MainActor
    private static func sameLengthVersionChange(owner: OperationOwner, path: String, root: URL) async throws {
        var reads = 0
        let download = MemoryDownload(body: Data("jpeg-bytes".utf8))
        let courier = make(owner: owner, live: { owner }, download: download, contract: .production) { _, _ in
            reads += 1
            let version = reads == 1 ? "v1" : "v2"
            return DeliveryStat(path: path, version: version, size: 10, deviceID: owner.deviceID)
        } trash: { _, _ in
            fatalError("version change must not trash")
        }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 10), ticket: ticket(owner),
                                             destination: root.appendingPathComponent("changed.jpg"), move: true)
        expect(outcome == .notSaved(.targetChanged), "same-length version change")
        expect(download.started == 0, "version change does not download")
        expect(courier.trashCalls == 0, "version change trash")
        expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("changed.jpg").path), "version change wrote nothing")
    }

    @MainActor
    private static func shortRead(owner: OperationOwner, path: String, endpoint: String, server: LoopbackShare, root: URL) async throws {
        server.setMode(.short)
        let before = server.hits
        let courier = httpCourier(owner: owner, endpoint: endpoint, path: path, size: 8)
        let dest = root.appendingPathComponent("short.jpg")
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 8), ticket: ticket(owner), destination: dest, move: true)
        expect(outcome == .notSaved(.incomplete), "short read \(outcome)")
        expect(server.hits == before + 1, "short read used the server")
        expect(courier.trashCalls == 0, "short read trash")
        expect(!FileManager.default.fileExists(atPath: dest.path), "short read wrote nothing")
    }

    @MainActor
    private static func nameCollision(owner: OperationOwner, path: String, root: URL) async throws {
        let existing = root.appendingPathComponent("shot.jpg")
        try Data("old".utf8).write(to: existing)
        let download = MemoryDownload(body: Data("jpeg-bytes".utf8))
        let courier = make(owner: owner, live: { owner }, download: download, contract: .production, collision: .unique) { _, _ in
            DeliveryStat(path: path, version: "v1", size: 10, deviceID: owner.deviceID)
        } trash: { _, _ in .lost }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 10), ticket: ticket(owner), destination: existing, move: false)
        guard case .saved(let url, .untouched) = outcome else { fatalError("collision \(outcome)") }
        expect(url.lastPathComponent == "shot-2.jpg", "collision renamed")
        expect(try Data(contentsOf: existing) == Data("old".utf8), "existing bytes stay")
        expect(try Data(contentsOf: url) == Data("jpeg-bytes".utf8), "new name has the download")
        expect(courier.trashCalls == 0, "collision trash")
    }

    @MainActor
    private static func readOnlyDirectory(owner: OperationOwner, path: String, root: URL) async throws {
        let folder = root.appendingPathComponent("ro", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        chmod(folder.path, 0o555)
        defer { chmod(folder.path, 0o755) }
        let download = MemoryDownload(body: Data("jpeg-bytes".utf8))
        let courier = make(owner: owner, live: { owner }, download: download, contract: .production, collision: .conflict) { _, _ in
            DeliveryStat(path: path, version: "v1", size: 10, deviceID: owner.deviceID)
        } trash: { _, _ in fatalError("read-only must not trash") }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 10), ticket: ticket(owner),
                                             destination: folder.appendingPathComponent("shot.jpg"), move: true)
        expect(outcome == .notSaved(.denied), "read-only directory \(outcome)")
        expect(courier.trashCalls == 0, "read-only trash")
        expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("shot.jpg").path), "read-only wrote nothing")
    }

    @MainActor
    private static func diskFull(owner: OperationOwner, path: String, root: URL) async throws {
        let download = MemoryDownload(body: Data())
        download.error = POSIXError(.ENOSPC)
        let courier = make(owner: owner, live: { owner }, download: download, contract: .production) { _, _ in
            DeliveryStat(path: path, version: "v1", size: 10, deviceID: owner.deviceID)
        } trash: { _, _ in fatalError("disk full must not trash") }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 10), ticket: ticket(owner),
                                             destination: root.appendingPathComponent("full.jpg"), move: true)
        expect(outcome == .notSaved(.diskFull), "disk full")
        expect(courier.trashCalls == 0, "disk full trash")
    }

    @MainActor
    private static func networkDrop(owner: OperationOwner, path: String, endpoint: String, server: LoopbackShare, root: URL) async throws {
        server.setMode(.drop)
        let courier = httpCourier(owner: owner, endpoint: endpoint, path: path, size: 10)
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 10), ticket: ticket(owner),
                                             destination: root.appendingPathComponent("drop.jpg"), move: true)
        expect(outcome == .notSaved(.unavailable), "network drop \(outcome)")
        expect(courier.trashCalls == 0, "network drop trash")
        expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("drop.jpg").path), "network drop wrote nothing")
    }

    @MainActor
    private static func deviceChange(owner: OperationOwner, path: String, root: URL) async throws {
        let other = OperationOwner(deviceID: "phone-b", generation: UUID())
        let download = MemoryDownload(body: Data("jpeg-bytes".utf8))
        let courier = make(owner: owner, live: { other }, download: download, contract: .production) { _, _ in
            fatalError("device change must not stat")
        } trash: { _, _ in fatalError("device change must not trash") }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: 10), ticket: ticket(owner),
                                             destination: root.appendingPathComponent("other.jpg"), move: true)
        expect(outcome == .notSaved(.targetChanged), "device change")
        expect(download.started == 0, "device change does not download")
        expect(courier.trashCalls == 0, "device change trash")
    }

    @MainActor
    private static func finderDrag(owner: OperationOwner, path: String, endpoint: String, server: LoopbackShare, root: URL) async throws {
        let body = Data("finder-bytes".utf8)
        server.setMode(.bytes(body))
        let folder = root.appendingPathComponent("phonestation-drag-test", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let courier = httpCourier(owner: owner, endpoint: endpoint, path: path, size: Int64(body.count), collision: .conflict)
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: Int64(body.count)), ticket: ticket(owner),
                                             destination: folder.appendingPathComponent("shot.jpg"), move: false)
        guard case .saved(let url, .untouched) = outcome else { fatalError("finder \(outcome)") }
        expect(try Data(contentsOf: url) == body, "finder bytes")
        expect(FileManager.default.fileExists(atPath: url.path), "finder keeps the file")
        expect(courier.trashCalls == 0, "finder trash")
        expect(courier.lastUsedCopy == false, "finder stays on one volume")
    }

    @MainActor
    private static func photoSave(owner: OperationOwner, path: String, endpoint: String, server: LoopbackShare, root: URL) async throws {
        let body = Data("photo-bytes".utf8)
        server.setMode(.bytes(body))
        let folder = root.appendingPathComponent("inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let courier = httpCourier(owner: owner, endpoint: endpoint, path: path, size: Int64(body.count), collision: .unique)
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: Int64(body.count)), ticket: ticket(owner),
                                             destination: folder.appendingPathComponent("shot.jpg"), move: false)
        guard case .saved(let url, .untouched) = outcome else { fatalError("photo \(outcome)") }
        expect(try Data(contentsOf: url) == body, "photo bytes")
        expect(url.lastPathComponent == "shot.jpg", "photo name")
        expect(courier.trashCalls == 0, "photo trash")
    }

    @MainActor
    private static func trashRefused(owner: OperationOwner, path: String, root: URL) async throws {
        let body = Data("kept-bytes".utf8)
        let download = MemoryDownload(body: body)
        let courier = make(owner: owner, live: { owner }, download: download, contract: TrashContract(versionCheckedInSameChange: true)) { _, _ in
            DeliveryStat(path: path, version: "v1", size: Int64(body.count), deviceID: owner.deviceID)
        } trash: { _, _ in .refused(.denied) }
        let dest = root.appendingPathComponent("kept.jpg")
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: Int64(body.count)), ticket: ticket(owner),
                                             destination: dest, move: true)
        guard case .saved(let url, .retained(.denied)) = outcome else { fatalError("trash refuse \(outcome)") }
        expect(try Data(contentsOf: url) == body, "refused trash keeps bytes")
        expect(courier.trashCalls == 1, "trash ran once")
        expect(download.started == 1, "trash refusal does not download again")
        let lost = make(owner: owner, live: { owner }, download: MemoryDownload(body: body), contract: TrashContract(versionCheckedInSameChange: true)) { _, _ in
            DeliveryStat(path: path, version: "v1", size: Int64(body.count), deviceID: owner.deviceID)
        } trash: { _, _ in .lost }
        let lostDest = root.appendingPathComponent("lost.jpg")
        let lostOutcome = await lost.receive(OriginalSource(path: path, version: "v1", size: Int64(body.count)), ticket: ticket(owner),
                                              destination: lostDest, move: true)
        guard case .saved(let lostURL, .unknown) = lostOutcome else { fatalError("lost trash \(lostOutcome)") }
        expect(try Data(contentsOf: lostURL) == body, "lost trash keeps bytes")
    }

    @MainActor
    private static func productionMoveCopies(owner: OperationOwner, path: String, root: URL) async throws {
        let body = Data("copy-bytes".utf8)
        let download = MemoryDownload(body: body)
        let courier = make(owner: owner, live: { owner }, download: download, contract: .production) { _, _ in
            DeliveryStat(path: path, version: "v1", size: Int64(body.count), deviceID: owner.deviceID)
        } trash: { _, _ in fatalError("production move must not trash") }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: Int64(body.count)), ticket: ticket(owner),
                                             destination: root.appendingPathComponent("copy.jpg"), move: true)
        guard case .saved(let url, .untouched) = outcome else { fatalError("production copy \(outcome)") }
        expect(try Data(contentsOf: url) == body, "production copy bytes")
        expect(courier.trashCalls == 0, "production move trash")
    }

    @MainActor
    private static func crossVolumeCopy(owner: OperationOwner, path: String, root: URL) async throws {
        let body = Data("fsync-bytes".utf8)
        let download = MemoryDownload(body: body)
        let courier = make(owner: owner, live: { owner }, download: download, contract: .production, forceCopy: true) { _, _ in
            DeliveryStat(path: path, version: "v1", size: Int64(body.count), deviceID: owner.deviceID)
        } trash: { _, _ in .lost }
        let outcome = await courier.receive(OriginalSource(path: path, version: "v1", size: Int64(body.count)), ticket: ticket(owner),
                                             destination: root.appendingPathComponent("fsync.jpg"), move: false)
        guard case .saved(let url, .untouched) = outcome else { fatalError("copy \(outcome)") }
        expect(courier.lastUsedCopy, "forced copy")
        expect(try Data(contentsOf: url) == body, "copied bytes")
        expect(courier.trashCalls == 0, "copy trash")
    }

    @MainActor
    private static func previewEdge(root: URL) throws {
        let wide = root.appendingPathComponent("wide.png")
        try writeWidePNG(wide, width: 3000, height: 100)
        guard let image = PreviewFit.image(at: wide) else { fatalError("preview") }
        let pixels = image.representations.compactMap { $0 as? NSBitmapImageRep }.first
        let edge = max(pixels?.pixelsWide ?? Int(image.size.width), pixels?.pixelsHigh ?? Int(image.size.height))
        expect(edge <= PreviewFit.maxEdge && edge > 0, "preview edge \(edge)")
        expect(edge < 3000, "preview is a thumbnail")
    }

    private static func writeWidePNG(_ url: URL, width: Int, height: Int) throws {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw POSIXError(.EIO) }
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cg = context.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { throw POSIXError(.EIO) }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw POSIXError(.EIO) }
    }

    @MainActor
    private static func httpCourier(owner: OperationOwner, endpoint: String, path: String, size: Int64,
                                    collision: NameCollision = .conflict) -> FileCourier {
        make(owner: owner, live: { owner }, download: ShareOriginalDownload(endpoint: endpoint, token: "t"),
             contract: .production, collision: collision) { _, _ in
            DeliveryStat(path: path, version: "v1", size: size, deviceID: owner.deviceID)
        } trash: { _, _ in fatalError("http delivery must not trash") }
    }

    @MainActor
    private static func make(owner: OperationOwner, live: @escaping () -> OperationOwner?, download: any OriginalDownloading,
                             contract: TrashContract, collision: NameCollision = .unique, forceCopy: Bool = false,
                             stat: @escaping (OriginalSource, OperationTicket) async throws -> DeliveryStat,
                             trash: @escaping (OriginalSource, OperationTicket) async -> TrashReply) -> FileCourier {
        let courier = FileCourier(contract: contract, downloader: download, collision: collision, forceCopy: forceCopy,
                                  currentOwner: live, stat: stat, trash: trash)
        _ = owner
        return courier
    }

    private static func ticket(_ owner: OperationOwner) -> OperationTicket {
        OperationTicket(key: OperationKey(owner: owner, taskID: UUID()),
                        deadline: ContinuousClock().now.advanced(by: .seconds(30)))
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
