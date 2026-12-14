import Foundation

@main
enum OperationContractTest {
    static func main() async {
        await MainActor.run {
            identityAndGeneration()
            persistence()
            print("OperationContractTest ok")
        }
    }
}

@MainActor
private func folder(_ name: String) -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("operation-contract-\(name)-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@MainActor
private func identityAndGeneration() {
    let seats = [PhoneRoster.Seat(serial: "usb", identity: "hardware", transport: "USB 连接", aliases: ["usb", "wifi"])]
    precondition(OperationIdentity.deviceID(serial: "wifi", seats: seats) == "hardware")
    precondition(OperationIdentity.deviceID(serial: nil, seats: seats) == nil)
    precondition(OperationIdentity.deviceID(serial: "only", seats: []) == "only")
    precondition(OperationIdentity.deviceID(serial: "", seats: seats) == nil)

    let ledger = OperationLedger(folder: folder("generation"))
    var published = 0
    var publishedGeneration: UUID?
    ledger.onRotated = {
        published += 1
        publishedGeneration = ledger.generation
    }
    ledger.rotate(to: "phone-a", allowMutations: true)
    let first = ledger.currentOwner!
    precondition(publishedGeneration == first.generation && published == 1, "rotate publishes the new generation")
    ledger.rotate(to: "phone-b", allowMutations: true)
    ledger.rotate(to: "phone-a", allowMutations: true)
    precondition(ledger.currentOwner?.deviceID == "phone-a")
    precondition(ledger.currentOwner?.generation != first.generation, "A→B→A does not revive the old generation")
    let stale = OperationTicket(key: OperationKey(owner: first, taskID: UUID()),
                                deadline: ContinuousClock().now.advanced(by: .seconds(30)))
    var sends = 0
    if ledger.authorizeSend(stale) { sends += 1 }
    precondition(sends == 0, "a stale generation does not send")
    var updates = 0
    if ledger.currentOwner == stale.key.owner { updates += 1 }
    precondition(updates == 0, "an old callback does not update the current device")

    let connected = ledger.generation
    ledger.rotate(to: nil, allowMutations: false)
    ledger.rotate(to: "phone-a", allowMutations: true)
    precondition(ledger.currentOwner?.deviceID == "phone-a")
    precondition(ledger.generation != connected, "the same address reconnects with a new generation")

    ledger.rotate(to: nil, allowMutations: false)
    precondition(ledger.currentOwner == nil)
    precondition(ledger.confirmMessage == "请先确认目标手机")
    precondition(ledger.allowsLocalBrowsing, "a missing target does not block local browsing")
    var blocked = 0
    if ledger.authorizeSend(stale) { blocked += 1 }
    precondition(blocked == 0, "missing serial sends nothing")
}

@MainActor
private func persistence() {
    let root = folder("persist")
    let blocked = root.appendingPathComponent("not-dir")
    try! Data("x".utf8).write(to: blocked)
    let unwritable = OperationLedger(folder: blocked)
    unwritable.rotate(to: "phone-a", allowMutations: true)
    do {
        _ = try unwritable.begin(kind: "install", phase: "queued", displayName: "a.apk")
        preconditionFailure("a write failure must refuse the mutation")
    } catch let error as OperationFault {
        precondition(error.code == .diskFull || error.code == .unavailable)
    } catch {
        preconditionFailure("unexpected \(error)")
    }

    let corruptFolder = folder("corrupt")
    let corruptFile = corruptFolder.appendingPathComponent("operations.json")
    try! Data("{".utf8).write(to: corruptFile)
    let before = try! Data(contentsOf: corruptFile)
    let corrupt = OperationLedger(folder: corruptFolder)
    precondition(corrupt.preservedCorrupt)
    corrupt.rotate(to: "phone-a", allowMutations: true)
    do {
        _ = try corrupt.begin(kind: "install", phase: "queued", displayName: "a.apk")
        preconditionFailure("corrupt ledger must refuse")
    } catch {
        precondition(try! Data(contentsOf: corruptFile) == before, "corrupt bytes stay in place")
    }

    let restartFolder = folder("restart")
    let installing = UUID()
    let uploading = UUID()
    let payload = """
    {"schema":1,"items":[
    {"taskID":"\(installing.uuidString)","deviceID":"phone-a","kind":"install","phase":"installing","updatedAtMs":1,"displayName":"a.apk"},
    {"taskID":"\(uploading.uuidString)","deviceID":"phone-a","kind":"upload","phase":"uploading","updatedAtMs":2,"displayName":"b.apk"}
    ]}
    """
    try! Data(payload.utf8).write(to: restartFolder.appendingPathComponent("operations.json"))
    let restarted = OperationLedger(folder: restartFolder)
    let phases = Dictionary(uniqueKeysWithValues: restarted.summaries().map { ($0.taskID, $0.phase) })
    precondition(phases[installing] == "unknown", "an in-flight install restarts as unknown")
    precondition(phases[uploading] == "cancelled", "an uncommitted upload restarts as cancelled")
    precondition(restarted.recoveryNotice == "请核对手机上可能留下的副本")
    let again = OperationLedger(folder: restartFolder)
    precondition(again.summaries().map(\.phase).sorted() == ["cancelled", "unknown"])

    let capacity = OperationLedger(folder: folder("capacity"), maxRows: 500)
    capacity.rotate(to: "phone-a", allowMutations: true)
    let oldest = try! capacity.begin(kind: "install", phase: "succeeded", displayName: "old.apk", updatedAtMs: 1)
    for index in 0..<499 {
        _ = try! capacity.begin(kind: "install", phase: "queued", displayName: "q-\(index).apk", updatedAtMs: Int64(index + 2))
    }
    precondition(capacity.summaries().count == 500)
    _ = try! capacity.begin(kind: "install", phase: "queued", displayName: "new.apk", updatedAtMs: 10_000)
    precondition(capacity.summaries().count == 500)
    precondition(!capacity.summaries().contains(where: { $0.taskID == oldest.key.taskID }), "the oldest verified row makes room")
    precondition(capacity.summaries().contains(where: { $0.displayName == "new.apk" }))

    let full = OperationLedger(folder: folder("full"), maxRows: 500)
    full.rotate(to: "phone-a", allowMutations: true)
    for index in 0..<500 {
        _ = try! full.begin(kind: "install", phase: "queued", displayName: "u-\(index).apk", updatedAtMs: Int64(index + 1))
    }
    do {
        _ = try full.begin(kind: "install", phase: "queued", displayName: "overflow.apk", updatedAtMs: 9_999)
        preconditionFailure("500 unverified rows refuse another mutation")
    } catch let error as OperationFault {
        precondition(error.code == .busy)
        precondition(full.confirmMessage == "请先整理未核实的操作")
        precondition(full.summaries().count == 500)
    } catch {
        preconditionFailure("unexpected \(error)")
    }
}
