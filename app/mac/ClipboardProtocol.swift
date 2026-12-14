import Foundation
import OSLog

struct PhoneFeatureState: Decodable, Equatable, Sendable {
    var master: Bool
    var selected: [String: Bool]
    var reasons: [String: String]?
    static let keys = ["clipboard", "notifications", "alerts", "files.read", "files.write", "open", "awake", "torch", "capture", "screen", "shell"]
    static func title(_ key: String) -> String {
        switch key {
        case "clipboard": return "共享剪贴板"
        case "notifications": return "手机通知 → Mac"
        case "alerts": return "电脑提醒 → 手机"
        case "files.read": return "文件读取"
        case "files.write": return "文件修改"
        case "open": return "在手机打开文件"
        case "awake": return "电脑控制保持亮屏"
        case "torch": return "电脑控制手电筒"
        case "capture": return "截取画面"
        case "screen": return "投屏、录屏与操控"
        case "shell": return "Shell 与 APK 安装"
        default: return key
        }
    }
    func allows(_ key: String) -> Bool { master && selected[key] == true }
    static func adb(_ output: String) -> PhoneFeatureState? {
        let all = output.replacingOccurrences(of: "\r", with: "").split(separator: "\n").map(String.init)
        guard all.count == keys.count + 1 || all.count == keys.count + 3 else { return nil }
        let lines = Array(all.prefix(keys.count + 1))
        guard lines.allSatisfy({ $0 == "0" || $0 == "1" }) else { return nil }
        return PhoneFeatureState(master: lines[0] == "1", selected: Dictionary(uniqueKeysWithValues: zip(keys, lines.dropFirst().map { $0 == "1" })))
    }
}

/// Read-only settings already projected by the phone; unknown legacy choices stay unknown.
struct PhoneConnectionPreferences: Equatable {
    var localMcp: Bool?
    var remote: Bool?
    static func adb(_ output: String) -> PhoneConnectionPreferences? {
        let lines = output.replacingOccurrences(of: "\r", with: "").split(separator: "\n").map(String.init)
        guard lines.count == PhoneFeatureState.keys.count + 3 else { return nil }
        func flag(_ value: String) -> Bool? { value == "1" ? true : value == "0" ? false : nil }
        return PhoneConnectionPreferences(localMcp: flag(lines[lines.count - 2]), remote: flag(lines[lines.count - 1]))
    }
}

enum RemoteFeature {
    case clipboard, notifications, screen, capture, controls, shell, install, fileAccess
    var scopes: [String] {
        switch self {
        case .clipboard, .notifications: return ["personal"]
        case .screen: return ["screen"]
        case .capture: return ["controls", "files.read"]
        case .controls: return ["controls"]
        case .shell: return ["shell"]
        case .install: return ["files.read", "files.write", "shell"]
        case .fileAccess: return ["files.read", "files.write", "controls"]
        }
    }
    var title: String {
        switch self {
        case .clipboard: return "远程剪贴板"
        case .notifications: return "远程通知接收"
        case .screen: return "远程投屏"
        case .capture: return "远程截图下载"
        case .controls: return "远程手机控件"
        case .shell: return "远程 Shell"
        case .install: return "远程安装"
        case .fileAccess: return "远程文件访问"
        }
    }
}

struct RemotePermissionBlocker: Equatable {
    var title: String
    var detail: String
    var scopes: [String]
    var canResolve: Bool { !scopes.isEmpty }
}

struct RemoteAccessState {
    static let scopes = ["files.read", "files.write", "personal", "controls", "screen", "shell"]
    var checked = false
    var permissions: [String: Bool]?
    var failure: String?
    static var legacy: RemoteAccessState { RemoteAccessState(checked: true) }
    static func title(_ scope: String) -> String {
        switch scope {
        case "files.read": return "文件读取"
        case "files.write": return "文件修改"
        case "personal": return "剪贴板与通知"
        case "controls": return "手机控件与提醒"
        case "screen": return "投屏与操控"
        case "shell": return "Shell 与安装"
        default: return "远程访问范围"
        }
    }
    func blocker(for features: [RemoteFeature]) -> RemotePermissionBlocker? {
        if let failure { return RemotePermissionBlocker(title: "远程访问范围暂未确认", detail: failure, scopes: []) }
        guard checked else { return RemotePermissionBlocker(title: "正在检查远程访问范围", detail: "确认手机授权后再操作。", scopes: []) }
        guard let permissions else { return nil } // Older phones have no scope metadata.
        let needed = Set(features.flatMap(\.scopes))
        let missing = Self.scopes.filter { needed.contains($0) && permissions[$0] != true }
        guard !missing.isEmpty else { return nil }
        let name = features.count == 1 ? features[0].title : "远程操作"
        return RemotePermissionBlocker(title: name + "未授权", detail: "请在手机允许「" + missing.map(Self.title).joined(separator: "、") + "」。", scopes: missing)
    }
}

