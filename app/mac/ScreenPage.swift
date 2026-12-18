import SwiftUI

/// Host only. Removing the screen page detaches this view and leaves the stream running.
struct EmbeddedScreenHostView: NSViewRepresentable {
    @ObservedObject var station: Station

    func makeCoordinator() -> Coordinator { Coordinator(station.screen) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard station.screen.presentation == .embedded else { return }
        station.screen.attachEmbeddedHost(nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.screen.detachEmbeddedHost(nsView)
    }

    final class Coordinator {
        let screen: ScreenSession
        init(_ screen: ScreenSession) { self.screen = screen }
    }
}

struct ScreenWorkspace: View {
    @ObservedObject var station: Station
    @Environment(\.stationTextFactor) private var textFactor

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 660 && textFactor <= 1.25
            if wide {
                HStack(alignment: .top, spacing: 20) {
                    stageColumn(lockedHeight: nil)
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                        .accessibilityHidden(true)
                    ScreenCaptureGallery(station: station, compact: false)
                        .frame(width: 264)
                }
                .padding(.horizontal, 28)
                .padding(.top, 2)
                .padding(.bottom, 22)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            } else {
                StationPageScroll {
                    VStack(alignment: .leading, spacing: 18) {
                        stageColumn(lockedHeight: 440)
                        StationRows.groupDivider
                        ScreenCaptureGallery(station: station, compact: true)
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .onAppear { station.files.refresh() }
        .onDisappear { station.files.dismissPreview() }
    }

    private func stageColumn(lockedHeight: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScreenStageWell(station: station)
                .frame(maxWidth: .infinity, maxHeight: lockedHeight == nil ? .infinity : nil)
                .frame(minHeight: lockedHeight == nil ? 340 : nil)
                .frame(height: lockedHeight)
            ScreenActionStrip(station: station)
            if station.screen.presentation != .idle || station.canStartScreen, let gate = station.remoteCaptureGate() {
                ScreenStatusLine(station: station, gate: gate)
            }
            StationOperationFeedback(station: station)
        }
        .frame(maxWidth: .infinity, maxHeight: lockedHeight == nil ? .infinity : nil, alignment: .top)
    }
}

private struct ScreenStageWell: View {
    @ObservedObject var station: Station
    @StationViewState private var showingSecurityNote = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(StationPalette.stageWell)
            stageCenter
                .padding(.horizontal, 20)
                .padding(.top, 38)
                .padding(.bottom, 18)
            VStack {
                HStack(spacing: 8) {
                    topLeftBadge
                    Spacer(minLength: 8)
                    securityHintButton
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var topLeftBadge: some View {
        if station.screen.isRecording {
            recordingChip
        } else if let label = activePillLabel {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.primary.opacity(0.65))
                    .frame(width: 6, height: 6)
                Text(StationL10n.text(label))
                    .stationFont(size: 11, weight: .medium)
                    .foregroundStyle(StationPalette.secondaryInk)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
    }

    private var activePillLabel: String? {
        switch station.screen.presentation {
        case .embedded:
            switch station.screen.activeChannelLabel {
            case ScreenChannel.remote: return "远程 · 投屏中"
            case ScreenChannel.localNative: return "本机原生 · 投屏中"
            default: return nil
            }
        case .detached:
            return "独立小窗 · 投屏中"
        case .externalScrcpy:
            return "外部窗口 · 投屏中"
        case .idle:
            return nil
        }
    }

    private var securityHintButton: some View {
        Button {
            showingSecurityNote.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11, weight: .medium))
                Text(StationL10n.text("安全界面保护"))
                    .stationFont(size: 11)
            }
            .foregroundStyle(StationPalette.secondaryInk.opacity(0.85))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 6) }
        .popover(isPresented: $showingSecurityNote, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(StationL10n.text("安全界面保护"))
                    .stationFont(size: 12, weight: .semibold)
                    .foregroundStyle(.primary)
                Text(StationL10n.text("密码、金融等受保护页面会受 Android 系统限制显示黑屏。"))
                    .stationFont(size: 12)
                    .foregroundStyle(StationPalette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 232, alignment: .leading)
            .padding(12)
            .fixedSize()
        }
        .help(StationL10n.text("密码、金融等受保护页面会受 Android 系统限制显示黑屏。"))
        .accessibilityLabel(StationL10n.text("安全界面保护"))
    }

