import Foundation

struct TransferRoute: Equatable, Sendable {
    let owner: OperationOwner
    let endpoint: String
    let token: String
}

enum TransferPurpose: Equatable, Sendable {
    case place
    case install
}

/// 拖到手机的文件一次送一份。每一项记住自己的设备和尝试，不复用上一项的地址。
@MainActor
final class TransferQueue: ObservableObject {
    struct Item: Identifiable {
        let id: UUID
        let key: OperationKey
        let purpose: TransferPurpose
        var attemptID: UUID
        /// Name on the share stream. A drag into the current folder uses an ASCII temporary name.
        let name: String
        /// Name shown in the queue and spoken when a batch ends.
        var displayName: String
        /// Phone path to move the uploaded file to. Nil leaves it in Download/手机工位.
        var destination: String?
        let file: URL
        let total: Int64
        var sent: Int64
        var state: State
        var taskID: Int?
        var scoped: Bool
        var started: Date?
        /// Why the last attempt failed. Empty while queued, sending, or done.
        var detail: String = ""
    }

    enum State: Equatable {
        case queued
        case sending
        case done
        case failed
        case cancelled
    }

    @Published private(set) var items: [Item] = []
    /// Called once after an attempt leaves the active slot. A failure does not stop the next item.
    var onFinished: ((Item) -> Void)?
    /// Called when an attempt actually starts. Install registration happens before this.
    var onStarted: ((Item) -> Void)?
    /// Called when a failed attempt is queued again under the same transfer.
    var onRetry: ((Item) -> Void)?
    /// Current session for this owner. Nil means the item must not be sent anywhere.
    var routeFor: (OperationOwner) -> TransferRoute? = { _ in nil }
    var beginScope: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
    var endScope: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    /// Test double. Nil uses the real upload session.
    var uploader: ((URLRequest, URL) -> Int)?
    var cancelUpload: ((Int) -> Void)?

    private let bridge: TransferBridge
    private let session: URLSession
    private var active: UUID?
    private var task: URLSessionUploadTask?
    private var inflight: Inflight?
    private var pumpScheduled = false
    private var pumping = false

    private struct Inflight {
        let transferID: UUID
        let taskID: Int
        let generation: UUID
    }