struct ClipboardClip: Codable, Equatable {
    var kind: String
    var text: String?
    static let empty = ClipboardClip(kind: "empty", text: nil)
    var preview: String {
        switch kind {
        case "text": return text?.isEmpty == false ? text! : "空文字"
        case "sensitive": return "敏感内容已跳过"
        case "unsupported": return "当前内容已跳过"
        case "image": return "Mac 图片"
        case "oversize": return "文字超过 100000 字，已跳过"
        case "locked": return "手机已锁定，解锁后继续"
        default: return "剪贴板为空"
        }
    }
}

struct ClipboardSnapshot: Decodable {
    var shared: Bool
    var automatic: Bool
    var phone: ClipboardClip?
    var phoneVersion: String
    var macOnline: Bool
    var appliedMac: Bool?
    var error: String?
    var recoverySupported: Bool? = nil
    var sessionId: String? = nil
    var availability: ClipboardAvailability? = nil
    var images: Bool? = nil
    var imagesSupported: Bool? = nil
    var savedImage: Bool? = nil
    var imageError: String? = nil
    var phoneCopiedAt: Int64? = nil
    var phoneClock: Int64? = nil
}

/// 手机复制到写入 Mac 剪贴板的毫秒数。两端都是墙钟；时钟差按这次请求的往返中点估计，误差不超过往返的一半。
enum ClipboardLatency {
    static func estimate(copiedAt: Int64, phoneClock: Int64, sentAt: Double, receivedAt: Double,
                         writtenAt: Double) -> (ms: Int, uncertainty: Int)? {
        guard copiedAt > 0, phoneClock > 0, receivedAt >= sentAt, writtenAt >= receivedAt else { return nil }
        let half = (receivedAt - sentAt) / 2
        let offset = Double(phoneClock) - (sentAt + half)
        let latency = writtenAt - (Double(copiedAt) - offset)
        // 超出误差的负值说明时钟或时间戳不可信；一小时以上是离线后补送的旧复制。
        guard latency >= -half, latency < 3_600_000 else { return nil }
        return (Int(max(0, latency).rounded()), Int(half.rounded()))
    }
}

struct ClipboardAvailability: Decodable {
    var status: String
    var reason: String
    var action: String
    var ready: Bool
}

struct ClipboardLocalState {
    var count: Int
    var clip: ClipboardClip
}

/// A failed request is never replayed. Only a later copy can resume against a fresh phone version.
struct ClipboardRecovery {
    static let window: TimeInterval = 30
    enum Decision: Equatable { case baseline, sendNewCopy, receivePhoneCopy }
    private struct Checkpoint {
        var phoneVersion: String
        var sessionId: String?
        var macCount: Int
        var time: TimeInterval
    }
    private var checkpoint: Checkpoint?
    private var attemptedCount: Int?
    private(set) var recovering = false