    @ViewBuilder private var stageCenter: some View {
        switch station.screen.presentation {
        case .embedded:
            PhoneChassisFrame(aspectRatio: station.screen.videoAspectRatio ?? (9.0 / 19.2), live: true) {
                EmbeddedScreenHostView(station: station)
                    .accessibilityLabel(StationL10n.text("手机画面"))
            }
        case .detached:
            DetachedWindowCard(
                title: "正在独立小窗中投屏",
                detail: station.screen.remoteReadOnly
                    ? "画面已在桌面独立窗口中保持运行。这次只看画面。"
                    : "画面已在桌面独立窗口中保持运行，可一边使用其他应用一边操作手机。") {
                ScreenPrimaryButton(title: "收回此页", symbol: "arrow.down.backward.square") {
                    station.screen.attachMirror()
                }
                ScreenSecondaryButton(title: "提到前台") {
                    station.screen.focusMirrorWindow()
                }
            }
        case .externalScrcpy:
            DetachedWindowCard(
                title: "正在外部投屏窗口中显示",
                detail: "本地 scrcpy 窗口独立运行，可继续在这里截图或录屏。") {
                ScreenPrimaryButton(title: "提到前台", symbol: "macwindow") {
                    station.screen.focusMirrorWindow()
                }
                ScreenSecondaryButton(title: "关闭投屏") {
                    station.screen.stopMirror()
                }
            }
        case .idle:
            PhoneChassisFrame(aspectRatio: 9.0 / 19.2, live: false) {
                if station.screen.isConnecting {
                    connectingScreen
                } else if station.screen.isRecording {
                    recordingOnlyScreen
                } else {
                    idleScreen
                }
            }
        }
    }

