import AppKit
import QuartzCore
import SwiftUI

// Resolve the property wrapper explicitly: Command Line Tools do not include
// the newer SwiftUI.State macro plugin with the same name.
typealias StationViewState<Value> = SwiftUI.State<Value>

enum StationChrome {
    static let cardRadius: CGFloat = StationRadius.md
    /// Control-center cells have no resting plate, so this is stronger than the 6% row wash.
    static let controlHoverAlpha: CGFloat = 0.10
}

enum StationPalette {
    static let background = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 30 / 255, green: 28 / 255, blue: 25 / 255, alpha: 1),
        light: NSColor(srgbRed: 247 / 255, green: 245 / 255, blue: 241 / 255, alpha: 1)))
    static let rail = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 20 / 255, green: 19 / 255, blue: 18 / 255, alpha: 1),
        light: NSColor(srgbRed: 239 / 255, green: 235 / 255, blue: 228 / 255, alpha: 1)))
    static let tile = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 40 / 255, green: 38 / 255, blue: 34 / 255, alpha: 1),
        light: NSColor(srgbRed: 251 / 255, green: 249 / 255, blue: 246 / 255, alpha: 1)))
    static let stageWell = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 22 / 255, green: 21 / 255, blue: 19 / 255, alpha: 1),
        light: NSColor(srgbRed: 236 / 255, green: 232 / 255, blue: 224 / 255, alpha: 1)))
    static let primaryActionBackground = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 243 / 255, green: 241 / 255, blue: 237 / 255, alpha: 1),
        light: NSColor(srgbRed: 38 / 255, green: 37 / 255, blue: 34 / 255, alpha: 1)))
    static let primaryActionForeground = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 24 / 255, green: 22 / 255, blue: 20 / 255, alpha: 1),
        light: NSColor(srgbRed: 250 / 255, green: 248 / 255, blue: 244 / 255, alpha: 1)))
    static let phoneBezel = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 13 / 255, green: 13 / 255, blue: 12 / 255, alpha: 1),
        light: NSColor(srgbRed: 28 / 255, green: 27 / 255, blue: 25 / 255, alpha: 1)))
    static let phoneIdleTop = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 38 / 255, green: 37 / 255, blue: 34 / 255, alpha: 1),
        light: NSColor(srgbRed: 250 / 255, green: 248 / 255, blue: 245 / 255, alpha: 1)))
    static let phoneIdleBottom = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 26 / 255, green: 25 / 255, blue: 23 / 255, alpha: 1),
        light: NSColor(srgbRed: 241 / 255, green: 237 / 255, blue: 230 / 255, alpha: 1)))
    static let deviceSurface = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 0.19, green: 0.20, blue: 0.19, alpha: 1),
        light: NSColor(srgbRed: 0.19, green: 0.21, blue: 0.20, alpha: 1)))
    static let deviceInk = Color(white: 0.97)
    static let secondaryInk = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 177 / 255, green: 172 / 255, blue: 164 / 255, alpha: 1),
        light: NSColor(srgbRed: 97 / 255, green: 92 / 255, blue: 84 / 255, alpha: 1)))
    static let connected = Color.primary
    static let caution = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 0.86, green: 0.62, blue: 0.34, alpha: 1),
        light: NSColor(srgbRed: 0.62, green: 0.38, blue: 0.14, alpha: 1)))
    static let recording = Color(nsColor: dynamic(
        dark: NSColor(srgbRed: 0.86, green: 0.42, blue: 0.38, alpha: 1),
        light: NSColor(srgbRed: 0.66, green: 0.24, blue: 0.20, alpha: 1)))
    static let windowBackground = dynamic(
        dark: NSColor(srgbRed: 30 / 255, green: 28 / 255, blue: 25 / 255, alpha: 1),
        light: NSColor(srgbRed: 247 / 255, green: 245 / 255, blue: 241 / 255, alpha: 1))

    private static func dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }
}

enum StationRows {
    static func connectionRow(_ title: String, symbol: String, status: String, online: Bool, checking: Bool = false) -> some View {
        HStack(spacing: StationSpace.sm) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .frame(width: StationMetrics.rowIconWidth)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(StationL10n.text(title))
                .stationText(.body)
            Spacer(minLength: StationSpace.xs)
            if checking { ProgressView().controlSize(.mini).accessibilityHidden(true) }
            Text(StationL10n.text(status))
                .stationText(.caption, weight: online ? .medium : .regular)
                .foregroundStyle(online ? StationPalette.connected : checking ? StationPalette.caution : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, StationSpace.sm)
        .padding(.vertical, StationSpace.xs)
        .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    static var groupDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }

