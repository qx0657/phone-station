import Combine
import Foundation

enum InstallPhase: String, Codable, Sendable {
    case queued, uploading, delivered, installing, succeeded, failed, unknown, cancelled
}

struct InstallRequest: Sendable {
    let key: OperationKey
    let transferID: UUID
    let phonePath: String
}

@MainActor protocol Installing: AnyObject {
    func run(_ request: InstallRequest, ticket: OperationTicket) async -> MutationResult<InstallVerdict>
}

@MainActor protocol InstallCoordinating: AnyObject {
    func register(_ request: InstallRequest) throws
    func transferEnded(_ transferID: UUID, owner: OperationOwner, result: Result<String, OperationFault>)
    func cancel(_ key: OperationKey)
    func phase(of key: OperationKey) -> InstallPhase?
}

struct InstallSnapshot: Equatable {
    var key: OperationKey
    var transferID: UUID
    var phase: InstallPhase
    var displayName: String
    var phonePath: String
    var delivered: Bool
    var installNote: String
    var copyWarning: Bool
}

@MainActor
final class InstallCoordinator: ObservableObject, InstallCoordinating {
    var installer: (@MainActor (InstallRequest) async -> InstallVerdict)?
    let enabled: Bool
    private(set) var installRuns = 0
    private(set) var recoveryNotice = ""
    private var jobs: [UUID: Job] = [:]
    private var order: [UUID] = []
    private var busy: Set<String> = []
    private let folder: URL
    private let file: URL

    init(folder: URL, enabled: Bool? = nil, defaults: UserDefaults = .standard) {
        self.folder = folder
        self.file = folder.appendingPathComponent("installs.json")
        if let enabled {
            self.enabled = enabled
        } else if let raw = defaults.object(forKey: "managedInstallEnabled") as? String {
            self.enabled = raw == "true"
        } else {
            self.enabled = false
        }
        restore()
    }

    static func uploadName(_ seed: UUID = UUID()) -> String {
        "ps" + seed.uuidString.replacingOccurrences(of: "-", with: "").lowercased() + ".apk"
    }

    var visible: InstallSnapshot? {
        let active = order.compactMap { jobs[$0] }.first {
            $0.phase == .queued || $0.phase == .uploading || $0.phase == .delivered || $0.phase == .installing
        }
        return (active ?? order.last.flatMap { jobs[$0] })?.snapshot
    }

    func register(_ request: InstallRequest) throws {
        guard enabled else {
            throw OperationFault(layer: .local, code: .unavailable, rawCode: nil, phase: .queued, message: "尚未安装")
        }
        let leaf = (request.phonePath as NSString).lastPathComponent
        guard FileShare.phoneDownload(leaf) == request.phonePath, FileShare.shareText(leaf) else {
            throw OperationFault(layer: .local, code: .invalid, rawCode: nil, phase: .queued, message: "这个文件名不能经分享头传送")
        }
        guard jobs[request.transferID] == nil else {
            throw OperationFault(layer: .local, code: .conflict, rawCode: nil, phase: .queued, message: "批次内容已变化")
        }
        jobs[request.transferID] = Job(request: request, phase: .queued, displayName: leaf)
        order.append(request.transferID)
        guard persist() else {
            jobs[request.transferID] = nil
            order.removeAll { $0 == request.transferID }
            throw OperationFault(layer: .local, code: .diskFull, rawCode: nil, phase: .queued, message: "操作记录写不进去，这次变更没有开始")
        }
        objectWillChange.send()
    }

    func label(_ transferID: UUID, _ name: String) {
        guard var job = jobs[transferID], !name.isEmpty else { return }
        job.displayName = name
        jobs[transferID] = job
        persist()
        objectWillChange.send()
    }

    func noteUploading(_ transferID: UUID) {
        guard var job = jobs[transferID], job.sends == 0, job.phase == .queued else { return }
        job.phase = .uploading
        jobs[transferID] = job
        persist()
        objectWillChange.send()
    }

    func noteRetry(_ transferID: UUID) {
        guard var job = jobs[transferID], job.sends == 0, job.phase == .cancelled else { return }
        job.phase = .queued
        job.copyWarning = false
        jobs[transferID] = job
        persist()
        objectWillChange.send()
    }

