import AppKit
import Darwin
import Foundation
import ImageIO

// FileDelivery.swift
struct OriginalSource: Equatable, Sendable {
    let path: String
    let version: String
    let size: Int64
}

struct StagedOriginal: Sendable {
    let temporaryURL: URL
    let length: Int64
}

enum SourceDisposition: Equatable, Sendable {
    case untouched, trashed(receiptID: String), retained(OperationCode), unknown
}

enum DeliveryOutcome: Equatable, Sendable {
    case notSaved(OperationCode)
    case saved(url: URL, source: SourceDisposition)
}

protocol OriginalDownloading: Sendable {
    func stage(_ source: OriginalSource, ticket: OperationTicket,
               in folder: URL) async throws -> StagedOriginal
}

@MainActor protocol DeliveringFiles: AnyObject {
    func receive(_ source: OriginalSource, ticket: OperationTicket,
                 destination: URL, move: Bool) async -> DeliveryOutcome
}

/// Production trash_put checks a version only when the caller sent one, then moves in a second call.
/// A missing targetVersion still returns an id. That is not one change, so delivery copies.
struct TrashContract: Equatable, Sendable {
    let versionCheckedInSameChange: Bool
    static let production = TrashContract(versionCheckedInSameChange: false)
}

enum TrashReply: Equatable, Sendable {
    case receipt(String)
    case refused(OperationCode)
    case lost
}

enum NameCollision: Sendable {
    case unique
    case conflict
}

struct DeliveryStat: Equatable, Sendable {
    let path: String
    let version: String
    let size: Int64
    let deviceID: String
}

struct DeliveryFailure: Error, Equatable, LocalizedError {
    let code: OperationCode
    var errorDescription: String? {
        switch code {
        case .incomplete:
            return "文件已变化或读取不完整，请刷新后再试。"
        case .targetChanged:
            return "文件已变化，请刷新后再试。"
        case .denied:
            return "这个文件不能接收"
        case .cancelled:
            return "已取消"
        case .diskFull:
            return "磁盘空间不足，没有保存。"
        case .conflict:
            return "这个名字已经有了，没有覆盖。"
        case .unavailable:
            return "手机未连接"
        case .timedOut:
            return "未执行"
        default:
            return "文件已变化或读取不完整，请刷新后再试。"
        }
    }
}

enum PreviewFit {
    static let maxEdge = 2048