    mutating func sent(count: Int) { attemptedCount = count }
    mutating func interrupted() { recovering = checkpoint != nil }
    mutating func reset() { checkpoint = nil; attemptedCount = nil; recovering = false }
    mutating func succeeded(_ snapshot: ClipboardSnapshot, count: Int, now: TimeInterval) {
        guard snapshot.shared, snapshot.automatic, snapshot.error == nil,
              snapshot.phone?.kind == "text" || snapshot.phone?.kind == "empty" else { reset(); return }
        checkpoint = Checkpoint(phoneVersion: snapshot.phoneVersion, sessionId: snapshot.sessionId, macCount: count, time: now)
        attemptedCount = count
        recovering = false
    }
    func decision(_ snapshot: ClipboardSnapshot, local: ClipboardLocalState, now: TimeInterval) -> Decision {
        guard recovering, let checkpoint, let attemptedCount,
              now >= checkpoint.time, now - checkpoint.time < Self.window,
              snapshot.recoverySupported == true, snapshot.shared, snapshot.automatic, snapshot.error == nil,
              snapshot.sessionId == checkpoint.sessionId,
              snapshot.phone?.kind == "text" || snapshot.phone?.kind == "empty" else { return .baseline }
        if snapshot.phoneVersion == checkpoint.phoneVersion,
           local.count > attemptedCount, local.clip.kind == "text" { return .sendNewCopy }
        if snapshot.phoneVersion != checkpoint.phoneVersion, local.count == checkpoint.macCount,
           local.clip.kind == "text" || local.clip.kind == "empty" { return .receivePhoneCopy }
        return .baseline
    }
}

/// Never apply a reply over a newer local copy or replay clipboard data after reconnecting.
struct ClipboardSyncPolicy {
    private(set) var phoneVersion: String?
    private var sessionId: String?
    mutating func disconnect() { phoneVersion = nil; sessionId = nil }
    mutating func receive(_ snapshot: ClipboardSnapshot, sentCount: Int, currentCount: Int,
                          current: ClipboardClip, baseline: Bool) -> String? {
        defer { phoneVersion = snapshot.phoneVersion; sessionId = snapshot.sessionId }
        guard !baseline, snapshot.shared, snapshot.automatic, snapshot.error == nil,
              sessionId == snapshot.sessionId,
              let prior = phoneVersion, prior != snapshot.phoneVersion,
              sentCount == currentCount, snapshot.appliedMac != true,
              current.kind == "text" || current.kind == "empty",
              snapshot.phone?.kind == "text", let text = snapshot.phone?.text,
              current.text != text else { return nil }
        return text
    }
}

/// One App request at a time. The deadline is fixed when the request joins this queue.
actor StationRPCQueue {
    private final class Slot {
        let id: UUID
        let priority: Int
        let deadline: ContinuousClock.Instant?
        let operation: () async throws -> Data
        let reply: CheckedContinuation<Data, Error>
        var expire: Task<Void, Never>?
        private var resumed = false
        init(id: UUID, priority: Int, deadline: ContinuousClock.Instant?, operation: @escaping () async throws -> Data,
             reply: CheckedContinuation<Data, Error>) {
            self.id = id
            self.priority = priority
            self.deadline = deadline
            self.operation = operation
            self.reply = reply
        }
        func finish(_ result: Result<Data, Error>) {
            guard !resumed else { return }
            resumed = true
            expire?.cancel()
            reply.resume(with: result)
        }
    }
    private var pending: [Slot] = []
    private var running: (UUID, Task<Void, Never>)?
    private var preferredCount = 0
    private var completed = 0
    private var failures = 0
    private var peakWaiting = 0
    private var reportAt = ProcessInfo.processInfo.systemUptime
    private let clock = ContinuousClock()
    private let logger = Logger(subsystem: "com.qx0657.phonestation", category: "rpc")
    var waitingCount: Int { pending.count }

    func run(priority: Int, operation: @escaping () async throws -> Data) async throws -> Data {
        try await run(priority: priority, deadline: nil, operation: operation)
    }
    func run(priority: Int, deadline: ContinuousClock.Instant?, operation: @escaping () async throws -> Data) async throws -> Data {
        let id = UUID()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { reply in
                let slot = Slot(id: id, priority: priority, deadline: deadline, operation: operation, reply: reply)
                guard !Task.isCancelled else { slot.finish(.failure(CancellationError())); return }
                guard pending.count < 64 else {
                    slot.finish(.failure(ClipboardRPC.Failure(message: "请求队列已满，本次尚未执行"))); return
                }
                if let deadline, clock.now >= deadline {
                    slot.finish(.failure(ClipboardRPC.Failure(message: ClipboardRPC.notSentMessage))); return
                }
                pending.append(slot)
                arm(slot)
                peakWaiting = max(peakWaiting, pending.count)
                startNext()
            }
        }, onCancel: { Task { await self.cancel(id) } })
    }
    private func arm(_ slot: Slot) {
        guard let deadline = slot.deadline else { return }
        let id = slot.id
        slot.expire = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            self.expire(id)
        }
    }
    private func expire(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let slot = pending.remove(at: index)
        slot.finish(.failure(ClipboardRPC.Failure(message: ClipboardRPC.notSentMessage)))
        if running == nil { startNext() }
    }
    private func cancel(_ id: UUID) {
        if let index = pending.firstIndex(where: { $0.id == id }) {
            pending.remove(at: index).finish(.failure(CancellationError()))
        } else if running?.0 == id { running?.1.cancel() }
    }
    private func startNext() {
        guard running == nil, !pending.isEmpty else { return }
        // User actions go first, but a stream of copies cannot starve diagnostics.
        let index = preferredCount >= 3 ? 0 : pending.indices.min { pending[$0].priority < pending[$1].priority }!
        let slot = pending[index]
        if let deadline = slot.deadline, clock.now >= deadline {
            pending.remove(at: index)
            slot.finish(.failure(ClipboardRPC.Failure(message: ClipboardRPC.notSentMessage)))
            startNext()
            return
        }
        preferredCount = index == 0 ? 0 : preferredCount + 1
        pending.remove(at: index)
        slot.expire?.cancel()
        let task = Task {
            let result: Result<Data, Error>
            do {
                try Task.checkCancellation()
                let data = try await slot.operation()
                try Task.checkCancellation()
                result = .success(data)
            } catch { result = .failure(error); failures += 1 }
            completed += 1
            let now = ProcessInfo.processInfo.systemUptime
            if now - reportAt >= 30 {
                logger.notice("MCP scheduler: completed=\(self.completed), failed=\(self.failures), peakWaiting=\(self.peakWaiting)")
                completed = 0; failures = 0; peakWaiting = 0; reportAt = now
            }
            slot.finish(result)
            running = nil
            startNext()
        }
        running = (slot.id, task)
    }
}

