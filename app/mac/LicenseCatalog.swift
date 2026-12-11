import Foundation

/// Free, buyout, and later subscription marks. Enforcement stays off until a license file exists.
enum LicenseTier: String, Equatable {
    case free
    case buyout
    case subscription
}

struct LicenseOffer: Equatable {
    let id: String
    let title: String
    let tier: LicenseTier
    /// Stop, undo, permissions, activity, and safety stay available without a purchase.
    let alwaysAvailable: Bool
}

enum LicenseCatalog {
    /// Changing this flag is the only switch for paid entry points. It does not lock safety actions.
    static let enforced = false

    static let offers: [LicenseOffer] = [
        LicenseOffer(id: "connect", title: "连接", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "screen", title: "投屏、截图与录屏", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "clipboard", title: "剪贴板", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "notifications", title: "通知", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "files", title: "基础文件与传送", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "ai", title: "AI 接入", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "stop", title: "停止", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "undo", title: "撤销", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "permissions", title: "权限", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "activity", title: "活动记录", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "safety", title: "安全相关操作", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "relay-self", title: "自建中继", tier: .free, alwaysAvailable: true),
        LicenseOffer(id: "cleanup", title: "清理", tier: .buyout, alwaysAvailable: false),
        LicenseOffer(id: "photos", title: "照片整理", tier: .buyout, alwaysAvailable: false),
        LicenseOffer(id: "apps", title: "应用管理", tier: .buyout, alwaysAvailable: false),
        LicenseOffer(id: "microphone", title: "麦克风", tier: .buyout, alwaysAvailable: false),
        LicenseOffer(id: "camera", title: "摄像头", tier: .buyout, alwaysAvailable: false),
        LicenseOffer(id: "devices", title: "多设备", tier: .buyout, alwaysAvailable: false),
        LicenseOffer(id: "hosted-relay", title: "官方托管中继", tier: .subscription, alwaysAvailable: false),
    ]

    static func offer(_ id: String) -> LicenseOffer? { offers.first { $0.id == id } }

    static func note(_ tier: LicenseTier) -> String {
        switch tier {
        case .free: return "包含在免费功能里。"
        case .buyout: return "方向是买断。授权还没启用，现在不拦截。"
        case .subscription: return "以后可以按订阅提供。现在不拦截。"
        }
    }
}
