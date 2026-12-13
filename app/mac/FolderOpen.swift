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
}