final class StationHTTPDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum ClipboardRPC {
    private static let queue = StationRPCQueue()
    private static let logger = Logger(subsystem: "com.qx0657.phonestation", category: "rpc")
    /// 网关或手机令牌被拒时刷新本地转发。挂起等待不占这条单请求队列。
    static var onUnauthorized: (@MainActor () -> Void)?
    /// Tests replace the HTTP send. A nil result keeps the real request. Production leaves this nil.
    static var testSend: ((String, String, String, [String: Any], TimeInterval) async throws -> Data?)?
    static func noteUnauthorized() {
        let notify = onUnauthorized
        Task { @MainActor in notify?() }
    }
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration, delegate: StationHTTPDelegate(), delegateQueue: nil)
    }()
    struct Failure: LocalizedError {
        let message: String
        var code: String? = nil
        var layer: FailureLayer = .local
        var rawCode: String? = nil
        /// True only when `code` was read from an MCP tool envelope, not JSON-RPC `error.data.code`.
        var fromTool = false
        var errorDescription: String? { message }
    }
    static let notSentMessage = "这次请求还没发出就超时了。"
    static func call(endpoint: String, token: String, name: String, arguments: [String: Any]) async throws -> Data {
        try await call(endpoint: endpoint, token: token, name: name, arguments: arguments, timeout: 8)
    }
    static func call(endpoint: String, token: String, name: String, arguments: [String: Any], timeout: TimeInterval,
                     onStart: (() async throws -> Void)? = nil) async throws -> Data {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(timeout))
        let queuedAt = ProcessInfo.processInfo.systemUptime
        let priority: Int
        switch name {
        case "station_clipboard_exchange", "station_clipboard_state", "station_notification_poll", "station_notification_icon",
             "clipboard.exchange", "clipboard.state", "notification.poll", "notification.icon":
            priority = 1
        case "station_device_status", "station_controls_status", "station_shell_status", "station_notification_status",
             "notification.status",
             "station_file_read_bytes", "station_file_write_bytes", "station_file_append_bytes":
            priority = 2
        default: priority = 0
        }
        return try await queue.run(priority: priority, deadline: deadline) {
            try await onStart?()
            try Task.checkCancellation()
            let remaining = deadline - clock.now
            guard remaining > .zero else { throw Failure(message: notSentMessage) }
            let limit = seconds(remaining)
            guard limit > 0 else { throw Failure(message: notSentMessage) }
            let startedAt = ProcessInfo.processInfo.systemUptime
            do {
                let data = try await send(endpoint: endpoint, token: token, name: name, arguments: arguments, timeout: limit)
                let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
                if elapsed >= 6 {
                    logger.notice("MCP slow reply: tool=\(name, privacy: .public), queueMs=\(Int((startedAt - queuedAt) * 1000)), requestMs=\(Int(elapsed * 1000))")
                }
                return data
            } catch {
                logger.notice("MCP request failed: tool=\(name, privacy: .public), queueMs=\(Int((startedAt - queuedAt) * 1000)), requestMs=\(Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)), code=\((error as NSError).code)")
                throw error
            }
        }
    }
    /// 长等待单独发出，避免挡住剪贴板、通知和控件请求。它仍使用自己的预算，预算用尽则不发送。
    static func callDetached(endpoint: String, token: String, name: String, arguments: [String: Any], timeout: TimeInterval) async throws -> Data {
        guard timeout > 0 else { throw Failure(message: notSentMessage) }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(timeout))
        try Task.checkCancellation()
        let remaining = deadline - clock.now
        let limit = seconds(remaining)
        guard limit > 0 else { throw Failure(message: notSentMessage) }
        return try await send(endpoint: endpoint, token: token, name: name, arguments: arguments, timeout: limit)
    }
    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1_000_000_000_000_000_000
    }
    private static func send(endpoint: String, token: String, name: String, arguments: [String: Any], timeout: TimeInterval) async throws -> Data {
        if let testSend, let data = try await testSend(endpoint, token, name, arguments, timeout) {
            return data
        }
        guard let url = URL(string: endpoint), url.scheme == "http", url.host == "127.0.0.1", url.path == "/mcp",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, !token.isEmpty else {
            throw Failure(message: "请先连接 MCP 服务")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": UUID().uuidString, "method": "tools/call",
            "params": ["name": name, "arguments": arguments]
        ])
        let (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            noteUnauthorized()
            throw Failure(message: "网关需要重新核对本地通道")
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let rpc = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(message: "手机暂时未连接，请检查 MCP 服务和手机版本")
        }
        if let error = rpc["error"] as? [String: Any] {
            let payload = error["data"] as? [String: Any]
            let raw = payload?["code"] as? String
            throw Failure(message: error["message"] as? String ?? "手机暂时未连接，请检查 MCP 服务和手机版本",
                          code: raw, layer: .rpc, rawCode: raw, fromTool: false)
        }
        guard let result = rpc["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]],
              let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            if structuredTool(name) {
                throw Failure(message: "结果无法读取", code: "badReply", layer: .payload, rawCode: "badReply", fromTool: false)
            }
            throw Failure(message: "手机暂时未连接，请检查 MCP 服务和手机版本")
        }
        if result["isError"] as? Bool == true {
            throw failure(fromToolText: text)
        }
        return Data(text.utf8)
    }

    /// 工具信封上的字符串码。JSON-RPC 的 data.code 走另一条构造，不能当成图库版本拒绝。
    static func failure(fromToolText text: String) -> Failure {
        let fields = OperationReading.toolFields(text)
        return Failure(message: fields.message, code: fields.rawCode, layer: .tool, rawCode: fields.rawCode, fromTool: true)
    }

    static func classify(tool: String, phase: String, input: String, reply: String?) -> OperationVerdict {
        OperationReading.classify(tool: tool, phase: phase, input: input, reply: reply)
    }

    static func structuredTool(_ name: String) -> Bool {
        let bare = name.hasPrefix("station_") ? String(name.dropFirst("station_".count)) : name
        switch bare {
        case "app_install", "storage_clean", "storage_batch", "media_albums", "media_items", "media_thumbnail", "media_delete",
             "trash_put", "trash_list", "trash_restore", "trash_purge":
            return true
        default:
            return false
        }
    }

    /// The phone emits `{"error": ...}`. The gateway often unwraps that into plain text such as `没有这个文件`.
    /// Keeping the plain text lets a missing file stay distinct from a transport failure.
    static func toolErrorMessage(_ text: String) -> String {
        let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8))
        if let detail = parsed as? [String: Any], let message = detail["error"] as? String {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? "请更新手机工位后重试" : plain
    }
}

