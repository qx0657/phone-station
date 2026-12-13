import Foundation

/// How a folder opens. A cached list is drawn before the check. A missing list waits
/// only while the phone is connected. Disconnect keeps the last list instead of going blank.
enum FolderOpen {
    enum Plan: Equatable {
        case showThenVerify
        case showOffline
        case wait
        case offlineEmpty
    }

    static func plan(hasCache: Bool, connected: Bool) -> Plan {
        if hasCache { return connected ? .showThenVerify : .showOffline }
        return connected ? .wait : .offlineEmpty
    }

    /// A dropped route must keep the phone that filled the cache. Adopting an empty
    /// key would wipe the rows that should stay on screen as 未连接.
    static func owner(connected: Bool, current: LibraryCacheKey, remembered: LibraryCacheKey?) -> LibraryCacheKey {
        if connected { return current }
        return remembered ?? current
    }

    /// A list already on screen. The background check has to finish or fail inside this, so 「正在更新」 cannot sit there.
    static let shownCheckTimeout: TimeInterval = 8
    /// A write, rename, move, or delete. The file page can cancel sooner.
    static let mutationTimeout: TimeInterval = 12

    /// Returns the first of `operation` and the deadline. Cancels the other. The caller does not stay parked past `seconds`.
    static func within<T>(_ seconds: TimeInterval, _ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { @MainActor in try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw FolderOpenTimeout()
            }
            do {
                guard let first = try await group.next() else { throw FolderOpenTimeout() }
                group.cancelAll()
                return first
            } catch {
                group.cancelAll()
                throw error
            }
        }
    }
}

struct FolderOpenTimeout: LocalizedError {
    var errorDescription: String? { "手机没有及时回应" }
}