    static var verticalDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
    }

    static func sectionTitle(_ title: String) -> some View {
        Text(StationL10n.text(title))
            .stationText(.label)
            .foregroundStyle(.secondary)
    }

    static func subpageHeader(_ title: String, backTitle: String, back: @escaping () -> Void) -> some View {
        StationSubpageHeader(title: title, backTitle: backTitle, back: back)
    }

    static func navigationRow(_ title: String, symbol: String, detail: String? = nil,
                              detailLineLimit: Int? = nil, needsAttention: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: StationSpace.sm) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: StationMetrics.rowIconWidth)
                    .foregroundStyle(needsAttention ? StationPalette.caution : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    Text(StationL10n.text(title))
                        .stationText(.body)
                    if let detail {
                        Text(StationL10n.text(detail))
                            .stationText(.caption)
                            .foregroundStyle(needsAttention ? StationPalette.caution : Color.secondary)
                            .lineLimit(detailLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(StationL10n.text(detail))
                    }
                }
                Spacer(minLength: StationSpace.xs)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, StationSpace.xs)
            .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: StationRadius.sm) }
    }

    static func toggleRow(_ title: String, symbol: String, subtitle: String? = nil,
                          isOn: Binding<Bool>, enabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: StationSpace.xxs) {
            HStack(spacing: StationSpace.sm) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: StationMetrics.rowIconWidth)
                    .foregroundStyle(isOn.wrappedValue ? Color.primary : Color.secondary)
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationText(.body)
                Spacer(minLength: StationSpace.xs)
                Toggle(StationL10n.text(title), isOn: isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!enabled)
            }
            if let subtitle {
                Text(StationL10n.text(subtitle))
                    .stationText(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, StationMetrics.rowSubtitleLeading)
            }
        }
        .padding(.horizontal, StationSpace.sm)
        .padding(.vertical, StationSpace.xs)
        .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
        .opacity(enabled ? 1 : 0.4)
    }

    static func feedbackBanner(_ text: String, busy: Bool) -> some View {
        HStack(alignment: .center, spacing: StationSpace.xs) {
            if busy {
                ProgressView().controlSize(.small)
            }
            Text(StationL10n.text(text))
                .stationText(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityAddTraits(.updatesFrequently)
    }

    static func appVersion() -> String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if short.isEmpty { return StationL10n.text("未知") }
        if build.isEmpty || build == short { return short }
        return "\(short) (\(build))"
    }
}

private struct StationSubpageHeader: View {
    let title: String
    let backTitle: String
    let back: () -> Void
    @FocusState private var backFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            Button(action: back) {
                HStack(spacing: StationSpace.xxs) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(backTitle)
                        .stationText(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, StationSpace.xxs)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFadeStyle())
            .focused($backFocused)
            .background(HoverWash(radius: StationRadius.xs))
            .overlay {
                RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous)
                    .strokeBorder(backFocused ? Color.accentColor : .clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .padding(.leading, -6)
            .help(StationL10n.format("返回{0}", backTitle))
            .accessibilityLabel(StationL10n.format("返回{0}", backTitle))
            Text(StationL10n.text(title))
                .stationText(.subpageTitle)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, StationSpace.pageHorizontal)
        .padding(.top, StationSpace.sm)
        .padding(.bottom, StationSpace.md)
    }
}

/// Keep operation feedback beside its controls; completed notices can be dismissed.
struct StationOperationFeedback: View {
    @ObservedObject var station: Station
    var body: some View {
        if let text = station.feedbackText {
            HStack(alignment: .top, spacing: StationSpace.xs) {
                StationRows.feedbackBanner(text, busy: station.feedback.activity != nil)
                if station.feedback.activity == nil, station.feedback.notice != nil {
                    Button { station.feedback.notice = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .medium))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(StationL10n.text("收起操作反馈"))
                    .accessibilityLabel(StationL10n.text("收起操作反馈"))
                }
            }
        }
    }
}

private struct StationContentHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct StationFillsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var stationFills: Bool {
        get { self[StationFillsKey.self] }
        set { self[StationFillsKey.self] = newValue }
    }
}

/// Hug short pages, while keeping expanded help and long states within the screen.
/// The main window and Settings fill the available column instead of hugging a menu-bar height.
private struct StationScrollIDKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var stationScrollID: String? {
        get { self[StationScrollIDKey.self] }
        set { self[StationScrollIDKey.self] = newValue }
    }
}

struct StationPageScroll<Content: View>: View {
    var maxHeight: CGFloat = 560
    @Environment(\.stationFills) private var fills
    @Environment(\.stationScrollID) private var scrollID
    @ViewBuilder var content: () -> Content
    @StationViewState private var contentHeight: CGFloat = 300

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content().frame(maxWidth: .infinity, alignment: .leading)
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: StationContentHeight.self, value: geometry.size.height)
                    })
            }
            .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil)
            .frame(height: fills ? nil : min(contentHeight, maxHeight, max(200, (NSScreen.main?.visibleFrame.height ?? 900) - 96)))
            .onPreferenceChange(StationContentHeight.self) { height in
                if height > 0 { contentHeight = height }
            }
            .onAppear { scroll(proxy) }
            .onChange(of: scrollID) { _, _ in scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let scrollID else { return }
        proxy.scrollTo(scrollID, anchor: .top)
    }
}