struct OperationVerdict: Equatable {
    var layer: String?
    var state: String
    var code: String?
    var rawCode: String?
    var message: String
    var bytes: Int
    var dispatches: Int
    var completed: Bool { state == "completed" }
}

enum OperationReading {
    static func classify(tool: String, phase: String, input: String, reply: String?) -> OperationVerdict {
        let count = reply?.utf8.count ?? 0
        let dispatches = phase == "queued" ? 0 : 1
        let verdict: OperationVerdict
        guard let reply else {
            verdict = missing(tool: tool, phase: phase, input: input, dispatches: dispatches)
            return statusRead(tool, input) && verdict.completed ? replacing(verdict, dispatches: 0) : verdict
        }
        guard let node = JSONParser(reply).parse() else {
            return fault("payload", "uncertain", "badReply", nil, "结果无法读取", count, dispatches)
        }
        if let object = node.objectValue, object["jsonrpc"] != nil, let error = object["error"]?.objectValue {
            return rpc(error, count, dispatches)
        }
        if let object = node.objectValue, object["content"]?.arrayValue != nil {
            return mcp(object, count, dispatches)
        }
        let body = payload(tool, node, count, dispatches)
        return statusRead(tool, input) && body.completed ? replacing(body, dispatches: 0) : body
    }

