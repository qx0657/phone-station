import AppKit
import QuartzCore
import SwiftUI

// Resolve the property wrapper explicitly: Command Line Tools do not include
// the newer SwiftUI.State macro plugin with the same name.
typealias StationViewState<Value> = SwiftUI.State<Value>

enum StationChrome {
    static let cardRadius: CGFloat = 12
    /// Control-center cells have no resting plate, so this is stronger than the 6% row wash.
    static let controlHoverAlpha: CGFloat = 0.10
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

private struct StationScaledFont: ViewModifier {
    @Environment(\.stationTextFactor) private var factor
    var base: CGFloat
    var weight: Font.Weight = .regular
    func body(content: Content) -> some View {
        content.font(.system(size: (base * factor).rounded(), weight: weight))
    }
}

extension View {
    func stationFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(StationScaledFont(base: size, weight: weight))
    }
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
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(StationL10n.text(title)).font(.subheadline)
            Spacer(minLength: 8)
            if checking { ProgressView().controlSize(.mini).accessibilityHidden(true) }
            Text(StationL10n.text(status)).font(.system(size: 12, weight: online ? .medium : .regular))
                .foregroundStyle(online ? StationPalette.connected : checking ? StationPalette.caution : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 12).padding(.vertical, 11)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
    }

    static var groupDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }

    static func sectionTitle(_ title: String) -> some View {
        Text(StationL10n.text(title))
            .stationFont(size: 12, weight: .medium)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)
    }

    static func subpageHeader(_ title: String, backTitle: String, back: @escaping () -> Void) -> some View {
        StationSubpageHeader(title: title, backTitle: backTitle, back: back)
    }

    static func navigationRow(_ title: String, symbol: String, detail: String? = nil,
                              detailLineLimit: Int? = nil, needsAttention: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 18)
                    .foregroundStyle(needsAttention ? StationPalette.caution : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(StationL10n.text(title))
                    if let detail {
                        Text(StationL10n.text(detail))
                            .stationFont(size: 10)
                            .foregroundStyle(needsAttention ? StationPalette.caution : Color.secondary)
                            .lineLimit(detailLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(StationL10n.text(detail))
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, detail == nil ? 9 : 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 0) }
        .stationFont(size: 13)
    }

    static func toggleRow(_ title: String, symbol: String, subtitle: String? = nil,
                          isOn: Binding<Bool>, enabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.body)
                    .frame(width: 18)
                    .foregroundStyle(isOn.wrappedValue ? Color.primary : Color.secondary)
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationFont(size: 13)
                Spacer(minLength: 8)
                Toggle(StationL10n.text(title), isOn: isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!enabled)
            }
            if let subtitle {
                Text(StationL10n.text(subtitle))
                    .stationFont(size: 10)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 28)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(enabled ? 1 : 0.4)
    }

    static func feedbackBanner(_ text: String, busy: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if busy {
                ProgressView().controlSize(.small)
            }
            Text(StationL10n.text(text))
                .font(.subheadline)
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
        VStack(alignment: .leading, spacing: 8) {
            Button(action: back) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .stationFont(size: 11, weight: .semibold)
                        .accessibilityHidden(true)
                    Text(backTitle)
                        .stationFont(size: 12)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFadeStyle())
            .focused($backFocused)
            .background(HoverWash(radius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(backFocused ? Color.accentColor : .clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .padding(.leading, -6)
            .help(StationL10n.format("返回{0}", backTitle))
            .accessibilityLabel(StationL10n.format("返回{0}", backTitle))
            Text(StationL10n.text(title))
                .stationFont(size: 18, weight: .semibold)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 18)
    }
}

/// Keep operation feedback beside its controls; completed notices can be dismissed.
struct StationOperationFeedback: View {
    @ObservedObject var station: Station
    var body: some View {
        if let text = station.feedbackText {
            HStack(alignment: .top, spacing: 8) {
                StationRows.feedbackBanner(text, busy: station.feedback.activity != nil)
                if station.feedback.activity == nil, station.feedback.notice != nil {
                    Button { station.feedback.notice = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.borderless).help(StationL10n.text("收起操作反馈")).accessibilityLabel(StationL10n.text("收起操作反馈"))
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
                    .id(dialog).padding(16)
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
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? tint : Color.primary)
                    .frame(width: 21)
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationFont(size: 13, weight: .medium)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 7, enabled: enabled) }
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
        VStack(alignment: .leading, spacing: 8) {
            Button { station.setup.install() } label: {
                Label(StationL10n.text("安装或更新手机应用"), systemImage: "arrow.down.app")
                    .stationFont(size: 13).padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(PressFadeStyle())
                .disabled(station.feedback.activity != nil || !station.featureAllows("shell") || !station.featureAllows("files.read") || !station.featureAllows("files.write") || (station.link.serial == nil && station.remoteBlocker([.install]) != nil))
            if station.link.serial == nil, let blocker = station.remoteBlocker([.install]) {
                RemotePermissionHint(station: station, blocker: blocker).padding(12)
            }
            if let id = station.setup.installJobID {
                VStack(alignment: .leading, spacing: 6) {
                    Text(StationL10n.text("上次安装任务")).font(.caption).foregroundStyle(.secondary)
                    Text(StationL10n.text(id)).font(.caption.monospaced()).textSelection(.enabled)
                    HStack {
                        Button(StationL10n.text("查询原任务")) { station.setup.queryInstall() }.disabled(station.feedback.activity != nil)
                        Button(StationL10n.text("复制编号")) { station.setup.copyInstallJobID() }
                    }.buttonStyle(.borderless)
                }.padding(10)
            }
        }
    }
}