    static func image(at url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        guard max(cg.width, cg.height) <= maxEdge else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

@MainActor
final class FileCourier: DeliveringFiles {
    let contract: TrashContract
    let downloader: any OriginalDownloading
    var collision: NameCollision
    var forceCopy: Bool
    private(set) var trashCalls = 0
    private(set) var lastUsedCopy = false
    private let currentOwner: () -> OperationOwner?
    private let stat: (OriginalSource, OperationTicket) async throws -> DeliveryStat
    private let trash: (OriginalSource, OperationTicket) async -> TrashReply

    init(contract: TrashContract,
         downloader: any OriginalDownloading,
         collision: NameCollision = .unique,
         forceCopy: Bool = false,
         currentOwner: @escaping () -> OperationOwner?,
         stat: @escaping (OriginalSource, OperationTicket) async throws -> DeliveryStat,
         trash: @escaping (OriginalSource, OperationTicket) async -> TrashReply) {
        self.contract = contract
        self.downloader = downloader
        self.collision = collision
        self.forceCopy = forceCopy
        self.currentOwner = currentOwner
        self.stat = stat
        self.trash = trash
    }

    func receive(_ source: OriginalSource, ticket: OperationTicket,
                 destination: URL, move: Bool) async -> DeliveryOutcome {
        if let code = ownerProblem(ticket) { return .notSaved(code) }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("phonestation-stage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fresh = try await stat(source, ticket)
            guard let matched = match(fresh, source, ticket) else { return .notSaved(mismatch(fresh, source, ticket)) }
            let again = try await stat(source, ticket)
            guard again == matched else { return .notSaved(.targetChanged) }
            if let code = ownerProblem(ticket) { return .notSaved(code) }
            let staged = try await downloader.stage(source, ticket: ticket, in: folder)
            guard staged.length == matched.size, staged.length >= 0 else {
                return .notSaved(.incomplete)
            }
            let after = try await stat(source, ticket)
            guard after == matched else { return .notSaved(.targetChanged) }
            if let code = ownerProblem(ticket) { return .notSaved(code) }
            let url = try commit(staged, to: destination)
            return await finish(url, source: source, ticket: ticket, move: move)
        } catch {
            return .notSaved(mapError(error))
        }
    }

    private func finish(_ url: URL, source: OriginalSource, ticket: OperationTicket, move: Bool) async -> DeliveryOutcome {
        guard move, contract.versionCheckedInSameChange else {
            return .saved(url: url, source: .untouched)
        }
        if ownerProblem(ticket) != nil {
            return .saved(url: url, source: .unknown)
        }
        trashCalls += 1
        switch await trash(source, ticket) {
        case .receipt(let id) where !id.isEmpty:
            return .saved(url: url, source: .trashed(receiptID: id))
        case .refused(let code):
            return .saved(url: url, source: .retained(code))
        case .receipt, .lost:
            return .saved(url: url, source: .unknown)
        }
    }

    private func match(_ stat: DeliveryStat, _ source: OriginalSource, _ ticket: OperationTicket) -> DeliveryStat? {
        guard stat.path == source.path, stat.version == source.version, !stat.version.isEmpty,
              stat.size == source.size, stat.size >= 0, stat.deviceID == ticket.key.owner.deviceID else { return nil }
        return stat
    }

    private func mismatch(_ stat: DeliveryStat, _ source: OriginalSource, _ ticket: OperationTicket) -> OperationCode {
        if stat.version.isEmpty || source.version.isEmpty { return .invalid }
        if stat.deviceID != ticket.key.owner.deviceID { return .targetChanged }
        return .targetChanged
    }

    private func ownerProblem(_ ticket: OperationTicket) -> OperationCode? {
        guard let owner = currentOwner() else { return .targetChanged }
        if owner.deviceID != ticket.key.owner.deviceID { return .targetChanged }
        if owner.generation != ticket.key.owner.generation { return .cancelled }
        if ContinuousClock().now > ticket.deadline { return .timedOut }
        return nil
    }

    private func commit(_ staged: StagedOriginal, to destination: URL) throws -> URL {
        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var sawExisting = false
        for name in candidateNames(destination) {
            if FileManager.default.fileExists(atPath: name.path) {
                sawExisting = true
                continue
            }
            do {
                try place(staged.temporaryURL, at: name)
                return name
            } catch {
                if isExist(error) {
                    sawExisting = true
                    continue
                }
                throw error
            }
        }
        if sawExisting { throw OperationFault(layer: .local, code: .conflict, rawCode: nil, phase: .replied, message: "没有覆盖") }
        throw OperationFault(layer: .local, code: .unavailable, rawCode: nil, phase: .replied, message: "没有保存")
    }

    private func candidateNames(_ destination: URL) -> [URL] {
        if collision == .conflict { return [destination] }
        let folder = destination.deletingLastPathComponent()
        let base = destination.deletingPathExtension().lastPathComponent
        let ext = destination.pathExtension
        var names = [destination]
        for number in 2..<1000 {
            let suffix = ext.isEmpty ? "" : "." + ext
            names.append(folder.appendingPathComponent(base + "-\(number)" + suffix))
        }
        return names
    }

    private func place(_ staged: URL, at final: URL) throws {
        if forceCopy || !sameVolume(staged, final) {
            try copyBounded(from: staged, to: final)
            lastUsedCopy = true
            return
        }
        let temp = final.deletingLastPathComponent().appendingPathComponent(".ps-\(UUID().uuidString)")
        if rename(staged.path, temp.path) != 0 {
            if errno == EXDEV {
                try copyBounded(from: staged, to: final)
                lastUsedCopy = true
                return
            }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if renamex_np(temp.path, final.path, 4) != 0 {
            let code = errno
            if code == EEXIST {
                _ = rename(temp.path, staged.path)
                throw POSIXError(.EEXIST)
            }
            _ = unlink(temp.path)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        lastUsedCopy = false
    }

    private func copyBounded(from: URL, to: URL) throws {
        let expected = (try? FileManager.default.attributesOfItem(atPath: from.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard expected >= 0 else { throw FileTransfer.Failure.incomplete }
        let out = open(to.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        guard out >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let inp = open(from.path, O_RDONLY)
        guard inp >= 0 else {
            let code = errno
            _ = close(out)
            _ = unlink(to.path)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        defer { _ = close(inp); _ = close(out) }
        let capacity = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        var remaining = expected
        while remaining > 0 {
            let chunk = min(Int(remaining), capacity)
            let count = read(inp, buffer, chunk)
            if count < 0 {
                let code = errno
                _ = unlink(to.path)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            if count == 0 {
                _ = unlink(to.path)
                throw FileTransfer.Failure.incomplete
            }
            var sent = 0
            while sent < count {
                let wrote = write(out, buffer.advanced(by: sent), count - sent)
                if wrote < 0 {
                    let code = errno
                    _ = unlink(to.path)
                    throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
                }
                sent += wrote
            }
            remaining -= Int64(count)
        }
        if fsync(out) != 0 {
            let code = errno
            _ = unlink(to.path)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    private func sameVolume(_ staged: URL, _ final: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeIdentifierKey]
        let left = try? staged.resourceValues(forKeys: keys).volumeIdentifier as? NSObject
        let right = try? final.deletingLastPathComponent().resourceValues(forKeys: keys).volumeIdentifier as? NSObject
        if let left, let right { return left.isEqual(right) }
        return true
    }

    private func isExist(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NSPOSIXErrorDomain && ns.code == Int(POSIXError.EEXIST.rawValue)
    }

    private func mapError(_ error: Error) -> OperationCode {
        if let failure = error as? FileTransfer.Failure {
            return failure == .refused ? .denied : .incomplete
        }
        if let fault = error as? OperationFault { return fault.code }
        if let failure = error as? DeliveryFailure { return failure.code }
        if error is CancellationError { return .cancelled }
        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timedOut
            default: return .unavailable
            }
        }
        return mapIO(error)
    }

    private func mapIO(_ error: Error) -> OperationCode {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain {
            switch ns.code {
            case Int(POSIXError.ENOSPC.rawValue): return .diskFull
            case Int(POSIXError.EACCES.rawValue), Int(POSIXError.EROFS.rawValue), Int(POSIXError.EPERM.rawValue): return .denied
            default: break
            }
        }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return .diskFull }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteNoPermissionError { return .denied }
        return .unavailable
    }
}

/// One share GET into a file. The session lives only for this stage.
final class ShareOriginalDownload: NSObject, OriginalDownloading, @unchecked Sendable {
    let endpoint: String
    let token: String
    let cap: Int64

    init(endpoint: String, token: String, cap: Int64 = FileShare.maxShareBytes) {
        self.endpoint = endpoint
        self.token = token
        self.cap = cap
    }

    func stage(_ source: OriginalSource, ticket: OperationTicket, in folder: URL) async throws -> StagedOriginal {
        guard source.size >= 0, source.size <= cap,
              var request = FileShare.pullRequest(path: source.path, size: source.size, endpoint: endpoint, token: token) else {
            throw FileTransfer.Failure.refused
        }
        request.timeoutInterval = 20
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("staged-\(UUID().uuidString)")
        let bridge = DownloadBridge(cap: cap, destination: destination)
        let session = URLSession(configuration: .ephemeral, delegate: bridge, delegateQueue: nil)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<StagedOriginal, Error>) in
            bridge.resume(session.downloadTask(with: request), continuation)
        }
    }
}

private final class DownloadBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let cap: Int64
    let destination: URL
    let lock = NSLock()
    var continuation: CheckedContinuation<StagedOriginal, Error>?
    var task: URLSessionDownloadTask?
    var expected: Int64 = -1
    var written: Int64 = 0
    var moved = false
    var length: Int64 = -1
    var moveError: Error?
    var overCap = false

    init(cap: Int64, destination: URL) {
        self.cap = cap
        self.destination = destination
    }

    func resume(_ task: URLSessionDownloadTask, _ continuation: CheckedContinuation<StagedOriginal, Error>) {
        lock.lock()
        self.task = task
        self.continuation = continuation
        lock.unlock()
        task.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                     newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                     totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.lock()
        written = totalBytesWritten
        if totalBytesExpectedToWrite > 0 { expected = totalBytesExpectedToWrite }
        let stop = totalBytesWritten > cap || (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > cap)
        if stop { overCap = true }
        lock.unlock()
        if stop { downloadTask.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let http = downloadTask.response as? HTTPURLResponse
        guard http?.statusCode == 200 else {
            moveError = FileTransfer.Failure.incomplete
            return
        }
        if let raw = http?.value(forHTTPHeaderField: "Content-Length"), let declared = Int64(raw), declared > cap {
            overCap = true
            moveError = FileTransfer.Failure.incomplete
            return
        }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            let size = (try FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? -1
            if size < 0 || size > cap {
                try? FileManager.default.removeItem(at: destination)
                overCap = true
                moveError = FileTransfer.Failure.incomplete
                return
            }
            if let raw = http?.value(forHTTPHeaderField: "Content-Length"), let declared = Int64(raw), declared != size {
                try? FileManager.default.removeItem(at: destination)
                moveError = FileTransfer.Failure.incomplete
                return
            }
            moved = true
            length = size
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let localMoved = moved
        let localLength = length
        let localError = moveError
        let localExpected = expected
        let localWritten = written
        let localOver = overCap
        let dest = destination
        self.task = nil
        lock.unlock()
        guard let cont else { return }
        // Resume off the session queue so releasing the session cannot wait on this callback.
        let resume: (Result<StagedOriginal, Error>) -> Void = { result in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(with: result) }
        }
        if let localError {
            if localMoved { try? FileManager.default.removeItem(at: dest) }
            resume(.failure(localError))
            return
        }
        if localOver {
            try? FileManager.default.removeItem(at: dest)
            resume(.failure(FileTransfer.Failure.incomplete))
            return
        }
        if let error {
            try? FileManager.default.removeItem(at: dest)
            let http = task.response as? HTTPURLResponse
            let declared = task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : localExpected
            let received = max(task.countOfBytesReceived, localWritten)
            if declared > 0, received < declared {
                resume(.failure(FileTransfer.Failure.incomplete))
                return
            }
            if http?.statusCode == 200, localExpected > localWritten {
                resume(.failure(FileTransfer.Failure.incomplete))
                return
            }
            resume(.failure(error))
            return
        }
        guard let http = task.response as? HTTPURLResponse, http.statusCode == 200, localMoved, localLength >= 0 else {
            try? FileManager.default.removeItem(at: dest)
            resume(.failure(FileTransfer.Failure.incomplete))
            return
        }
        resume(.success(StagedOriginal(temporaryURL: dest, length: localLength)))
    }
}
