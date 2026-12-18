import SwiftUI

/// Single typography role scale for the Mac app. Every role scales with `stationTextFactor`.
enum StationType {
    /// Overview graphite card device name (28pt semibold).
    case deviceTitle
    /// Root page heading in the main window and Settings (24pt semibold).
    case pageTitle
    /// Nested subpage heading and major dual-column headings (18pt semibold).
    case subpageTitle
    /// Overview section headings, dialog titles, Control Center header, empty-state titles, sidebar title, About name, banner title (15pt semibold).
    case sectionTitle
    /// Primary body copy, list row titles, form inputs, descriptions (13pt regular).
    case body
    /// Emphasized row titles, action tiles, command rows, secondary actions (13pt medium).
    case bodyMedium
    /// Panel/card headers, selected sidebar destination, primary actions, stage titles (13pt semibold).
    case bodyStrong
    /// Grouped section labels, form field labels, compact action buttons, header pills, banner source (12pt medium).
    case label
    /// Row subtitles, helper copy, metadata, timestamps, back link, feedback, disclosure text (12pt regular).
    case caption
    /// Compact Control Center 3x2 tile captions, stage hints, thumbnail metadata, hover preview caption (11pt regular).
    case micro
    /// Compact badges such as recording clock and thumbnail tags (11pt semibold).
    case microStrong
    /// Monospaced technical data: command arguments, output, receipt/job IDs, LAN addresses (12pt monospaced).
    case code
    /// Monospaced gateway and MT addresses inside address plates (13pt monospaced).
    case codeAddress

    var size: CGFloat {
        switch self {
        case .deviceTitle: return 28
        case .pageTitle: return 24
        case .subpageTitle: return 18
        case .sectionTitle: return 15
        case .body, .bodyMedium, .bodyStrong, .codeAddress: return 13
        case .label, .caption, .code: return 12
        case .micro, .microStrong: return 11
        }
    }

    var weight: Font.Weight {
        switch self {
        case .deviceTitle, .pageTitle, .subpageTitle, .sectionTitle, .bodyStrong, .microStrong:
            return .semibold
        case .bodyMedium, .label:
            return .medium
        case .body, .caption, .micro, .code, .codeAddress:
            return .regular
        }
    }

    var design: Font.Design {
        switch self {
        case .code, .codeAddress: return .monospaced
        default: return .default
        }
    }
}

/// 4pt spacing scale shared across all Mac windows, popovers, and banners.
enum StationSpace {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    /// Horizontal margin shared by every root and nested workspace/Settings page.
    static let pageHorizontal: CGFloat = 28
}

/// Continuous corner radii shared across Mac controls, containers, and dialogs.
enum StationRadius {
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 14
    static let dialog: CGFloat = 16
}

/// Shared structural heights and widths for Mac sidebars, rows, controls, dialogs, and banners.
enum StationMetrics {
    static let sidebarMinWidth: CGFloat = 208
    static let sidebarMaxWidth: CGFloat = 256
    static let sidebarItemHeight: CGFloat = 32
    static let rowMinHeight: CGFloat = 40
    static let rowIconWidth: CGFloat = 20
    /// Leading indent for subtitle text inside a row (`rowIconWidth + StationSpace.sm`).
    static let rowSubtitleLeading: CGFloat = 32
    /// Leading indent from a row's outer edge to its text column (`StationSpace.sm + rowIconWidth + StationSpace.sm`).
    static let rowInsetLeading: CGFloat = 44
    static let actionTileHeight: CGFloat = 36
    static let controlRowHeight: CGFloat = 36
    static let controlTileHeight: CGFloat = 52
    static let controlCenterWidth: CGFloat = 360
    static let buttonHeight: CGFloat = 32
    static let compactButtonHeight: CGFloat = 28
    static let searchFieldHeight: CGFloat = 24
    static let dialogMaxWidth: CGFloat = 328
    static let dialogChoiceHeight: CGFloat = 44
    static let dialogButtonHeight: CGFloat = 40
    static let bannerWidth: CGFloat = 360
    static let bannerMinHeight: CGFloat = 94
    static let bannerIconSize: CGFloat = 42
    static let bannerCloseSize: CGFloat = 24
}

private struct StationTextFactorKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var stationTextFactor: CGFloat {
        get { self[StationTextFactorKey.self] }
        set { self[StationTextFactorKey.self] = newValue }
    }
}

private struct StationScaledRoleFont: ViewModifier {
    @Environment(\.stationTextFactor) private var factor
    var role: StationType
    var weight: Font.Weight?

    func body(content: Content) -> some View {
        content.font(.system(
            size: (role.size * factor).rounded(),
            weight: weight ?? role.weight,
            design: role.design
        ))
    }
}

extension View {
    func stationText(_ role: StationType, weight: Font.Weight? = nil) -> some View {
        modifier(StationScaledRoleFont(role: role, weight: weight))
    }
}