    init() {
        let bridge = TransferBridge()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30 * 60
        config.timeoutIntervalForResource = 30 * 60
        session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)
        self.bridge = bridge
        bridge.onProgress = { [weak self] task, sent in
            Task { @MainActor in self?.note(task: task, sent: sent) }
        }
        bridge.onFinish = { [weak self] task, status, error in
            Task { @MainActor in self?.receive(task: task, status: status, error: error) }
        }
    }

    @discardableResult
    func enqueue(name: String, file: URL, total: Int64, owner: OperationOwner, purpose: TransferPurpose,
                 displayName: String? = nil, destination: String? = nil, transferID: UUID? = nil) -> UUID {
        let id = transferID ?? UUID()
        let scoped = beginScope(file)
        items.append(Item(id: id, key: OperationKey(owner: owner, taskID: UUID()), purpose: purpose,
                          attemptID: UUID(), name: name, displayName: displayName ?? name, destination: destination,
                          file: file, total: total, sent: 0, state: .queued, taskID: nil, scoped: scoped, started: nil))
        trim()
        schedulePump()
        return id
    }

    func cancel(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch items[index].state {
        case .queued:
            end(at: index, state: .cancelled, detail: "")
        case .sending:
            let taskID = items[index].taskID
            end(at: index, state: .cancelled, detail: "")
            if let taskID { cancelTask(taskID) }
        case .done, .failed, .cancelled:
            break
        }
    }

    func retry(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].state == .failed else { return }
        guard routeFor(items[index].key.owner) != nil else {
            items[index].detail = "传送目标已经变化，没有发送。"
            return
        }
        if !items[index].scoped {
            items[index].scoped = beginScope(items[index].file)
        }
        items[index].attemptID = UUID()
        items[index].state = .queued
        items[index].sent = 0
        items[index].taskID = nil
        items[index].started = nil
        items[index].detail = ""
        onRetry?(items[index])
        schedulePump()
    }

    /// Drop queued and in-flight work whose owner is no longer the current session.
    func noteOwnerChanged() {
        let ids = items.map(\.id)
        for id in ids {
            guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
            guard items[index].state == .queued || items[index].state == .sending else { continue }
            guard routeFor(items[index].key.owner) == nil else { continue }
            let taskID = items[index].taskID
            let sending = items[index].state == .sending
            end(at: index, state: .failed, detail: "传送目标已经变化，没有发送。")
            if sending, let taskID { cancelTask(taskID) }
        }
    }

    func receive(task id: Int, status: Int?, error: Error?) {
        guard let flight = inflight, flight.taskID == id else { return }
        guard let index = items.firstIndex(where: { $0.id == flight.transferID }) else { return }
        guard items[index].state == .sending, items[index].taskID == id,
              items[index].key.owner.generation == flight.generation else { return }
        guard routeFor(items[index].key.owner)?.owner.generation == flight.generation else {
            end(at: index, state: .failed, detail: "传送目标已经变化，没有发送。")
            return
        }
        let cancelled = (error as NSError?)?.domain == NSURLErrorDomain && (error as NSError?)?.code == NSURLErrorCancelled
        if cancelled {
            end(at: index, state: .cancelled, detail: "")
        } else if error == nil, status == 204 {
            items[index].sent = items[index].total
            end(at: index, state: .done, detail: "")
        } else if let error {
            end(at: index, state: .failed, detail: error.localizedDescription)
        } else if let status {
            end(at: index, state: .failed, detail: "HTTP \(status)")
        } else {
            end(at: index, state: .failed, detail: "")
        }
    }

    /// Lets a test observe the deferred pump without spinning on a timer.
    func flush() async {
        for _ in 0..<8 {
            await Task.yield()
            if !pumpScheduled { return }
        }
    }

    private func schedulePump() {
        guard !pumpScheduled else { return }
        pumpScheduled = true
        Task { @MainActor in
            self.pumpScheduled = false
            self.pump()
        }
    }

    private func pump() {
        if pumping { return }
        pumping = true
        defer { pumping = false }
        while active == nil, let index = items.firstIndex(where: { $0.state == .queued }) {
            guard let route = routeFor(items[index].key.owner) else {
                end(at: index, state: .failed, detail: "传送目标已经变化，没有发送。")
                continue
            }
            guard let request = FileShare.uploadRequest(name: items[index].name, size: items[index].total,
                                                        endpoint: route.endpoint, token: route.token) else {
                end(at: index, state: .failed, detail: "这个文件名不能经分享头传送")
                continue
            }
            let transferID = items[index].id
            let generation = items[index].key.owner.generation
            let taskID = startUpload(request, file: items[index].file)
            guard let started = items.firstIndex(where: { $0.id == transferID }), items[started].state == .queued else {
                cancelTask(taskID)
                continue
            }
            items[started].taskID = taskID
            items[started].state = .sending
            items[started].started = Date()
            onStarted?(items[started])
            active = transferID
            inflight = Inflight(transferID: transferID, taskID: taskID, generation: generation)
        }
    }

    private func startUpload(_ request: URLRequest, file: URL) -> Int {
        if let uploader { return uploader(request, file) }
        let upload = session.uploadTask(with: request, fromFile: file)
        task = upload
        upload.resume()
        return upload.taskIdentifier
    }

    private func cancelTask(_ id: Int) {
        if let cancelUpload {
            cancelUpload(id)
            return
        }
        if task?.taskIdentifier == id {
            task?.cancel()
        }
    }

    private func note(task id: Int, sent: Int64) {
        guard let flight = inflight, flight.taskID == id else { return }
        guard let index = items.firstIndex(where: { $0.id == flight.transferID }),
              items[index].state == .sending, items[index].taskID == id,
              items[index].key.owner.generation == flight.generation else { return }
        items[index].sent = min(sent, items[index].total)
    }

    private func end(at index: Int, state: State, detail: String) {
        guard items[index].state == .queued || items[index].state == .sending else { return }
        let id = items[index].id
        items[index].state = state
        items[index].detail = detail
        items[index].taskID = nil
        releaseScope(at: index)
        if active == id {
            active = nil
            task = nil
            inflight = nil
        }
        let finished = items[index]
        onFinished?(finished)
        pump()
    }

    private func releaseScope(at index: Int) {
        guard items[index].scoped else { return }
        items[index].scoped = false
        endScope(items[index].file)
    }

    private func trim() {
        let finished = items.filter { $0.state == .done || $0.state == .failed || $0.state == .cancelled }
        let extra = finished.count - 20
        guard extra > 0 else { return }
        let drop = Set(finished.prefix(extra).map(\.id))
        items.removeAll { drop.contains($0.id) }
    }
}

private final class TransferBridge: NSObject, URLSessionTaskDelegate {
    var onProgress: ((Int, Int64) -> Void)?
    var onFinish: ((Int, Int?, Error?) -> Void)?

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        onProgress?(task.taskIdentifier, totalBytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        onFinish?(task.taskIdentifier, status, error)
    }
}
