import Combine
import Foundation

enum CleanCallError: Error, Equatable {
    case unsupported
    case denied
    case dropped
}

enum CleanBatchPlan: Equatable {
    case legacy
    case readOnlyPreview
    case submitWhenPreviewValid
    case requireFreshPreview

    static func decide(mac: Bool, gateway: Bool, phone: Bool) -> CleanBatchPlan {
        guard mac else { return .legacy }
        if !gateway && !phone { return .readOnlyPreview }
        if !gateway && phone { return .submitWhenPreviewValid }
        return .requireFreshPreview
    }
}

enum CleanFlow: String, Equatable {
    case idle, preview, confirming, sending, running, complete, partial, failed, unknown
}

@MainActor
final class CleanSession: ObservableObject, CleanServing {
    var transport: (@MainActor (String, [String: Any]) async throws -> Data)?
    var nowMs: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    let batchEnabled: Bool
    private(set) var plan: CleanBatchPlan
    private(set) var flow: CleanFlow = .idle
    private(set) var offer: CleanOffer?
    private(set) var selection: [String] = []
    private(set) var receipt: CleanReceipt?
    private(set) var legacyID: String?
    private(set) var notice = ""
    private(set) var readOnly = false
    private(set) var upgradeHint = false
    private(set) var actionsHidden = false
    private(set) var connected = false
    private(set) var executeSends = 0
    private(set) var statusSends = 0
    private(set) var deviceID: String?
    private var homeDevice: String?
    private var taskID = UUID()
    private let folder: URL
    private let file: URL

    init(folder: URL, enabled: Bool? = nil, defaults: UserDefaults = .standard, plan: CleanBatchPlan = .requireFreshPreview) {
        self.folder = folder
        self.file = folder.appendingPathComponent("clean.json")
        if let enabled {
            batchEnabled = enabled
        } else if let raw = defaults.object(forKey: "cleanBatchEnabled") as? String {
            batchEnabled = raw == "true"
        } else {
            batchEnabled = false
        }
        self.plan = self.batchEnabled ? plan : .legacy
        restore()
    }

    private(set) var legacyRows: [CleanTarget] = []
    var rows: [CleanTarget] { offer?.targets ?? legacyRows }
    var completedCount: Int { receipt?.items.filter { $0.state == .complete }.count ?? 0 }
    var notRunCount: Int { receipt?.items.filter { $0.state == .failed || $0.state == .skipped }.count ?? 0 }
    var unverifiedCount: Int { receipt?.items.filter { $0.state == .unknown }.count ?? 0 }
    var statusLine: String {
        guard receipt != nil else { return notice }
        return "已完成 \(completedCount)，未执行 \(notRunCount)，待核实 \(unverifiedCount)"
    }

    func confirmText(_ packages: [String]) -> String {
        let names = packages.sorted().joined(separator: "、")
        let bytes = offer?.targets.filter { packages.contains($0.package) }.reduce(Int64(0)) { $0 + $1.estimatedBytes } ?? 0
        return "清理 \(packages.count) 个应用的缓存，估计 \(bytes) 字节，无法恢复。目标：\(names)"
    }

    func bind(_ owner: OperationOwner?) {
        connected = owner != nil
        let device = owner?.deviceID
        if device != deviceID {
            if receipt == nil { resetPreview() }
            deviceID = device
        }
        actionsHidden = !connected || revoked || (homeDevice != nil && device != homeDevice)
        if !connected { notice = homeDevice == nil ? "" : "请先重新连接这台手机后再核对。" }
        objectWillChange.send()
    }

    private var revoked = false

    func revoke() {
        revoked = true
        actionsHidden = true
        if receipt == nil { resetPreview() }
        notice = "权限已收回，这次操作已收起。"
        objectWillChange.send()
    }

    func leavePage() {}

    func discardUnsentPreview() {
        guard receipt == nil else { return }
        resetPreview()
        notice = ""
    }

    func disconnect() {
        connected = false
        actionsHidden = true
        if homeDevice != nil { notice = "请先重新连接这台手机后再核对。" }
    }

    func preview(mode: CleanMode) async {
        guard batchEnabled, plan != .legacy, connected, !revoked, !actionsHidden else { return }
        guard flow == .idle || flow == .preview || flow == .confirming else { return }
        do {
            let data = try await call("station_storage_batch", ["action": "preview", "v": 2, "mode": mode.rawValue])
            guard let offer = CleanDecoding.offer(String(decoding: data, as: UTF8.self)) else {
                notice = "手机返回的数据不完整"
                return
            }
            self.offer = offer
            selection = []
            readOnly = plan == .readOnlyPreview
            upgradeHint = false
            flow = .preview
            notice = ""
        } catch CleanCallError.unsupported {
            upgradeHint = true
            readOnly = true
            offer = nil
            await loadLegacyPreview(mode)
        } catch {
            notice = error.localizedDescription
        }
    }