    static func toolFields(_ text: String) -> (message: String, rawCode: String?) {
        var message = ClipboardRPC.toolErrorMessage(text)
        let raw = JSONParser(text).parse()?.objectValue?["code"]?.stringValue
        if let raw, mapCode(raw) == nil, !hasHan(message) {
            message = "请更新手机工位后重试"
        }
        return (message, raw)
    }

    static func mapCode(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw == "UNSUPPORTED_GALLERY_VERSION" { return "unsupported" }
        switch raw {
        case "invalid", "unsupported", "targetChanged", "denied", "busy", "timedOut", "badReply", "conflict", "notFound",
             "expired", "unavailable", "incomplete", "diskFull", "cancelled", "partial", "unknown":
            return raw
        default:
            return nil
        }
    }

    static func hasHan(_ text: String) -> Bool {
        text.contains { $0.unicodeScalars.contains { $0.value > 127 } }
    }

    private static func missing(tool: String, phase: String, input: String, dispatches: Int) -> OperationVerdict {
        if phase == "queued" {
            if duplicatePackages(tool, input) {
                return fault("tool", "rejected", "invalid", nil, "这次没有执行", 0, dispatches)
            }
            return fault("local", "rejected", "timedOut", nil, "这次没有执行", 0, dispatches)
        }
        if phase == "dispatched", tool.hasPrefix("trash_") {
            return fault("transport", "uncertain", "unknown", nil, "这次没有查到结果", 0, dispatches)
        }
        return fault("tool", "uncertain", "unknown", nil, "这次没有查到结果", 0, dispatches)
    }

    private static func rpc(_ error: [String: JSONNode], _ bytes: Int, _ dispatches: Int) -> OperationVerdict {
        let raw = error["data"]?.objectValue?["code"]?.stringValue
        let message = error["message"]?.stringValue.flatMap { hasHan($0) ? $0 : nil } ?? "请更新手机工位后重试"
        return fault("rpc", "rejected", mapCode(raw), raw, message, bytes, dispatches)
    }

