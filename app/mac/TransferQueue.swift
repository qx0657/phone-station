import Foundation

/// 拖到手机的文件一次送一份。失败可以重试，传送中可以取消。不把整份文件读进内存。
@MainActor
final class TransferQueue: ObservableObject {
    struct Item: Identifiable {
        let id: UUID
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
    /// Called after an item leaves the queue's active slot. A failure does not stop the next item.
    var onFinished: ((Item) -> Void)?
    private let bridge: TransferBridge
    private let session: URLSession
    private var endpoint = ""
    private var token = ""
    private var active: UUID?
    private var task: URLSessionUploadTask?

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
            Task { @MainActor in self?.finish(task: task, status: status, error: error) }
        }
    }

    func enqueue(name: String, file: URL, total: Int64, endpoint: String, token: String,
                 displayName: String? = nil, destination: String? = nil) -> UUID {
        self.endpoint = endpoint
        self.token = token
        let scoped = file.startAccessingSecurityScopedResource()
        let id = UUID()
        items.append(Item(id: id, name: name, displayName: displayName ?? name, destination: destination,
                           file: file, total: total, sent: 0, state: .queued, taskID: nil, scoped: scoped, started: nil))
        trim()
        pump()
        return id
    }

    func cancel(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch items[index].state {
        case .queued:
            items[index].state = .cancelled
            releaseScope(at: index)
        case .sending:
            task?.cancel()
        case .done, .failed, .cancelled:
            break
        }
    }

    func retry(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].state == .failed else { return }
        if !items[index].scoped {
            items[index].scoped = items[index].file.startAccessingSecurityScopedResource()
        }
        items[index].state = .queued
        items[index].sent = 0
        items[index].taskID = nil
        items[index].started = nil
        items[index].detail = ""
        pump()
    }

    private func pump() {
        while active == nil, let index = items.firstIndex(where: { $0.state == .queued }) {
            guard let request = FileShare.uploadRequest(name: items[index].name, size: items[index].total, endpoint: endpoint, token: token) else {
                items[index].state = .failed
                items[index].detail = "这个文件名不能经分享头传送"
                releaseScope(at: index)
                onFinished?(items[index])
                continue
            }
            let upload = session.uploadTask(with: request, fromFile: items[index].file)
            items[index].taskID = upload.taskIdentifier
            items[index].state = .sending
            items[index].started = Date()
            active = items[index].id
            task = upload
            upload.resume()
        }
    }

    private func note(task id: Int, sent: Int64) {
        guard let index = items.firstIndex(where: { $0.taskID == id }), items[index].state == .sending else { return }
        items[index].sent = min(sent, items[index].total)
    }

    private func finish(task id: Int, status: Int?, error: Error?) {
        guard let index = items.firstIndex(where: { $0.taskID == id }) else { return }
        let cancelled = (error as NSError?)?.domain == NSURLErrorDomain && (error as NSError?)?.code == NSURLErrorCancelled
        if cancelled {
            items[index].state = .cancelled
            items[index].detail = ""
        } else if error == nil, status == 204 {
            items[index].state = .done
            items[index].sent = items[index].total
            items[index].detail = ""
        } else {
            items[index].state = .failed
            if let error {
                items[index].detail = error.localizedDescription
            } else if let status {
                items[index].detail = "HTTP \(status)"
            } else {
                items[index].detail = ""
            }
        }
        releaseScope(at: index)
        let finished = items[index]
        task = nil
        active = nil
        onFinished?(finished)
        pump()
    }

    private func releaseScope(at index: Int) {
        if items[index].scoped {
            items[index].file.stopAccessingSecurityScopedResource()
            items[index].scoped = false
        }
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