    func transferEnded(_ transferID: UUID, owner: OperationOwner, result: Result<String, OperationFault>) {
        guard var job = jobs[transferID], job.sends == 0 else { return }
        guard job.phase == .queued || job.phase == .uploading else { return }
        guard job.request.key.owner == owner else {
            job.phase = .cancelled
            job.installNote = "传送目标已经变化，没有发送。"
            jobs[transferID] = job
            persist()
            objectWillChange.send()
            return
        }
        switch result {
        case .failure:
            job.phase = .cancelled
            job.copyWarning = true
            job.installNote = "请核对手机上可能留下的副本"
        case .success(let path):
            guard path == job.request.phonePath else {
                job.phase = .cancelled
                job.installNote = "传送目标已经变化，没有发送。"
                break
            }
            job.phase = .delivered
            job.delivered = true
        }
        jobs[transferID] = job
        persist()
        objectWillChange.send()
        if job.phase == .delivered { pump() }
    }

    func cancel(_ key: OperationKey) {
        guard let id = jobID(for: key), var job = jobs[id] else { return }
        if job.sends > 0 || job.phase == .installing {
            job.phase = .unknown
            job.installNote = "安装结果待核实。"
        } else if job.phase == .queued || job.phase == .uploading || job.phase == .delivered {
            job.copyWarning = job.phase != .queued
            job.phase = .cancelled
            job.installNote = job.copyWarning ? "请核对手机上可能留下的副本" : "已取消"
        }
        jobs[id] = job
        persist()
        objectWillChange.send()
    }

    func phase(of key: OperationKey) -> InstallPhase? {
        jobID(for: key).flatMap { jobs[$0]?.phase }
    }

    private func jobID(for key: OperationKey) -> UUID? {
        order.last { id in
            guard let job = jobs[id] else { return false }
            return job.request.key.taskID == key.taskID && job.request.key.owner.deviceID == key.owner.deviceID
        }
    }

    func leavePage() {}

    private struct Job {
        var request: InstallRequest
        var phase: InstallPhase
        var displayName: String
        var delivered = false
        var installNote = ""
        var copyWarning = false
        var sends = 0

        var snapshot: InstallSnapshot {
            InstallSnapshot(key: request.key, transferID: request.transferID, phase: phase, displayName: displayName,
                            phonePath: request.phonePath, delivered: delivered, installNote: installNote, copyWarning: copyWarning)
        }
    }

    private func pump() {
        guard enabled else { return }
        for id in order {
            guard var job = jobs[id], job.phase == .delivered, job.sends == 0 else { continue }
            let device = job.request.key.owner.deviceID
            if busy.contains(device) { continue }
            busy.insert(device)
            job.phase = .installing
            job.sends += 1
            installRuns += 1
            jobs[id] = job
            guard persist() else {
                job.phase = .unknown
                job.sends -= 1
                installRuns -= 1
                job.installNote = "操作记录写不进去，这次变更没有开始"
                jobs[id] = job
                busy.remove(device)
                objectWillChange.send()
                continue
            }
            objectWillChange.send()
            let request = job.request
            Task { @MainActor in
                let verdict = await self.installer?(request) ?? .unverified(.unavailable)
                self.finish(request.transferID, verdict)
            }
        }
    }

    private func finish(_ transferID: UUID, _ verdict: InstallVerdict) {
        guard var job = jobs[transferID] else { return }
        defer {
            busy.remove(job.request.key.owner.deviceID)
            persist()
            objectWillChange.send()
            pump()
        }
        guard job.phase != .unknown else { return }
        switch verdict {
        case .succeeded:
            job.phase = .succeeded
            job.installNote = "已安装。"
        case .failed(_, let detail):
            job.phase = .failed
            job.installNote = detail
        case .unverified:
            job.phase = .unknown
            job.installNote = "安装结果待核实。"
        }
        jobs[transferID] = job
    }

    private struct Row: Codable {
        var taskID: UUID
        var deviceID: String
        var transferID: UUID
        var kind: String
        var phase: String
        var phonePath: String
        var displayName: String
        var updatedAtMs: Int64
        var sends: Int
        var delivered: Bool
        var installNote: String
        var copyWarning: Bool
    }

    private struct Document: Codable {
        var schema: Int
        var items: [Row]
    }