struct StationBackHeader: View {
    @ObservedObject var station: Station
    var title: String
    var settings: Bool

    var body: some View {
        if settings ? station.settingsCanGoBack : station.workspaceCanGoBack {
            StationRows.subpageHeader(title, backTitle: settings ? station.settingsBackTitle : station.workspaceBackTitle) {
                if settings { station.goBackSettings() } else { station.goBackWorkspace() }
            }
        }
    }
}

struct StationDialogOverlay<Content: View>: View {
    @ObservedObject var station: Station
    var settings: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            content()
                .disabled(station.dialog != nil)
                .allowsHitTesting(station.dialog == nil)
                .accessibilityHidden(station.dialog != nil)
            if let dialog = station.dialog {
                Color.black.opacity(0.24).onTapGesture { station.dialog = nil }
                    .accessibilityHidden(true)
                StationDialogContent(kind: dialog, appearance: station.appearance,
                    removeRemote: { station.mcp.unpairRemote() }, cancel: { station.dialog = nil })
                    .id(dialog).padding(StationSpace.md)
            }
        }
        .environment(\.locale, station.appearance.locale)
        .environment(\.stationTextFactor, station.appearance.textFactor)
        .environment(\.stationFills, true)
        .onExitCommand { _ = station.performEscape(settings: settings) }
    }
}

extension View {
    /// Full-width alignment for a group of rows. The page itself is the surface;
    /// `StationRows.groupDivider` separates rows.
    func elevatedGroup() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Standard page content margins shared across workspace and Settings pages.
    func stationPageContent(top: CGFloat = StationSpace.xxs, bottom: CGFloat = StationSpace.xl) -> some View {
        padding(.horizontal, StationSpace.pageHorizontal)
            .padding(.top, top)
            .padding(.bottom, bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shared high-contrast primary and quiet secondary action button used on Screen and AI Access.
struct StationActionButton: View {
    let title: String
    var symbol: String? = nil
    var prominent: Bool = true
    var compact: Bool = false
    var enabled: Bool = true
    var isDefault: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: StationSpace.xxs) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 11 : 12, weight: prominent ? .semibold : .medium))
                        .accessibilityHidden(true)
                }
                Text(StationL10n.text(title))
                    .stationText(compact ? .label : (prominent ? .bodyStrong : .bodyMedium),
                                 weight: prominent ? .semibold : .medium)
            }
            .foregroundStyle(prominent ? StationPalette.primaryActionForeground : Color.primary)
            .padding(.horizontal, compact ? StationSpace.sm : StationSpace.md)
            .padding(.vertical, compact ? 6 : StationSpace.xs)
            .frame(minHeight: compact ? StationMetrics.compactButtonHeight : StationMetrics.buttonHeight)
            .background(
                prominent ? StationPalette.primaryActionBackground : StationPalette.tile,
                in: RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
            )
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background {
            if !prominent {
                HoverWash(radius: StationRadius.sm, enabled: enabled)
            }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .modifier(StationDefaultActionShortcut(enabled: isDefault && enabled))
    }
}

private struct StationDefaultActionShortcut: ViewModifier {
    var enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(.defaultAction)
        } else {
            content
        }
    }
}

struct ActionTile: View {
    let title: String
    let symbol: String
    let active: Bool
    let tint: Color
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: StationSpace.xs) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? tint : Color.primary)
                    .frame(width: StationMetrics.rowIconWidth)
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationText(.bodyMedium)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, StationSpace.xs)
            .padding(.vertical, StationSpace.xs)
            .frame(maxWidth: .infinity, minHeight: StationMetrics.actionTileHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: StationRadius.sm, enabled: enabled) }
        .disabled(!enabled)
        .opacity(enabled || active ? 1 : 0.55)
    }
}

struct PressFadeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.62 : 1)
    }
}

/// Hover wash without `@State`. Command Line Tools ship SwiftUI property wrappers, not the State macro plugin.
struct HoverWash: NSViewRepresentable {
    var radius: CGFloat = 8
    var enabled: Bool = true
    var alpha: CGFloat = 0.06
    /// Menu-bar popovers are not always the key window. Pass true so hover still paints there.
    var tracksOutsideKeyWindow = false
    var onInside: ((Bool) -> Void)?
    var onFrame: ((NSRect, NSWindow) -> Void)?