    func stage(_ packages: [String]) -> Bool {
        guard let offer, flow == .preview || flow == .confirming, !readOnly, !actionsHidden, connected else { return false }
        guard nowMs() < offer.expiresAtMs else {
            resetPreview()
            notice = "预览已过期，请重新预览。"
            return false
        }
        let sorted = packages.sorted()
        guard !sorted.isEmpty, Set(sorted).count == packages.count,
              Set(sorted).isSubset(of: Set(offer.targets.map(\.package))) else { return false }
        selection = sorted
        flow = .confirming
        return true
    }

    func confirm() async {
        guard flow == .confirming, let offer, !selection.isEmpty, !readOnly, !actionsHidden, connected, plan != .legacy,
              plan != .readOnlyPreview else { return }
        guard nowMs() < offer.expiresAtMs else {
            resetPreview()
            notice = "预览已过期，请重新预览。"
            return
        }
        flow = .sending
        homeDevice = deviceID
        savedBatch = offer.batchId
        persist(phase: "sending", revision: nil)
        executeSends += 1
        do {
            let data = try await call("station_storage_batch", [
                "action": "execute", "v": 2, "mode": offer.mode.rawValue, "confirm": true,
                "previewId": offer.previewId, "batchId": offer.batchId, "packages": selection
            ])
            accept(String(decoding: data, as: UTF8.self))
        } catch {
            flow = .unknown
            notice = "这次清理的结果还要核对。"
            persist(phase: "unknown", revision: receipt?.revision)
        }
    }

    func refreshStatus() async {
        guard connected, !revoked, let batchID = receipt?.batchId ?? savedBatch else { return }
        guard homeDevice == nil || deviceID == homeDevice else { return }
        statusSends += 1
        do {
            let data = try await call("station_storage_batch", ["action": "status", "v": 2, "batchId": batchID])
            accept(String(decoding: data, as: UTF8.self))
        } catch CleanCallError.denied {
            notice = "没有权限读取这次清理。"
        } catch {
            notice = "这次清理的结果还要核对。"
        }
    }

    func perform(_ command: CleanCommand, ticket: OperationTicket) async throws -> CleanResponse {
        guard ticket.key.owner.deviceID == deviceID else {
            throw OperationFault(layer: .local, code: .targetChanged, rawCode: nil, phase: .queued, message: "请先确认目标手机")
        }
        if ContinuousClock().now > ticket.deadline {
            throw OperationFault(layer: .local, code: .timedOut, rawCode: nil, phase: .queued, message: "未执行")
        }
        switch command {
        case .preview(let mode):
            await preview(mode: mode)
            if let offer { return .preview(offer) }
            throw OperationFault(layer: .local, code: .unavailable, rawCode: nil, phase: .queued, message: notice)
        case .execute(let offer, let packages, let confirmed):
            guard confirmed else {
                throw OperationFault(layer: .local, code: .invalid, rawCode: nil, phase: .queued, message: "还没有确认")
            }
            let wanted = packages.sorted()
            let currentBatch = self.offer?.batchId ?? receipt?.batchId ?? savedBatch
            if executeSends > 0 || receipt != nil {
                guard wanted == selection, offer.batchId == currentBatch, offer.previewId == self.offer?.previewId,
                      offer.mode == self.offer?.mode else {
                    throw OperationFault(layer: .local, code: .conflict, rawCode: nil, phase: .queued, message: "批次内容已变化")
                }
                if let receipt { return .receipt(receipt) }
                throw OperationFault(layer: .local, code: .unknown, rawCode: nil, phase: .dispatched, message: "这次清理的结果还要核对。")
            }
            guard self.offer?.batchId == offer.batchId, self.offer?.previewId == offer.previewId,
                  self.offer?.mode == offer.mode, stage(wanted) else {
                throw OperationFault(layer: .local, code: .conflict, rawCode: nil, phase: .queued, message: "批次内容已变化")
            }
            let before = executeSends
            await confirm()
            if let receipt, executeSends == before + 1 || executeSends == before { return .receipt(receipt) }
            throw OperationFault(layer: .local, code: .unknown, rawCode: nil, phase: .dispatched, message: notice)
        case .status(let batchId):
            guard batchId == receipt?.batchId || batchId == savedBatch else {
                throw OperationFault(layer: .local, code: .conflict, rawCode: nil, phase: .queued, message: "批次内容已变化")
            }
            await refreshStatus()
            if let receipt { return .receipt(receipt) }
            throw OperationFault(layer: .local, code: .unknown, rawCode: nil, phase: .replied, message: notice)
        }
    }