    private var connectingScreen: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(StationL10n.text("正在连接画面…"))
                .stationFont(size: 13, weight: .semibold)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text(StationL10n.text(connectingDetail))
                .stationFont(size: 11)
                .foregroundStyle(StationPalette.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ScreenSecondaryButton(title: "取消") {
                station.screen.stopMirror()
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
    }

    private var connectingDetail: String {
        switch station.screen.activeChannelLabel {
        case ScreenChannel.remote:
            return ScreenControlCopy.connectingDetail(readOnly: station.screen.remoteReadOnly)
        case ScreenChannel.localNative:
            return "正在准备本机画面。"
        default:
            return "正在连接画面…"
        }
    }

    private var recordingOnlyScreen: some View {
        VStack(spacing: 10) {
            Image(systemName: "record.circle.fill")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(StationPalette.recording)
                .accessibilityHidden(true)
            Text(StationL10n.text("录屏进行中"))
                .stationFont(size: 13, weight: .semibold)
                .foregroundStyle(.primary)
            Text(StationL10n.text("结束后保存为 MP4。"))
                .stationFont(size: 11)
                .foregroundStyle(StationPalette.secondaryInk)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
    }

    private var idleScreen: some View {
        let availability = ScreenAvailability.resolve(station)
        return VStack(spacing: 10) {
            Text(StationL10n.text(station.workstationDeviceName))
                .stationFont(size: 13, weight: .semibold)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            switch availability {
            case .ready(let subtitle):
                Text(StationL10n.text(subtitle))
                    .stationFont(size: 11)
                    .foregroundStyle(StationPalette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                ScreenPrimaryButton(title: "开始投屏", symbol: "play.fill") {
                    station.screen.startMirror(target: .embedded)
                }
                .padding(.top, 4)
            case .paused:
                blockedContent(reason: "手机工位已暂停。在手机首页恢复使用后才能投屏。", action: "查看恢复方法") {
                    station.openFeatures()
                }
            case .featureOff:
                blockedContent(reason: "屏幕功能未开启。", action: "手机能力与授权") {
                    station.openFeatures(.screen)
                }
            case .offline:
                blockedContent(reason: "还没有可用的投屏连接。", action: "连接设置") {
                    station.showSettings(.connection)
                }
            case .blocked(let gate):
                blockedContent(reason: gate.reason, action: gate.action) {
                    station.applyScreenGate(gate)
                }
            case .busy:
                Text(StationL10n.text("暂时不能开始投屏。"))
                    .stationFont(size: 11, weight: .medium)
                    .foregroundStyle(StationPalette.caution)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 16)
    }

    private func blockedContent(reason: String, action: String?, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(StationPalette.caution)
                .accessibilityHidden(true)
            Text(StationL10n.text(reason))
                .stationFont(size: 11)
                .foregroundStyle(StationPalette.caution)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                ScreenSecondaryButton(title: action, action: perform)
            }
        }
    }

    private var recordingChip: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 6) {
                Circle()
                    .fill(StationPalette.recording)
                    .frame(width: 6, height: 6)
                Text(StationL10n.format("录屏 {0}", recordingClock))
                    .stationFont(size: 11, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(StationPalette.recording)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(StationPalette.recording.opacity(0.14), in: Capsule())
            .overlay {
                Capsule().strokeBorder(StationPalette.recording.opacity(0.32), lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(StationL10n.format("录屏 {0}", recordingClock))
        }
    }

    private var recordingClock: String {
        guard let start = station.screen.recordingStarted else { return "0:00" }
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Shared phone silhouette for idle, connecting, and embedded live video.
private struct PhoneChassisFrame<Content: View>: View {
    let aspectRatio: CGFloat
    let live: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        let portrait = aspectRatio <= 1.0
        ZStack(alignment: .trailing) {
            ZStack {
                if live {
                    Color.black
                } else {
                    LinearGradient(
                        colors: [StationPalette.phoneIdleTop, StationPalette.phoneIdleBottom],
                        startPoint: .top,
                        endPoint: .bottom)
                }
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !live && portrait {
                    VStack {
                        Capsule()
                            .fill(Color.primary.opacity(0.14))
                            .frame(width: 44, height: 9)
                            .padding(.top, 10)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: live ? 20 : 22, style: .continuous))
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(StationPalette.phoneBezel)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: Color.black.opacity(0.28), radius: 18, x: 0, y: 10)
            if portrait {
                VStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 2, height: 30)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 2, height: 20)
                }
                .offset(x: 2, y: -42)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .aspectRatio(max(0.35, min(2.4, aspectRatio)), contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: live ? .infinity : 420)
    }
}

private struct DetachedWindowCard<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(width: 66, height: 48)
                    .offset(x: -18, y: -4)
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(StationPalette.tile)
                    .frame(width: 38, height: 64)
                    .overlay {
                        VStack {
                            Capsule()
                                .fill(Color.primary.opacity(0.25))
                                .frame(width: 12, height: 2.5)
                                .padding(.top, 5)
                            Spacer()
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.28), lineWidth: 1.2)
                    }
                    .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 5)
            }
            .frame(width: 96, height: 68)
            .accessibilityHidden(true)

            Text(StationL10n.text(title))
                .stationFont(size: 14, weight: .semibold)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text(StationL10n.text(detail))
                .stationFont(size: 12)
                .foregroundStyle(StationPalette.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
            HStack(spacing: 8) {
                actions()
            }
            .padding(.top, 2)
        }
        .padding(16)
    }
}

private struct ScreenPrimaryButton: View {
    let title: String
    var symbol: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(StationL10n.text(title))
                    .stationFont(size: 12, weight: .semibold)
            }
            .foregroundStyle(StationPalette.primaryActionForeground)
            .padding(.horizontal, 15)
            .padding(.vertical, 7)
            .background(StationPalette.primaryActionBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
    }
}

private struct ScreenSecondaryButton: View {
    let title: String
    var symbol: String? = nil
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                        .accessibilityHidden(true)
                }
                Text(StationL10n.text(title))
                    .stationFont(size: 12, weight: .medium)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(StationPalette.tile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 8, enabled: enabled) }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

private enum ScreenAvailability {
    case ready(String)
    case paused
    case featureOff
    case offline
    case blocked(ScreenControlCopy.Gate)
    case busy

