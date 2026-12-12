import Combine
import Foundation

enum StationPage: Equatable, Hashable {
    case overview
    case screen
    case files
    case photos
    case apps
    case cleanup
    case relay
    case peripherals
    case ai
    case commands
    case activity
    case discover
    case editCommand
    case connection
    case stationPair
    case remoteRelay
    case features
    case remotePermissions
    case settingsGeneral
    case about

    var title: String {
        switch self {
        case .overview: return "概览"
        case .screen: return "屏幕"
        case .files: return "文件"
        case .photos: return "照片"
        case .apps: return "应用"
        case .cleanup: return "清理"
        case .relay: return "接力"
        case .peripherals: return "外设"
        case .ai: return "AI 接入"
        case .commands: return "命令与终端"
        case .activity: return "活动记录"
        case .discover: return "发现"
        case .editCommand: return "编辑命令"
        case .connection: return "连接"
        case .stationPair: return "工位配对"
        case .remoteRelay: return "远程接入"
        case .features: return "手机能力与授权"
        case .remotePermissions: return "远程访问范围"
        case .settingsGeneral: return "通用"
        case .about: return "关于"
        }
    }

    /// Monochrome mark beside the destination word. Not a status color.
    var mark: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .screen: return "display"
        case .files: return "folder"
        case .photos: return "photo"
        case .apps: return "square.stack.3d.up"
        case .cleanup: return "sparkles"
        case .relay: return "arrow.left.arrow.right"
        case .peripherals: return "cable.connector"
        case .ai: return "point.3.connected.trianglepath.dotted"
        case .commands, .editCommand: return "terminal"
        case .activity: return "list.bullet.rectangle"
        case .discover: return "wand.and.stars"
        case .connection: return "link"
        case .stationPair: return "person.2"
        case .remoteRelay: return "network"
        case .features: return "switch.2"
        case .remotePermissions: return "checkmark.shield"
        case .settingsGeneral: return "gearshape"
        case .about: return "info.circle"
        }
    }

    var workspaceBackFallback: StationPage {
        self == .editCommand ? .commands : .overview
    }

    var settingsBackFallback: StationPage {
        switch self {
        case .stationPair, .remoteRelay: return .connection
        case .remotePermissions: return .features
        default: return self
        }
    }

    var isWorkspaceNested: Bool { self == .editCommand }

    var isSettingsNested: Bool {
        switch self {
        case .stationPair, .remoteRelay, .remotePermissions: return true
        default: return false
        }
    }

    /// Sidebar highlight while a nested workspace page is open.
    var sidebarSection: StationPage {
        self == .editCommand ? .commands : self
    }

    /// Settings sidebar highlight while a nested settings page is open.
    var settingsSection: StationPage {
        switch self {
        case .stationPair, .remoteRelay: return .connection
        case .remotePermissions: return .features
        default: return self
        }
    }

    var settingsRoot: StationPage {
        switch self {
        case .connection, .stationPair, .remoteRelay: return .connection
        case .features, .remotePermissions: return .features
        case .about: return .about
        default: return .settingsGeneral
        }
    }
}

enum RelayTab: Equatable { case clipboard, notifications }

enum PhoneFeatureGroup: String, CaseIterable {
    case sharing, files, commands, screen
    var title: String {
        switch self {
        case .sharing: return "通知与剪贴板"
        case .files: return "文件访问"
        case .commands: return "命令与安装"
        case .screen: return "屏幕与手机控制"
        }
    }
    var keys: [String] {
        switch self {
        case .sharing: return ["clipboard", "notifications", "alerts"]
        case .files: return ["files.read", "files.write", "open"]
        case .commands: return ["shell"]
        case .screen: return ["capture", "screen", "awake", "torch"]
        }
    }
}

/// Return to the actual entry page; selecting an ancestor unwinds the path.
struct StationNavigation {
    var home: StationPage
    private var history: [StationPage] = []
    init(home: StationPage = .overview) { self.home = home }
    mutating func reset() { history.removeAll() }
    mutating func changed(from old: StationPage, to next: StationPage) {
        guard old != next else { return }
        if next == home { history.removeAll() }
        else if let index = history.lastIndex(of: next) { history.removeSubrange(index...) }
        else { history.append(old) }
    }
    func destination(fallback: StationPage) -> StationPage { history.last ?? fallback }
}

@MainActor
final class StationFeedback: ObservableObject {
    @Published var activity: String?
    @Published var notice: String?
}
