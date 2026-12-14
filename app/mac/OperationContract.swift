import Foundation

struct OperationOwner: Hashable, Sendable {
    let deviceID: String
    let generation: UUID
}

struct OperationKey: Hashable, Sendable {
    let owner: OperationOwner
    let taskID: UUID
}

enum DispatchPhase: String, Codable, Sendable {
    case queued, dispatched, replied
}

enum FailureLayer: String, Codable, Sendable {
    case local, transport, rpc, tool, payload
}

enum OperationCode: String, Codable, Sendable {
    case invalid, unsupported, targetChanged, denied, busy, timedOut
    case badReply, conflict, notFound, expired, unavailable, incomplete
    case diskFull, cancelled, partial, unknown
}

struct OperationFault: Error, Equatable, Sendable {
    let layer: FailureLayer
    let code: OperationCode
    let rawCode: String?
    let phase: DispatchPhase
    let message: String
}

struct OperationTicket: Sendable {
    let key: OperationKey
    let deadline: ContinuousClock.Instant
}

@MainActor protocol OperationRouteChecking: AnyObject {
    var currentOwner: OperationOwner? { get }
    func check(_ ticket: OperationTicket) throws
}

enum MutationResult<Value: Sendable>: Sendable {
    case completed(Value)
    case rejected(OperationFault)
    case uncertain(OperationFault)
}