    @discardableResult
    private func persist() -> Bool {
        let rows = order.compactMap { id -> Row? in
            guard let job = jobs[id] else { return nil }
            return Row(taskID: job.request.key.taskID, deviceID: job.request.key.owner.deviceID, transferID: id,
                       kind: "install", phase: job.phase.rawValue, phonePath: job.request.phonePath,
                       displayName: job.displayName, updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
                       sends: job.sends, delivered: job.delivered, installNote: job.installNote, copyWarning: job.copyWarning)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Document(schema: 1, items: rows))
            let temporary = folder.appendingPathComponent(".installs-\(UUID().uuidString).json")
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: file.path) {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: file)
            }
            return true
        } catch {
            recoveryNotice = "操作记录写不进去，这次变更没有开始"
            return false
        }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: file),
              let document = try? JSONDecoder().decode(Document.self, from: data), document.schema == 1 else { return }
        for row in document.items {
            guard row.kind == "install" else { continue }
            let owner = OperationOwner(deviceID: row.deviceID, generation: UUID())
            let request = InstallRequest(key: OperationKey(owner: owner, taskID: row.taskID), transferID: row.transferID, phonePath: row.phonePath)
            var phase = InstallPhase(rawValue: row.phase) ?? .unknown
            var note = row.installNote
            var warning = row.copyWarning
            if phase == .installing {
                phase = .unknown
                note = "安装结果待核实。"
            } else if phase == .queued || phase == .uploading || phase == .delivered {
                warning = phase != .queued
                phase = .cancelled
                note = warning ? "请核对手机上可能留下的副本" : "已取消"
                recoveryNotice = "请核对手机上可能留下的副本"
            }
            var job = Job(request: request, phase: phase, displayName: row.displayName)
            job.delivered = row.delivered
            job.installNote = note
            job.copyWarning = warning
            job.sends = row.sends
            jobs[row.transferID] = job
            order.append(row.transferID)
            if warning { recoveryNotice = "请核对手机上可能留下的副本" }
        }
    }
}