    @MainActor
    static func resolve(_ station: Station) -> ScreenAvailability {
        if station.isPhonePaused { return .paused }
        if !station.featureAllows("screen") { return .featureOff }
        if station.canStartScreen {
            if station.link.serial != nil {
                return .ready(station.screen.localNativeAvailable() ? "本地已就绪，点击在页内操控" : "本地独立窗口就绪")
            }
            return .ready(ScreenControlCopy.readyDetail(station.remoteControls.screenPath))
        }
        if station.link.serial == nil && !station.remoteControls.canScreen {
            if let gate = station.remoteScreenGate() { return .blocked(gate) }
            if station.feedback.activity != nil { return .busy }
            return .offline
        }
        return .busy
    }
}

private struct ScreenActionStrip: View {
    @ObservedObject var station: Station
    @Environment(\.stationTextFactor) private var textFactor

    var body: some View {
        Group {
            if textFactor > 1.25 {
                VStack(alignment: .leading, spacing: 6) {
                    if station.screen.presentation == .embedded && station.screen.supportsNativeInput {
                        navRow
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        screenshotButton
                        recordButton
                        stayAwakeButton(compact: false)
                        if station.screen.presentation == .embedded { popOutButton }
                        if station.screen.isMirroring { closeButton }
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        if station.screen.presentation == .embedded && station.screen.supportsNativeInput {
                            navRow
                            Rectangle()
                                .fill(Color.primary.opacity(0.12))
                                .frame(width: 1, height: 18)
                                .padding(.horizontal, 4)
                                .accessibilityHidden(true)
                        }
                        screenshotButton
                        recordButton
                        stayAwakeButton(compact: station.screen.presentation == .embedded)
                        Spacer(minLength: 8)
                        if station.screen.presentation == .embedded {
                            popOutButton
                            closeButton
                        } else if station.screen.isMirroring {
                            closeButton
                        } else {
                            Text(StationL10n.text(station.link.serial == nil
                                ? ScreenControlCopy.inputHint(station.remoteControls.screenPath)
                                : "支持鼠标与键盘操控"))
                                .stationFont(size: 11)
                                .foregroundStyle(StationPalette.secondaryInk.opacity(0.75))
                                .padding(.trailing, 4)
                                .lineLimit(1)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            if station.screen.presentation == .embedded && station.screen.supportsNativeInput {
                                navRow
                                Rectangle()
                                    .fill(Color.primary.opacity(0.12))
                                    .frame(width: 1, height: 18)
                                    .padding(.horizontal, 4)
                                    .accessibilityHidden(true)
                            }
                            screenshotButton
                            recordButton
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 4) {
                            stayAwakeButton(compact: false)
                            Spacer(minLength: 8)
                            if station.screen.presentation == .embedded {
                                popOutButton
                                closeButton
                            } else if station.screen.isMirroring {
                                closeButton
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StationPalette.tile, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var navRow: some View {
        HStack(spacing: 2) {
            navKey(.back, symbol: "chevron.backward", label: "返回键")
            navKey(.home, symbol: "circle", label: "主页键")
            navKey(.overview, symbol: "square.on.square", label: "最近任务")
        }
    }

    private var screenshotButton: some View {
        ScreenStripButton(
            title: station.screen.presentation == .embedded ? "截图" : "截取画面",
            symbol: "camera",
            enabled: station.canScreenshot,
            help: station.link.serial == nil ? station.remoteControls.captureStatusReason : nil) {
            station.screenshot()
        }
    }

    private var recordButton: some View {
        let recording = station.screen.isRecording
        let title = recording
            ? (station.screen.isStoppingRecording ? "保存中…" : "停止录屏")
            : "开始录屏"
        return ScreenStripButton(
            title: title,
            symbol: recording ? "stop.circle.fill" : "record.circle",
            tint: recording ? StationPalette.recording : .primary,
            fill: recording ? StationPalette.recording.opacity(0.12) : .clear,
            enabled: recording ? !station.screen.isStoppingRecording : station.canStartScreen) {
            if recording {
                station.screen.stopRecording()
            } else {
                station.screen.startRecording(target: .embedded)
            }
        }
    }

    private func stayAwakeButton(compact: Bool) -> some View {
        let active = station.stayAwakeOn
        return ScreenStripButton(
            title: compact ? "亮屏" : "保持亮屏",
            symbol: active ? "sun.max.fill" : "sun.max",
            tint: active ? StationPalette.connected : .primary,
            fill: active ? Color.primary.opacity(0.10) : .clear,
            enabled: station.canStayAwake) {
            station.setStayAwake(!active)
        }
        .accessibilityLabel(StationL10n.text("保持亮屏"))
        .accessibilityValue(StationL10n.text(active ? "已开启" : "已关闭"))
        .help(StationL10n.text(active ? "正在保持手机屏幕常亮，点击关闭" : "防止手机自动息屏"))
    }

    private var popOutButton: some View {
        ScreenStripButton(
            title: "弹出小窗",
            symbol: "arrow.up.forward.square",
            enabled: true) {
            station.screen.detachMirror()
        }
    }

    private var closeButton: some View {
        ScreenStripButton(
            title: station.screen.presentation == .embedded ? "关闭" : "关闭投屏",
            symbol: "xmark",
            tint: StationPalette.recording,
            enabled: true) {
            station.screen.stopMirror()
        }
    }

    private func navKey(_ key: ScreenNavigationKey, symbol: String, label: String) -> some View {
        Button { station.screen.sendNavigationKey(key) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(StationPalette.secondaryInk)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 7) }
        .help(StationL10n.text(label))
        .accessibilityLabel(StationL10n.text(label))
    }
}

private struct ScreenStatusLine: View {
    @ObservedObject var station: Station
    let gate: ScreenControlCopy.Gate

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(StationL10n.text(gate.reason))
                .stationFont(size: 11)
                .foregroundStyle(StationPalette.caution)
                .fixedSize(horizontal: false, vertical: true)
            if let action = gate.action {
                Button(StationL10n.text(action)) { station.applyScreenGate(gate) }
                    .buttonStyle(.borderless)
                    .stationFont(size: 11, weight: .medium)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ScreenStripButton: View {
    let title: String
    let symbol: String
    var tint: Color = .primary
    var fill: Color = .clear
    var enabled: Bool = true
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationFont(size: 12, weight: .medium)
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 7, enabled: enabled) }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help(help.map { StationL10n.text($0) } ?? "")
    }
}

private enum ScreenCaptureFilter: Hashable {
    case all
    case shots
    case recordings
}

struct ScreenCaptureGallery: View {
    @ObservedObject var station: Station
    var compact: Bool = false
    @StationViewState private var filter: ScreenCaptureFilter = .all

    var body: some View {
        let files = station.files.recentFiles
        let shots = files.filter { RecentFileStyle.kind(for: $0) != "录屏" }
        let recordings = files.filter { RecentFileStyle.kind(for: $0) == "录屏" }
        let shown = filteredCaptures(files, filter: filter)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Text(StationL10n.text("最近捕获"))
                    .stationFont(size: 13, weight: .semibold)
                Text(files.count.formatted())
                    .stationFont(size: 12)
                    .foregroundStyle(StationPalette.secondaryInk)
                    .monospacedDigit()
                Spacer(minLength: 6)
                Button { station.files.openCapturesFolder() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 11, weight: .medium))
                            .accessibilityHidden(true)
                        Text(StationL10n.text("目录"))
                            .stationFont(size: 11, weight: .medium)
                    }
                    .foregroundStyle(StationPalette.secondaryInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressFadeStyle())
                .background { HoverWash(radius: 6) }
                .help(StationL10n.text("在 Finder 中打开目录"))
                .accessibilityLabel(StationL10n.text("在 Finder 中打开目录"))
            }

            if !shots.isEmpty && !recordings.isEmpty {
                Picker(StationL10n.text("最近捕获"), selection: $filter) {
                    Text(StationL10n.text("全部")).tag(ScreenCaptureFilter.all)
                    Text(StationL10n.text("截图")).tag(ScreenCaptureFilter.shots)
                    Text(StationL10n.text("录屏")).tag(ScreenCaptureFilter.recordings)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel(StationL10n.text("最近捕获"))
            }

            if files.isEmpty {
                emptyState
            } else if shown.isEmpty {
                Text(StationL10n.text("这一组里还没有文件。"))
                    .stationFont(size: 12)
                    .foregroundStyle(StationPalette.secondaryInk)
                    .padding(.top, 12)
            } else if compact {
                captureGrid(shown)
            } else {
                ScrollView {
                    captureGrid(shown)
                        .padding(.bottom, 8)
                }
            }
        }
        .frame(maxHeight: compact ? nil : .infinity, alignment: .top)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(StationPalette.tile)
                    .frame(width: 36, height: 36)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(StationPalette.secondaryInk)
            }
            .accessibilityHidden(true)

            Text(StationL10n.text("还没有截图或录屏"))
                .stationFont(size: 12, weight: .semibold)
                .foregroundStyle(.primary)
            Text(StationL10n.text("截取的画面会自动显示在这里，支持一键复制或直接拖到其他应用。"))
                .stationFont(size: 11)
                .foregroundStyle(StationPalette.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if station.canScreenshot {
                ScreenSecondaryButton(title: "立即截一张", symbol: "camera", enabled: station.canScreenshot) {
                    station.screenshot()
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity)
        .background(StationPalette.stageWell, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .allowsHitTesting(false)
        }
    }

    private func captureGrid(_ shown: [URL]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
            ForEach(shown, id: \.path) { file in
                ScreenCaptureCard(station: station, file: file)
            }
        }
    }

    private func filteredCaptures(_ files: [URL], filter: ScreenCaptureFilter) -> [URL] {
        switch filter {
        case .all:
            return files
        case .shots:
            return files.filter { RecentFileStyle.kind(for: $0) != "录屏" }
        case .recordings:
            return files.filter { RecentFileStyle.kind(for: $0) == "录屏" }
        }
    }
}

private struct ScreenCaptureCard: View {
    @ObservedObject var station: Station
    let file: URL
    @StationViewState private var hovered = false

    var body: some View {
        let name = file.lastPathComponent
        let recording = RecentFileStyle.kind(for: file) == "录屏"
        let copied = station.files.copiedRecentPath == file.path
        return VStack(alignment: .leading, spacing: 5) {
            ZStack {
                thumb(recording: recording)
                if recording {
                    VStack {
                        Spacer()
                        HStack {
                            HStack(spacing: 3) {
                                Image(systemName: "film")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(StationL10n.text("录屏"))
                                    .stationFont(size: 9, weight: .semibold)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            Spacer()
                        }
                    }
                    .padding(6)
                    .allowsHitTesting(false)
                }
                if hovered || copied {
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 4) {
                                thumbAction(
                                    symbol: copied ? "checkmark" : "doc.on.doc",
                                    help: copied ? "已复制" : "复制",
                                    label: copied ? StationL10n.format("已复制 {0}", name) : StationL10n.format("复制 {0}", name)) {
                                    station.files.copy(file)
                                }
                                thumbAction(
                                    symbol: "arrow.up.forward.square",
                                    help: "在 Finder 中显示",
                                    label: StationL10n.format("在 Finder 中显示 {0}", name)) {
                                    station.files.reveal(file)
                                }
                            }
                        }
                        Spacer()
                    }
                    .padding(5)
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hovered ? 0.22 : 0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onHover { inside in hovered = inside }
            .onTapGesture { station.files.open(file) }
            .onDrag { NSItemProvider(object: file as NSURL) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(name)
            .help(StationL10n.text(recording ? "播放录屏" : "打开预览"))

            HStack(spacing: 4) {
                Text(StationL10n.text(RecentFileStyle.kind(for: file)))
                    .stationFont(size: 11)
                    .foregroundStyle(StationPalette.secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(meta)
                    .stationFont(size: 11)
                    .foregroundStyle(StationPalette.secondaryInk.opacity(0.8))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }

    private func thumbAction(symbol: String, help: String, label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .help(StationL10n.text(help))
        .accessibilityLabel(label)
    }

    private func thumb(recording: Bool) -> some View {
        ZStack {
            StationPalette.stageWell
            if let image = station.files.recentThumbnails[file.path] {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
            } else {
                Image(systemName: recording ? "film" : "photo")
                    .font(.system(size: 15))
                    .foregroundStyle(StationPalette.secondaryInk)
            }
        }
    }

    private var meta: String {
        guard let date = station.files.recentModified[file.path] else { return file.deletingPathExtension().lastPathComponent }
        return RecentFileStyle.date.string(from: date)
    }
}