    private static func mcp(_ reply: [String: JSONNode], _ bytes: Int, _ dispatches: Int) -> OperationVerdict {
        let text = reply["content"]?.arrayValue?.compactMap { item -> String? in
            guard item.objectValue?["type"]?.stringValue == "text" else { return nil }
            return item.objectValue?["text"]?.stringValue
        }.first
        let isError = reply["isError"]?.boolValue == true
        guard let text else { return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches) }
        if !isError {
            guard let inner = JSONParser(text).parse() else {
                return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches)
            }
            return payload("", inner, bytes, dispatches)
        }
        if let inner = JSONParser(text).parse()?.objectValue {
            let raw = inner["code"]?.stringValue
            var shown = inner["error"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let raw, mapCode(raw) == nil, !hasHan(shown) { shown = "请更新手机工位后重试" }
            if shown.isEmpty { shown = "请更新手机工位后重试" }
            return fault("tool", "rejected", mapCode(raw), raw, shown, bytes, dispatches)
        }
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return fault("tool", "rejected", nil, nil, plain.isEmpty ? "请更新手机工位后重试" : plain, bytes, dispatches)
    }

    private static func payload(_ tool: String, _ reply: JSONNode, _ bytes: Int, _ dispatches: Int) -> OperationVerdict {
        if tool == "app_install" { return install(reply, bytes, dispatches) }
        if tool == "meta.ping" { return OperationVerdict(layer: nil, state: "completed", code: nil, rawCode: nil, message: "", bytes: bytes, dispatches: dispatches) }
        if let object = reply.objectValue {
            if let error = object["error"]?.stringValue, !hasList(object) {
                let raw = object["code"]?.stringValue
                var shown = error
                if let raw, mapCode(raw) == nil, !hasHan(shown) { shown = "请更新手机工位后重试" }
                return fault("tool", "rejected", mapCode(raw), raw, shown, bytes, dispatches)
            }
            if hasList(object) {
                return OperationVerdict(layer: nil, state: "completed", code: nil, rawCode: nil, message: "", bytes: bytes, dispatches: dispatches)
            }
        }
        if reply.arrayValue != nil {
            return OperationVerdict(layer: nil, state: "completed", code: nil, rawCode: nil, message: "", bytes: bytes, dispatches: dispatches)
        }
        return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches)
    }

    private static func install(_ reply: JSONNode, _ bytes: Int, _ dispatches: Int) -> OperationVerdict {
        guard let object = reply.objectValue else {
            return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches)
        }
        if let timed = object["timedOut"] {
            guard let flag = timed.boolValue else {
                return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches)
            }
            if flag { return fault("payload", "uncertain", "timedOut", nil, "这次还没有完成", bytes, dispatches) }
        }
        guard let exit = object["exitCode"]?.integerValue, (0...255).contains(exit) else {
            return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches)
        }
        if exit != 0 { return fault("payload", "failed", nil, nil, "安装没有完成", bytes, dispatches) }
        if object["timedOut"]?.boolValue == false {
            return OperationVerdict(layer: nil, state: "completed", code: nil, rawCode: nil, message: "", bytes: bytes, dispatches: dispatches)
        }
        return fault("payload", "uncertain", "badReply", nil, "结果无法读取", bytes, dispatches)
    }

    private static func hasList(_ object: [String: JSONNode]) -> Bool {
        object.values.contains { $0.arrayValue != nil }
    }

    private static func duplicatePackages(_ tool: String, _ input: String) -> Bool {
        guard tool == "storage_clean" || tool == "storage_batch", let packages = JSONParser(input).parse()?.objectValue?["packages"]?.arrayValue else { return false }
        var seen = Set<String>()
        for item in packages {
            guard let name = item.stringValue else { return true }
            if !seen.insert(name).inserted { return true }
        }
        return false
    }

    private static func statusRead(_ tool: String, _ input: String) -> Bool {
        (tool == "storage_clean" || tool == "storage_batch") && JSONParser(input).parse()?.objectValue?["action"]?.stringValue == "status"
    }

    private static func replacing(_ verdict: OperationVerdict, dispatches: Int) -> OperationVerdict {
        var copy = verdict
        copy.dispatches = dispatches
        return copy
    }

    private static func fault(_ layer: String, _ state: String, _ code: String?, _ raw: String?, _ message: String, _ bytes: Int, _ dispatches: Int) -> OperationVerdict {
        OperationVerdict(layer: layer, state: state, code: code, rawCode: raw, message: message, bytes: bytes, dispatches: dispatches)
    }
}