    func accept(_ text: String) {
        if let refusal = CleanDecoding.refusal(text) {
            notice = refusal.message
            if refusal.code == "conflict" { flow = flow == .sending ? .unknown : flow }
            return
        }
        guard let next = CleanDecoding.receipt(text) else {
            flow = .unknown
            notice = "这次清理的结果还要核对。"
            persist(phase: "unknown", revision: receipt?.revision)
            return
        }
        guard let current = receipt else {
            receipt = next
            savedBatch = next.batchId
            flow = CleanFlow(rawValue: next.state.rawValue) ?? .unknown
            notice = ""
            persist(phase: next.state.rawValue, revision: next.revision)
            return
        }
        guard next.batchId == current.batchId else { return }
        if next.revision < current.revision { return }
        if next.revision == current.revision {
            if same(current, next) { return }
            flow = .unknown
            notice = "这次清理的结果还要核对。"
            return
        }
        if terminal(current.state), regresses(current.state, next.state) { return }
        receipt = next
        flow = CleanFlow(rawValue: next.state.rawValue) ?? .unknown
        notice = ""
        persist(phase: next.state.rawValue, revision: next.revision)
    }

    private var savedBatch: String?
    private func call(_ name: String, _ arguments: [String: Any]) async throws -> Data {
        guard let transport else { throw CancellationError() }
        return try await transport(name, arguments)
    }

    private func loadLegacyPreview(_ mode: CleanMode) async {
        do {
            let data = try await call("storage_clean", ["action": "preview", "mode": mode.rawValue])
            let text = String(decoding: data, as: UTF8.self)
            legacyID = CleanDecoding.legacySuccessID(text)
            legacyRows = CleanDecoding.legacyPackages(text)
            flow = .preview
            notice = "请更新手机应用后再使用新的清理流程。"
        } catch {
            notice = "请更新手机应用后再使用新的清理流程。"
        }
    }

    private func resetPreview() {
        offer = nil
        legacyRows = []
        selection = []
        if receipt == nil { flow = .idle }
    }

    private func terminal(_ state: CleanPhase) -> Bool {
        state == .complete || state == .partial || state == .failed || state == .unknown
    }

    private func regresses(_ from: CleanPhase, _ to: CleanPhase) -> Bool {
        let rank: [CleanPhase: Int] = [.preview: 0, .running: 1, .failed: 2, .partial: 2, .unknown: 2, .complete: 3]
        return (rank[to] ?? 0) < (rank[from] ?? 0)
    }

    private func same(_ lhs: CleanReceipt, _ rhs: CleanReceipt) -> Bool {
        lhs.v == rhs.v && lhs.state == rhs.state && lhs.mode == rhs.mode && lhs.batchId == rhs.batchId
            && lhs.revision == rhs.revision && lhs.updatedAtMs == rhs.updatedAtMs && lhs.items == rhs.items
    }

    private struct Saved: Codable {
        var schema: Int
        var taskID: UUID
        var deviceID: String
        var kind: String
        var phase: String
        var batchId: String?
        var revision: Int64?
        var updatedAtMs: Int64
        var displayName: String
        var selection: [String]
    }

    private func persist(phase: String, revision: Int64?) {
        let saved = Saved(schema: 1, taskID: taskID, deviceID: homeDevice ?? deviceID ?? "", kind: "clean",
                          phase: phase, batchId: receipt?.batchId ?? offer?.batchId, revision: revision,
                          updatedAtMs: nowMs(), displayName: selection.joined(separator: ","), selection: selection)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(saved)
            let temporary = folder.appendingPathComponent(".clean-\(UUID().uuidString).json")
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: file.path) {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: file)
            }
        } catch {
            notice = "操作记录写不进去，这次变更没有开始"
        }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.schema == 1, saved.kind == "clean" else { return }
        taskID = saved.taskID
        homeDevice = saved.deviceID
        savedBatch = saved.batchId
        selection = saved.selection
        if saved.phase == "sending" || saved.phase == "running" || saved.phase == "confirming" {
            flow = .unknown
            notice = "这次清理的结果还要核对。"
        } else if let phase = CleanFlow(rawValue: saved.phase) {
            flow = phase
        }
    }
}