enum InstallRecoveryFixture {
    @MainActor
    static func run(folder: URL) async {
        let device = OperationOwner(deviceID: "phone-a", generation: UUID())
        let stale = OperationOwner(deviceID: "phone-a", generation: UUID())
        let pathA = FileShare.phoneDownload(InstallCoordinator.uploadName())!
        let pathB = FileShare.phoneDownload(InstallCoordinator.uploadName())!
        precondition(pathA != pathB)
        precondition(FileShare.shareText((pathA as NSString).lastPathComponent))
        let names = InstallCoordinator(folder: folder.appendingPathComponent("names"), enabled: true)
        let left = UUID()
        let right = UUID()
        try! names.register(InstallRequest(key: OperationKey(owner: device, taskID: UUID()), transferID: left, phonePath: pathA))
        try! names.register(InstallRequest(key: OperationKey(owner: device, taskID: UUID()), transferID: right, phonePath: pathB))
        names.label(left, "Same.apk")
        names.label(right, "Same.apk")
        precondition(names.phase(of: OperationKey(owner: device, taskID: UUID())) == nil)
        names.transferEnded(UUID(), owner: device, result: .success(pathA))
        precondition(names.installRuns == 0, "an unregistered transfer is not installed")
        names.transferEnded(left, owner: device, result: .success(pathB))
        precondition(names.installRuns == 0 && names.phase(of: names.visible!.key) != .installing, "a different path is not installed")

        let serial = InstallCoordinator(folder: folder.appendingPathComponent("serial"), enabled: true)
        var release: CheckedContinuation<InstallVerdict, Never>?
        var started = 0
        serial.installer = { _ in
            started += 1
            if started == 1 { return await withCheckedContinuation { release = $0 } }
            return .succeeded
        }
        let firstKey = OperationKey(owner: device, taskID: UUID())
        let secondKey = OperationKey(owner: device, taskID: UUID())
        let firstID = UUID()
        let secondID = UUID()
        try! serial.register(InstallRequest(key: firstKey, transferID: firstID, phonePath: pathA))
        try! serial.register(InstallRequest(key: secondKey, transferID: secondID, phonePath: pathB))
        serial.label(firstID, "Same.apk")
        serial.label(secondID, "Same.apk")
        serial.noteUploading(firstID)
        serial.transferEnded(firstID, owner: device, result: .success(pathA))
        for _ in 0..<30 where started < 1 { await Task.yield() }
        precondition(started == 1 && serial.installRuns == 1 && serial.phase(of: firstKey) == .installing)
        serial.leavePage()
        let otherWindow = serial.phase(of: firstKey)
        precondition(otherWindow == .installing && serial.installRuns == 1, "leaving the page keeps the install")
        serial.transferEnded(firstID, owner: device, result: .success(pathA))
        precondition(serial.installRuns == 1, "a repeated completion does not install again")
        serial.noteUploading(secondID)
        serial.transferEnded(secondID, owner: device, result: .success(pathB))
        precondition(started == 1, "the same phone waits for the first install")
        release?.resume(returning: .succeeded)
        for _ in 0..<30 where started < 2 { await Task.yield() }
        precondition(started == 2 && serial.installRuns == 2)
        precondition(serial.phase(of: firstKey) == .succeeded && serial.phase(of: secondKey) == .succeeded)
        precondition(serial.visible?.delivered == true)

        let interrupted = InstallCoordinator(folder: folder.appendingPathComponent("interrupted"), enabled: true)
        interrupted.installer = { _ in .unverified(.unknown) }
        let lostKey = OperationKey(owner: device, taskID: UUID())
        let lostID = UUID()
        try! interrupted.register(InstallRequest(key: lostKey, transferID: lostID, phonePath: pathA))
        interrupted.transferEnded(lostID, owner: device, result: .success(pathA))
        for _ in 0..<30 where interrupted.phase(of: lostKey) == .installing || interrupted.phase(of: lostKey) == .delivered {
            await Task.yield()
        }
        precondition(interrupted.installRuns == 1 && interrupted.phase(of: lostKey) == .unknown)
        interrupted.transferEnded(lostID, owner: device, result: .success(pathA))
        precondition(interrupted.installRuns == 1)

        let staleFolder = folder.appendingPathComponent("stale")
        let mismatched = InstallCoordinator(folder: staleFolder, enabled: true)
        let staleKey = OperationKey(owner: device, taskID: UUID())
        let staleID = UUID()
        try! mismatched.register(InstallRequest(key: staleKey, transferID: staleID, phonePath: pathA))
        mismatched.noteUploading(staleID)
        mismatched.transferEnded(staleID, owner: stale, result: .success(pathA))
        precondition(mismatched.installRuns == 0 && mismatched.phase(of: staleKey) == .cancelled)

        let cancelled = InstallCoordinator(folder: folder.appendingPathComponent("cancel"), enabled: true)
        let cancelKey = OperationKey(owner: device, taskID: UUID())
        let cancelID = UUID()
        try! cancelled.register(InstallRequest(key: cancelKey, transferID: cancelID, phonePath: pathA))
        cancelled.noteUploading(cancelID)
        cancelled.cancel(cancelKey)
        precondition(cancelled.installRuns == 0 && cancelled.phase(of: cancelKey) == .cancelled && cancelled.visible?.copyWarning == true)
        let revived = InstallCoordinator(folder: folder.appendingPathComponent("cancel"), enabled: true)
        precondition(revived.installRuns == 0 && revived.phase(of: cancelKey) == .cancelled)
        precondition(revived.recoveryNotice == "请核对手机上可能留下的副本")

        let hanging = InstallCoordinator(folder: folder.appendingPathComponent("hang"), enabled: true)
        hanging.installer = { _ in await withCheckedContinuation { _ in } }
        let hangKey = OperationKey(owner: device, taskID: UUID())
        let hangID = UUID()
        try! hanging.register(InstallRequest(key: hangKey, transferID: hangID, phonePath: pathA))
        hanging.transferEnded(hangID, owner: device, result: .success(pathA))
        for _ in 0..<30 where hanging.phase(of: hangKey) != .installing { await Task.yield() }
        precondition(hanging.phase(of: hangKey) == .installing && hanging.installRuns == 1)
        let reloaded = InstallCoordinator(folder: folder.appendingPathComponent("hang"), enabled: true)
        precondition(reloaded.installRuns == 0 && reloaded.phase(of: hangKey) == .unknown, "restart does not resume installing")

        let offName = "phone-station-install-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: offName)!
        defaults.removePersistentDomain(forName: offName)
        defer { defaults.removePersistentDomain(forName: offName) }
        let missing = InstallCoordinator(folder: folder.appendingPathComponent("off-missing"), defaults: defaults)
        precondition(!missing.enabled)
        var thrown = false
        do {
            try missing.register(InstallRequest(key: firstKey, transferID: UUID(), phonePath: pathA))
        } catch {
            thrown = true
        }
        precondition(thrown && missing.installRuns == 0)
        defaults.set("true", forKey: "managedInstallEnabled")
        precondition(InstallCoordinator(folder: folder.appendingPathComponent("off-on"), defaults: defaults).enabled)
        defaults.set("1", forKey: "managedInstallEnabled")
        precondition(!InstallCoordinator(folder: folder.appendingPathComponent("off-one"), defaults: defaults).enabled)
        defaults.set(true, forKey: "managedInstallEnabled")
        precondition(!InstallCoordinator(folder: folder.appendingPathComponent("off-bool"), defaults: defaults).enabled)
    }
}