struct JSONNode {
    enum Kind { case null, bool(Bool), number(String), string(String), array([JSONNode]), object([String: JSONNode]) }
    let kind: Kind
    var objectValue: [String: JSONNode]? { if case .object(let value) = kind { return value }; return nil }
    var arrayValue: [JSONNode]? { if case .array(let value) = kind { return value }; return nil }
    var stringValue: String? { if case .string(let value) = kind { return value }; return nil }
    var boolValue: Bool? { if case .bool(let value) = kind { return value }; return nil }
    var integerValue: Int? {
        guard case .number(let lex) = kind, lex.range(of: #"^(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil, let value = Int(lex), (0...255).contains(value) else { return nil }
        return value
    }
}

struct JSONParser {
    private let chars: [Character]
    private var index = 0
    init(_ text: String) { chars = Array(text) }

    func parse() -> JSONNode? {
        var copy = self
        guard let value = copy.value() else { return nil }
        copy.skip()
        return copy.index == copy.chars.count ? value : nil
    }

    private mutating func value() -> JSONNode? {
        skip()
        guard index < chars.count else { return nil }
        switch chars[index] {
        case "{": return object()
        case "[": return array()
        case "\"": return string().map { JSONNode(kind: .string($0)) }
        case "t": return literal("true") ? JSONNode(kind: .bool(true)) : nil
        case "f": return literal("false") ? JSONNode(kind: .bool(false)) : nil
        case "n": return literal("null") ? JSONNode(kind: .null) : nil
        default: return number()
        }
    }

    private mutating func object() -> JSONNode? {
        guard eat("{") else { return nil }
        var fields: [String: JSONNode] = [:]
        skip()
        if eat("}") { return JSONNode(kind: .object(fields)) }
        while true {
            skip()
            guard let key = string() else { return nil }
            skip()
            guard eat(":") , let item = value() else { return nil }
            fields[key] = item
            skip()
            if eat("}") { return JSONNode(kind: .object(fields)) }
            guard eat(",") else { return nil }
        }
    }

    private mutating func array() -> JSONNode? {
        guard eat("[") else { return nil }
        var items: [JSONNode] = []
        skip()
        if eat("]") { return JSONNode(kind: .array(items)) }
        while true {
            guard let item = value() else { return nil }
            items.append(item)
            skip()
            if eat("]") { return JSONNode(kind: .array(items)) }
            guard eat(",") else { return nil }
        }
    }

    private mutating func string() -> String? {
        guard eat("\"") else { return nil }
        var out = ""
        while index < chars.count {
            let char = chars[index]
            index += 1
            if char == "\"" { return out }
            if char != "\\" { out.append(char); continue }
            guard index < chars.count else { return nil }
            let escaped = chars[index]
            index += 1
            switch escaped {
            case "\"", "\\", "/": out.append(escaped)
            case "b": out.append("\u{08}")
            case "f": out.append("\u{0c}")
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "u":
                guard index + 4 <= chars.count else { return nil }
                let hex = String(chars[index..<index + 4])
                index += 4
                guard let scalar = UInt32(hex, radix: 16), let unicode = UnicodeScalar(scalar) else { return nil }
                out.append(Character(unicode))
            default: return nil
            }
        }
        return nil
    }

    private mutating func number() -> JSONNode? {
        let start = index
        if eat("-"), index >= chars.count { return nil }
        guard index < chars.count, chars[index].isNumber else { return nil }
        while index < chars.count, chars[index].isNumber { index += 1 }
        if index < chars.count, chars[index] == "." {
            index += 1
            guard index < chars.count, chars[index].isNumber else { return nil }
            while index < chars.count, chars[index].isNumber { index += 1 }
        }
        if index < chars.count, chars[index] == "e" || chars[index] == "E" {
            index += 1
            if index < chars.count, chars[index] == "+" || chars[index] == "-" { index += 1 }
            guard index < chars.count, chars[index].isNumber else { return nil }
            while index < chars.count, chars[index].isNumber { index += 1 }
        }
        return JSONNode(kind: .number(String(chars[start..<index])))
    }

    private mutating func literal(_ word: String) -> Bool {
        let token = Array(word)
        guard index + token.count <= chars.count, Array(chars[index..<index + token.count]) == token else { return false }
        index += token.count
        return true
    }

    private mutating func eat(_ token: Character) -> Bool {
        skip()
        guard index < chars.count, chars[index] == token else { return false }
        index += 1
        return true
    }

    private mutating func skip() {
        while index < chars.count, chars[index] == " " || chars[index] == "\n" || chars[index] == "\r" || chars[index] == "\t" { index += 1 }
    }
}