    func makeNSView(context: Context) -> HoverWashView {
        let view = HoverWashView()
        view.radius = radius
        view.tracksHover = enabled
        view.washAlpha = alpha
        view.tracksOutsideKeyWindow = tracksOutsideKeyWindow
        return view
    }

    func updateNSView(_ nsView: HoverWashView, context: Context) {
        nsView.radius = radius
        nsView.tracksHover = enabled
        nsView.washAlpha = alpha
        nsView.tracksOutsideKeyWindow = tracksOutsideKeyWindow
        nsView.onInside = onInside
        nsView.onFrame = onFrame
        if !enabled { nsView.clearWash() }
        if onFrame != nil { nsView.reportFrameIfNeeded(deferred: true) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HoverWashView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
}

final class HoverWashView: NSView {
    var radius: CGFloat = 8 {
        didSet { applyCorner() }
    }
    var tracksHover = true
    var washAlpha: CGFloat = 0.06 {
        didSet {
            guard washAlpha != oldValue, inside else { return }
            fade(to: washColor)
        }
    }
    var tracksOutsideKeyWindow = false {
        didSet {
            guard tracksOutsideKeyWindow != oldValue else { return }
            updateTrackingAreas()
        }
    }
    var onInside: ((Bool) -> Void)?
    var onFrame: ((NSRect, NSWindow) -> Void)?
    private var tracking: NSTrackingArea?
    private var lastReported: NSRect?
    private var inside = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        applyCorner()
    }

    private func applyCorner() {
        // Grouped rows pass radius 0. The card's clip rounds their outer corners;
        // a radius here would also round the edge that meets the next row.
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = radius > 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let activity: NSTrackingArea.Options = tracksOutsideKeyWindow ? .activeAlways : .activeInKeyWindow
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, activity, .inVisibleRect],
            owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard tracksHover else { return }
        inside = true
        fade(to: washColor)
        onInside?(true)
        reportFrameIfNeeded(deferred: false)
    }

    override func mouseExited(with event: NSEvent) {
        lastReported = nil
        clearWash()
        onInside?(false)
    }

    func reportFrameIfNeeded(deferred: Bool) {
        guard let window, let onFrame else { return }
        let rect = window.convertToScreen(convert(bounds, to: nil))
        guard rect.width > 1, rect.height > 1 else { return }
        if let lastReported, lastReported.equalTo(rect) { return }
        lastReported = rect
        if deferred {
            DispatchQueue.main.async { onFrame(rect, window) }
        } else {
            onFrame(rect, window)
        }
    }

    func clearWash() {
        inside = false
        fade(to: NSColor.clear.cgColor)
    }

    private var washColor: CGColor {
        NSColor.labelColor.withAlphaComponent(washAlpha).cgColor
    }

    private func fade(to color: CGColor?) {
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = layer?.backgroundColor
        fade.toValue = color
        fade.duration = 0.12
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(fade, forKey: "wash")
        layer?.backgroundColor = color
    }
}

/// Shared install and receipt actions, with the same authorization checks at every entry.
struct PhoneAppInstallControls: View {
    @ObservedObject var station: Station
    var body: some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            Button { station.setup.install() } label: {
                HStack(spacing: StationSpace.sm) {
                    Image(systemName: "arrow.down.app")
                        .font(.system(size: 14, weight: .regular))
                        .frame(width: StationMetrics.rowIconWidth)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(StationL10n.text("安装或更新手机应用"))
                        .stationText(.body)
                }
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, StationSpace.xs)
                .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFadeStyle())
            .background { HoverWash(radius: StationRadius.sm) }
            .disabled(station.feedback.activity != nil || !station.featureAllows("shell") || !station.featureAllows("files.read") || !station.featureAllows("files.write") || (station.link.serial == nil && station.remoteBlocker([.install]) != nil))
            if station.link.serial == nil, let blocker = station.remoteBlocker([.install]) {
                RemotePermissionHint(station: station, blocker: blocker)
                    .padding(.horizontal, StationSpace.sm)
                    .padding(.vertical, StationSpace.xs)
            }
            if let id = station.setup.installJobID {
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    Text(StationL10n.text("上次安装任务"))
                        .stationText(.caption)
                        .foregroundStyle(.secondary)
                    Text(StationL10n.text(id))
                        .stationText(.code)
                        .textSelection(.enabled)
                    HStack(spacing: StationSpace.sm) {
                        Button(StationL10n.text("查询原任务")) { station.setup.queryInstall() }
                            .disabled(station.feedback.activity != nil)
                        Button(StationL10n.text("复制编号")) { station.setup.copyInstallJobID() }
                    }
                    .buttonStyle(.borderless)
                    .stationText(.caption)
                }
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, StationSpace.xs)
            }
        }
    }
}