enum CleanRecoveryFixture {
    static let previewID = "11111111111111111111111111111111"
    static let batchID = "22222222222222222222222222222222"
    static let offer = """
    {"v":2,"state":"preview","mode":"enhanced","previewId":"\(previewID)","batchId":"\(batchID)","expiresAtMs":1900000000000,"undoable":false,"targets":[{"package":"example.first","estimatedBytes":4,"own":false},{"package":"example.second","estimatedBytes":8,"own":false}]}
    """
    static let unknownReceipt = """
    {"v":2,"state":"unknown","mode":"enhanced","batchId":"\(batchID)","revision":2,"updatedAtMs":1899999999010,"items":[{"package":"example.first","estimatedBytes":4,"state":"complete"},{"package":"example.second","estimatedBytes":8,"state":"unknown","code":"unknown"}]}
    """
    static let partialReceipt = """
    {"v":2,"state":"partial","mode":"enhanced","batchId":"\(batchID)","revision":3,"updatedAtMs":1899999999011,"items":[{"package":"example.first","estimatedBytes":4,"state":"complete"},{"package":"example.second","estimatedBytes":8,"state":"failed","code":"execution_failed"}]}
    """

    @MainActor
    static func run(folder: URL) async {
        let owner = OperationOwner(deviceID: "phone-a", generation: UUID())
        final class Script: @unchecked Sendable {
            var execute = 0
            var status = 0
            var preview = 0
            var legacy = 0
        }
        let script = Script()
        let first = CleanSession(folder: folder, enabled: true)
        first.transport = { name, arguments in
            let action = arguments["action"] as? String
            if name == "storage_clean" { script.legacy += 1; return Data(#"{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","packages":[]}"#.utf8) }
            if action == "preview" { script.preview += 1; return Data(offer.utf8) }
            if action == "execute" { script.execute += 1; throw CleanCallError.dropped }
            if action == "status" { script.status += 1; return Data(unknownReceipt.utf8) }
            throw CleanCallError.denied
        }
        first.bind(owner)
        await first.preview(mode: .enhanced)
        precondition(first.offer?.batchId == batchID && first.offer?.undoable == false)
        precondition(first.stage(["example.second", "example.first"]))
        precondition(first.selection == ["example.first", "example.second"])
        precondition(!first.stage(["example.first", "example.other"]))
        await first.confirm()
        precondition(script.execute == 1 && first.flow == .unknown && first.executeSends == 1)
        first.leavePage()
        precondition(first.executeSends == 1)
        first.disconnect()
        await first.refreshStatus()
        precondition(script.status == 0, "status must wait for the same phone")
        let again = OperationOwner(deviceID: "phone-a", generation: UUID())
        first.bind(again)
        await first.refreshStatus()
        await first.refreshStatus()
        await first.refreshStatus()
        precondition(script.status == 3 && script.execute == 1)
        precondition(first.completedCount == 1 && first.unverifiedCount == 1 && first.flow == .unknown)
        precondition(first.receipt?.items.count == 2)
        let ticket = OperationTicket(key: OperationKey(owner: again, taskID: UUID()),
                                     deadline: ContinuousClock().now.advanced(by: .seconds(30)))
        let held = first.offer!
        let repeated: CleanResponse
        do { repeated = try await first.perform(.execute(offer: held, packages: ["example.second", "example.first"], confirmed: true), ticket: ticket) }
        catch { preconditionFailure("repeat failed: \(error)") }
        if case .receipt(let snapshot) = repeated {
            precondition(snapshot.batchId == batchID && snapshot.revision == 2 && script.execute == 1)
        } else { preconditionFailure("repeat returns the existing snapshot") }
        let unconfirmed = try? await first.perform(.execute(offer: held, packages: ["example.first", "example.second"], confirmed: false), ticket: ticket)
        precondition(unconfirmed == nil && script.execute == 1)
        let fewer = try? await first.perform(.execute(offer: held, packages: ["example.first"], confirmed: true), ticket: ticket)
        let otherMode = CleanOffer(v: held.v, state: held.state, mode: .standard, previewId: held.previewId, batchId: held.batchId,
                                   expiresAtMs: held.expiresAtMs, undoable: held.undoable, targets: held.targets)
        let otherPreview = CleanOffer(v: held.v, state: held.state, mode: held.mode, previewId: String(repeating: "4", count: 32),
                                      batchId: held.batchId, expiresAtMs: held.expiresAtMs, undoable: held.undoable, targets: held.targets)
        let otherBatch = CleanOffer(v: held.v, state: held.state, mode: held.mode, previewId: held.previewId,
                                    batchId: String(repeating: "3", count: 32), expiresAtMs: held.expiresAtMs, undoable: held.undoable, targets: held.targets)
        let modeRejected = try? await first.perform(.execute(offer: otherMode, packages: held.targets.map(\.package), confirmed: true), ticket: ticket)
        let previewRejected = try? await first.perform(.execute(offer: otherPreview, packages: held.targets.map(\.package), confirmed: true), ticket: ticket)
        let batchRejected = try? await first.perform(.execute(offer: otherBatch, packages: held.targets.map(\.package), confirmed: true), ticket: ticket)
        precondition(fewer == nil && modeRejected == nil && previewRejected == nil && batchRejected == nil)
        precondition(script.execute == 1, "counterexamples must not send execute")
        let restarted = CleanSession(folder: folder, enabled: true)
        restarted.transport = first.transport
        precondition(restarted.flow == .unknown && restarted.executeSends == 0)
        restarted.bind(again)
        let before = script.execute
        await restarted.refreshStatus()
        precondition(script.execute == before && script.status == 4 && restarted.flow == .unknown)
        restarted.accept(partialReceipt)
        precondition(restarted.flow == .partial && restarted.completedCount == 1 && restarted.notRunCount == 1)
        let lower = unknownReceipt.replacingOccurrences(of: "\"revision\":2", with: "\"revision\":1")
        restarted.accept(lower)
        precondition(restarted.flow == .partial && restarted.receipt?.revision == 3)
        let changed = partialReceipt.replacingOccurrences(of: "\"updatedAtMs\":1899999999011", with: "\"updatedAtMs\":1899999999012")
        restarted.accept(changed)
        precondition(restarted.flow == .unknown && restarted.receipt?.revision == 3, "same revision with different content stays unverified")
        restarted.revoke()
        precondition(restarted.actionsHidden)
        let disabled = CleanSession(folder: folder.appendingPathComponent("off"), enabled: false)
        var calls = 0
        disabled.transport = { _, _ in calls += 1; return Data() }
        disabled.bind(owner)
        await disabled.preview(mode: .enhanced)
        await disabled.confirm()
        precondition(calls == 0 && disabled.plan == .legacy && disabled.flow != .complete)
        var closedCalls = 0
        let closed = CleanSession(folder: folder, enabled: false)
        closed.transport = { name, arguments in
            closedCalls += 1
            precondition(name != "station_storage_batch" || arguments["action"] as? String != "execute")
            return Data(unknownReceipt.utf8)
        }
        closed.bind(again)
        await closed.preview(mode: .enhanced)
        await closed.confirm()
        await closed.refreshStatus()
        precondition(closedCalls == 1 && closed.plan == .legacy && closed.flow != .complete, "turning the switch off keeps the unknown result")
        precondition(CleanDecoding.legacySuccessID(#"{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","action":"execute"}"#) != nil)
        precondition(CleanDecoding.refusal(#"{"error":"待核实","code":"unknown","batchId":"\#(batchID)"}"#)?.code == "unknown")
        precondition(CleanDecoding.legacySuccessID(#"{"error":"待核实","code":"unknown","id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}"#) == nil)
        let old = CleanSession(folder: folder.appendingPathComponent("old-phone"), enabled: true)
        var oldExecute = 0
        old.transport = { name, arguments in
            if name == "station_storage_batch" { throw CleanCallError.unsupported }
            if name == "storage_clean", arguments["action"] as? String == "execute" { oldExecute += 1; return Data() }
            if name == "storage_clean" {
                return Data(#"{"mode":"enhanced","undoable":false,"packages":[{"package":"example.first","bytes":4,"own":false}]}"#.utf8)
            }
            throw CleanCallError.denied
        }
        old.bind(owner)
        await old.preview(mode: .enhanced)
        await old.confirm()
        precondition(old.readOnly && old.upgradeHint && old.legacyRows.count == 1 && oldExecute == 0 && old.notice == "请更新手机应用后再使用新的清理流程。")
        precondition(restarted.flow != .complete)
        for row in [(false, false, false, CleanBatchPlan.legacy), (false, true, true, .legacy),
                    (true, false, false, .readOnlyPreview), (true, false, true, .submitWhenPreviewValid),
                    (true, true, false, .requireFreshPreview), (true, true, true, .requireFreshPreview)] as [(Bool, Bool, Bool, CleanBatchPlan)] {
            precondition(CleanBatchPlan.decide(mac: row.0, gateway: row.1, phone: row.2) == row.3)
        }
    }
}
