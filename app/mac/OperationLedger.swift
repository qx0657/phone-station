import Foundation

enum OperationIdentity {
    /// 只有座位能证明多个序列号属于同一台手机时，才使用座位身份。远端地址不能代替设备。
    static func deviceID(serial: String?, seats: [PhoneRoster.Seat]) -> String? {
        guard let serial, !serial.isEmpty else { return nil }
        guard let seat = seats.first(where: { $0.serial == serial || $0.aliases.contains(serial) }) else {
            return serial
        }
        if seat.aliases.count > 1 {
            return seat.identity
        }
        return serial
    }
}

struct OperationSummary: Codable, Equatable, Sendable {
    var taskID: UUID
    var deviceID: String
    var kind: String
    var phase: String
    var batchId: String?
    var revision: Int64?
    var updatedAtMs: Int64
    var displayName: String
}

@MainActor
final class OperationLedger: OperationRouteChecking {
    private struct Document: Codable {
        var schema: Int
        var items: [OperationSummary]
    }

    private(set) var currentOwner: OperationOwner?
    private(set) var generation = UUID()
    private(set) var confirmMessage: String?
    private(set) var recoveryNotice: String?
    private(set) var preservedCorrupt = false
    private var rows: [OperationSummary] = []
    private let folder: URL
    private let file: URL
    private let clock = ContinuousClock()
    let maxRows: Int
    var onRotated: () -> Void = {}
    var allowsLocalBrowsing: Bool { true }

    init(folder: URL, maxRows: Int = 500) {
        self.folder = folder
        self.file = folder.appendingPathComponent("operations.json")
        self.maxRows = maxRows
        load()
    }

    static func supportFolder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("phone-station/operation-ledger", isDirectory: true)
    }

    func rotate(to deviceID: String?, allowMutations: Bool) {
        generation = UUID()
        if allowMutations, let deviceID, !deviceID.isEmpty {
            currentOwner = OperationOwner(deviceID: deviceID, generation: generation)
            confirmMessage = nil
        } else {
            currentOwner = nil
            if deviceID == nil || deviceID?.isEmpty == true {
                confirmMessage = "请先确认目标手机"
            } else {
                confirmMessage = nil
            }
        }
        onRotated()
    }

    func check(_ ticket: OperationTicket) throws {
        guard let owner = currentOwner, ticket.key.owner == owner else {
            throw OperationFault(layer: .local, code: .targetChanged, rawCode: nil, phase: .queued,
                                 message: confirmMessage ?? "请先确认目标手机")
        }
        if clock.now > ticket.deadline {
            throw OperationFault(layer: .local, code: .timedOut, rawCode: nil, phase: .queued, message: "未执行")
        }
    }

    func authorizeSend(_ ticket: OperationTicket) -> Bool {
        (try? check(ticket)) != nil
    }

    func begin(kind: String, phase: String, displayName: String, batchId: String? = nil, revision: Int64? = nil,
               updatedAtMs: Int64? = nil) throws -> OperationTicket {
        guard let owner = currentOwner else {
            confirmMessage = "请先确认目标手机"
            throw OperationFault(layer: .local, code: .targetChanged, rawCode: nil, phase: .queued, message: confirmMessage!)
        }
        if preservedCorrupt {
            throw OperationFault(layer: .local, code: .unavailable, rawCode: nil, phase: .queued, message: "操作记录已损坏")
        }
        let summary = OperationSummary(taskID: UUID(), deviceID: owner.deviceID, kind: kind, phase: phase,
                                       batchId: batchId, revision: revision,
                                       updatedAtMs: updatedAtMs ?? Int64(Date().timeIntervalSince1970 * 1000),
                                       displayName: Self.displayName(displayName))
        var next = rows
        next.append(summary)
        next = try fitted(next)
        try persist(next)
        rows = next
        return OperationTicket(key: OperationKey(owner: owner, taskID: summary.taskID),
                               deadline: clock.now.advanced(by: .seconds(60)))
    }

    func summaries() -> [OperationSummary] { rows }

    private func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let original = try Data(contentsOf: file)
            let document = try JSONDecoder().decode(Document.self, from: original)
            guard document.schema == 1 else {
                throw OperationFault(layer: .local, code: .unavailable, rawCode: nil, phase: .queued, message: "schema")
            }
            var notice: String?
            let mapped = document.items.map { item in
                let (next, itemNotice) = Self.restart(item)
                if itemNotice != nil { notice = itemNotice }
                return next
            }
            rows = mapped
            recoveryNotice = notice
            if mapped != document.items {
                do {
                    try persist(mapped)
                } catch {
                    confirmMessage = "操作记录暂时写不进去"
                }
            }
        } catch {
            preservedCorrupt = true
            rows = []
            confirmMessage = "操作记录已损坏"
        }
    }

    private static func restart(_ item: OperationSummary) -> (OperationSummary, String?) {
        var copy = item
        if item.phase == "installing" {
            copy.phase = "unknown"
            return (copy, nil)
        }
        if (item.kind == "upload" || item.kind == "install"),
           ["queued", "uploading", "delivered"].contains(item.phase) {
            copy.phase = "cancelled"
            return (copy, "请核对手机上可能留下的副本")
        }
        return (copy, nil)
    }

    private static func verifiedTerminal(_ phase: String) -> Bool {
        ["succeeded", "failed", "cancelled", "complete", "partial"].contains(phase)
    }

    private func fitted(_ items: [OperationSummary]) throws -> [OperationSummary] {
        var next = items
        while next.count > maxRows {
            let verified = next.enumerated().filter { Self.verifiedTerminal($0.element.phase) }
            guard let oldest = verified.min(by: { lhs, rhs in
                if lhs.element.updatedAtMs != rhs.element.updatedAtMs {
                    return lhs.element.updatedAtMs < rhs.element.updatedAtMs
                }
                return lhs.offset < rhs.offset
            }) else {
                confirmMessage = "请先整理未核实的操作"
                throw OperationFault(layer: .local, code: .busy, rawCode: nil, phase: .queued, message: confirmMessage!)
            }
            next.remove(at: oldest.offset)
        }
        return next
    }

    private func persist(_ items: [OperationSummary]) throws {
        if preservedCorrupt {
            throw OperationFault(layer: .local, code: .unavailable, rawCode: nil, phase: .queued, message: "操作记录已损坏")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Document(schema: 1, items: items))
            let temporary = folder.appendingPathComponent(".operations-\(UUID().uuidString).json")
            try data.write(to: temporary, options: .atomic)
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
            if FileManager.default.fileExists(atPath: file.path) {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: file)
            }
        } catch let error as OperationFault {
            throw error
        } catch {
            throw OperationFault(layer: .local, code: .diskFull, rawCode: nil, phase: .queued, message: "操作记录写不进去，这次变更没有开始")
        }
    }

    private static func displayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let leaf = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        if leaf.count <= 80 { return leaf }
        return String(leaf.prefix(80))
    }
}
