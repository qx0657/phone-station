import SwiftUI

struct OverviewPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: StationSpace.xl) {
                VStack(spacing: 0) {
                    DeviceOverview(station: station)
                    ScreenActionRow(station: station, includesFiles: true)
                        .padding(StationSpace.xs)
                        .background(StationPalette.tile)
                }
                .clipShape(RoundedRectangle(cornerRadius: StationRadius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: StationRadius.lg, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09))
                        .allowsHitTesting(false)
                }
                StationOperationFeedback(station: station)
                if station.remoteControls.pendingCapture != nil {
                    HStack(spacing: StationSpace.xs) {
                        Button(StationL10n.text(station.remoteControls.captureRecoveryTitle)) { station.remoteControls.recoverCapture() }
                        Button(StationL10n.text("放弃并清理")) { station.remoteControls.discardCapture() }
                    }
                    .disabled(!station.remoteControls.canRecoverCapture)
                }
                OngoingTaskList(station: station, queue: station.transfers, includesRinging: true)
                attention
                if !station.files.recentFiles.isEmpty {
                    Button { station.showWorkspace(.screen) } label: {
                        Label(StationL10n.format("{0} 个最近的截图或录屏", "\(station.files.recentFiles.count)"),
                              systemImage: "photo.on.rectangle")
                            .stationText(.body)
                    }
                    .buttonStyle(.link)
                }
            }
            .stationPageContent(top: 36, bottom: StationSpace.xl)
        }
    }

    @ViewBuilder private var attention: some View {
        let issues = station.health.issues
        if !station.isPhonePaused && (!issues.isEmpty || station.health.failure != nil) {
            VStack(alignment: .leading, spacing: StationSpace.xs) {
                HStack(alignment: .firstTextBaseline, spacing: StationSpace.xs) {
                    Text(StationL10n.text("需要处理"))
                        .stationText(.sectionTitle)
                        .accessibilityAddTraits(.isHeader)
                    if !issues.isEmpty {
                        Text(issues.count.formatted())
                            .stationText(.label)
                            .foregroundStyle(StationPalette.secondaryInk)
                            .monospacedDigit()
                    }
                }
                ForEach(issues) { issue in
                    Button { station.openIssue(issue) } label: {
                        HStack(spacing: StationSpace.sm) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 14, weight: .regular))
                                .frame(width: StationMetrics.rowIconWidth)
                                .foregroundStyle(StationPalette.caution)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: StationSpace.xxs) {
                                Text(StationL10n.text(issue.title))
                                    .stationText(.bodyMedium)
                                Text(StationL10n.text(issue.detail))
                                    .stationText(.caption)
                                    .foregroundStyle(StationPalette.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: StationSpace.xs)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(StationPalette.secondaryInk)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, StationSpace.sm)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFadeStyle())
                    .background(StationPalette.caution.opacity(0.07), in: RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous))
                    .background { HoverWash(radius: StationRadius.sm) }
                }
                if let failure = station.health.failure {
                    StationRows.navigationRow(failure, symbol: "exclamationmark.circle", needsAttention: true) {
                        station.showSettings(.connection)
                    }
                }
            }
        }
    }
}

private struct DeviceOverview: View {
    @ObservedObject var station: Station
    @Environment(\.stationTextFactor) private var textFactor

    var body: some View {
        let connection = station.workstationConnection
        HStack(spacing: StationSpace.lg) {
            VStack(alignment: .leading, spacing: StationSpace.xs) {
                DeskDeviceMenu(station: station)
                Text(detail(connection))
                    .stationText(.body)
                    .foregroundStyle(StationPalette.deviceInk.opacity(0.83))
                    .fixedSize(horizontal: false, vertical: true)
                deviceActions(connection)
                    .padding(.top, StationSpace.xxs)
            }
            Spacer(minLength: 0)
            if textFactor <= 1.25 {
                DeviceConnectionDiagram(phase: connection.phase)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(StationPalette.deviceInk)
        .padding(.horizontal, StationSpace.xl)
        .padding(.vertical, StationSpace.lg)
        .background(StationPalette.deviceSurface)
    }

    @ViewBuilder private func deviceActions(_ connection: WorkstationConnection) -> some View {
        let buttons = HStack(spacing: StationSpace.xs) {
            Button {
                if connection.phase == .paused { station.openFeatures() }
                else { station.showSettings(.connection) }
            } label: {
                HStack(spacing: StationSpace.xxs) {
                    Text(StationL10n.text(connection.phase == .paused ? "查看恢复方法" : "连接设置"))
                        .stationText(.label)
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, 6)
                .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous))
            }
            .buttonStyle(.plain)
            findPhoneButton
        }
        if textFactor > 1.25 {
            VStack(alignment: .leading, spacing: StationSpace.xs) {
                buttons
                if connection.phase == .online, let battery = station.link.battery {
                    DeskBattery(reading: battery)
                }
            }
        } else {
            HStack(spacing: StationSpace.sm) {
                buttons
                if connection.phase == .online, let battery = station.link.battery {
                    DeskBattery(reading: battery)
                }
            }
        }
    }

    private var findPhoneButton: some View {
        let ringing = station.remoteControls.findingPhone
        let enabled = station.remoteControls.canFindPhone || ringing
        return Button {
            station.remoteControls.setFindPhone(!ringing)
        } label: {
            HStack(spacing: StationSpace.xxs) {
                Image(systemName: ringing ? "bell.fill" : "bell.badge")
                    .font(.system(size: 11, weight: .medium))
                    .accessibilityHidden(true)
                Text(StationL10n.text(ringing ? "停止响铃" : "找手机"))
                    .stationText(.label)
            }
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, 6)
            .background(ringing ? StationPalette.caution.opacity(0.32) : .white.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help(StationL10n.text(station.remoteControls.findPhoneReason ?? "静音也响，临时最大音量，最多 30 秒"))
        .accessibilityLabel(StationL10n.text(ringing ? "停止响铃" : "响铃找手机"))
    }

    private func detail(_ connection: WorkstationConnection) -> String {
        switch connection.phase {
        case .online: return connection.summary
        case .paused: return StationL10n.text("在手机首页恢复使用后会自动重新连接。")
        case .checking: return connection.routes.isEmpty ? StationL10n.text("正在检查可用的连接方式。") : connection.summary
        case .offline:
            if station.link.isUnverified { return StationL10n.text(station.link.deviceDetail) }
            if station.link.needsWirelessPairing { return StationL10n.text("这台电脑尚未配对。打开连接设置，用手机扫描二维码。") }
            if !connection.routes.isEmpty { return connection.summary }
            return StationL10n.text("打开连接设置，选择接入方式或配对手机。")
        }
    }
}

/// The connector is continuous only while at least one route is confirmed.
private struct DeviceConnectionDiagram: View {
    let phase: WorkstationConnection.Phase

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "laptopcomputer").font(.system(size: 34, weight: .light))
            HStack(spacing: 4) {
                wire
                Image(systemName: phase == .online ? "arrow.left.arrow.right" : phase == .paused ? "pause.fill" : phase == .checking ? "ellipsis" : "xmark")
                    .font(.system(size: 12, weight: .medium))
                wire
            }
            Image(systemName: "iphone").font(.system(size: 33, weight: .light))
        }
        .foregroundStyle(StationPalette.deviceInk.opacity(phase == .online ? 0.90 : 0.62))
        .padding(.horizontal, 7)
    }

    private var wire: some View {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 22, y: 0))
        }
        .stroke(style: StrokeStyle(lineWidth: 1, dash: phase == .online ? [] : [2, 3]))
        .frame(width: 22, height: 1)
    }
}

struct DeskBattery: View {
    let reading: BatteryReport.Reading
    var body: some View {
        let level = min(100, max(0, ((reading.percent + 12) / 25) * 25))
        Label {
            Text(reading.percent.formatted() + "%").monospacedDigit()
        } icon: {
            Image(systemName: reading.charging ? "battery.100.bolt" : "battery.\(level)percent")
        }
        .stationText(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.charging
            ? StationL10n.format("电量 {0}%，充电中", "\(reading.percent)")
            : StationL10n.format("电量 {0}%", "\(reading.percent)"))
    }
}

struct TransferList: View {
    @ObservedObject var queue: TransferQueue

    var body: some View {
        if !queue.items.isEmpty {
            VStack(alignment: .leading, spacing: StationSpace.xs) {
                Text(StationL10n.text("传到手机"))
                    .stationText(.label)
                    .foregroundStyle(.secondary)
                ForEach(queue.items) { item in
                    HStack(spacing: StationSpace.xs) {
                        VStack(alignment: .leading, spacing: StationSpace.xxs) {
                            Text(item.displayName)
                                .stationText(.body)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(detail(item))
                                .stationText(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: StationSpace.xs)
                        action(item)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func detail(_ item: TransferQueue.Item) -> String {
        let progress = "\(TransferBytes.text(item.sent)) / \(TransferBytes.text(item.total))"
        let state = StationL10n.text(label(item.state))
        guard item.state == .sending, let started = item.started, item.sent > 0 else {
            return "\(state) · \(progress)"
        }
        let seconds = max(Date().timeIntervalSince(started), 0.1)
        let perSecond = Double(item.sent) / seconds
        return "\(state) · \(progress) · \(TransferBytes.text(Int64(perSecond)))/s"
    }

    private func label(_ state: TransferQueue.State) -> String {
        switch state {
        case .queued: return "排队"
        case .sending: return "正在传送"
        case .done: return "已送到手机"
        case .failed: return "没送上"
        case .cancelled: return "已取消"
        }
    }

    @ViewBuilder private func action(_ item: TransferQueue.Item) -> some View {
        switch item.state {
        case .queued, .sending:
            Button(StationL10n.text("取消")) { queue.cancel(item.id) }.buttonStyle(.bordered)
        case .failed:
            Button(StationL10n.text("重试")) { queue.retry(item.id) }.buttonStyle(.bordered)
        case .done, .cancelled:
            EmptyView()
        }
    }
}

enum TransferBytes {
    static func text(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.0f KB", Double(bytes) / 1024) }
        if bytes < 1024 * 1024 * 1024 { return String(format: "%.1f MB", Double(bytes) / 1024 / 1024) }
        return String(format: "%.1f GB", Double(bytes) / 1024 / 1024 / 1024)
    }
}

struct RelayPage: View {
    @ObservedObject var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: StationSpace.sm) {
            Picker(StationL10n.text("接力"), selection: $station.relayTab) {
                Text(StationL10n.text("剪贴板")).tag(RelayTab.clipboard)
                Text(StationL10n.text("通知")).tag(RelayTab.notifications)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, StationSpace.pageHorizontal)
            .padding(.top, StationSpace.xxs)
            if station.relayTab == .clipboard {
                ClipboardPage(station: station, clipboard: station.clipboard)
            } else {
                NotificationPage(station: station, notifications: station.notifications)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// What the peripherals page may offer. Local adb keeps the existing controls.
/// A remote link with no local serial is an explanation, not a form.
struct PeripheralPageOffer: Equatable {
    struct Microphone: Equatable {
        var showsModes = false
        var showsActions = true
        var hidesConnectionSettings = false
        /// Nil keeps the session subtitle, including pause and an active capture.
        var status: String?
        var detail = ""
        var iconSecondary = false
    }

    struct Camera: Equatable {
        var showsLens = true
        var showsInfo = true
        var showsActions = true
        var status: String?
        var detail = ""
        var iconSecondary = false
    }

    var microphone = Microphone()
    var camera = Camera()

    static let remoteStatus = "远程时不可用"
    static let localOnly = "只在这台 Mac 本地连接手机时可用。"
    static let localOnlyCamera = "只在这台 Mac 本地连接手机时可用。接上后可以通过 OBS 用于会议。"

    @MainActor static func current(_ station: Station) -> PeripheralPageOffer {
        make(serial: station.link.serial, localOnline: station.mcp.localOnline, remoteOnline: station.mcp.remoteOnline,
             paused: station.isPhonePaused, microphoneReceiving: station.microphone.status == .receiving,
             driverReady: station.microphone.driverReady, cameraIdle: station.camera.state == .idle)
    }

    static func make(serial: String?, localOnline: Bool, remoteOnline: Bool, paused: Bool,
                     microphoneReceiving: Bool, driverReady: Bool, cameraIdle: Bool) -> PeripheralPageOffer {
        let attached = serial?.isEmpty == false
        let remoteOnly = !attached && !localOnline && remoteOnline
        var offer = PeripheralPageOffer()
        let keepMicrophone = paused || microphoneReceiving || attached
        if keepMicrophone {
            offer.microphone.showsModes = driverReady
            offer.microphone.showsActions = true
        } else if remoteOnly {
            offer.microphone = Microphone(showsModes: false, showsActions: false, hidesConnectionSettings: true,
                                          status: remoteStatus, detail: localOnly, iconSecondary: true)
        } else {
            offer.microphone.showsModes = false
            offer.microphone.showsActions = true
            offer.microphone.hidesConnectionSettings = true
        }
        let keepCamera = paused || !cameraIdle || attached
        if keepCamera {
            offer.camera.showsLens = true
            offer.camera.showsInfo = true
            offer.camera.showsActions = true
        } else if remoteOnly {
            offer.camera = Camera(showsLens: false, showsInfo: false, showsActions: false,
                                  status: remoteStatus, detail: localOnlyCamera, iconSecondary: true)
        } else {
            offer.camera.showsLens = false
            offer.camera.showsInfo = false
            offer.camera.showsActions = false
        }
        return offer
    }
}

struct PeripheralsPage: View {
    @ObservedObject var station: Station
    @FocusState private var focusedCapture: MicrophoneCaptureMode?

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: StationSpace.md) {
                VStack(spacing: 0) {
                    microphone
                    StationRows.groupDivider
                    CameraDevices(station: station, model: station.activity)
                }
                .elevatedGroup()
                StationOperationFeedback(station: station)
            }
            .stationPageContent()
        }
    }

    private var microphone: some View {
        let microphone = station.microphone
        let offer = PeripheralPageOffer.current(station).microphone
        let blocked: Bool = {
            switch microphone.status {
            case .updateDriver, .issue: return true
            default: return false
            }
        }()
        let symbol = offer.iconSecondary ? Color.secondary
            : (microphone.status == .receiving ? StationPalette.connected : blocked ? StationPalette.caution : Color.primary)
        return VStack(alignment: .leading, spacing: StationSpace.xs) {
            HStack(spacing: StationSpace.sm) {
                Image(systemName: microphone.status == .receiving ? "mic.fill" : "mic")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(symbol)
                    .frame(width: StationMetrics.rowIconWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    let status = offer.status ?? microphone.subtitle
                    Text(StationL10n.text("手机工位麦克风"))
                        .stationText(.body)
                        .background(PeripheralControlMark(name: "手机工位麦克风"))
                    Text(StationL10n.text(status))
                        .stationText(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(PeripheralControlMark(name: status))
                    if !offer.detail.isEmpty {
                        Text(StationL10n.text(offer.detail))
                            .stationText(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(PeripheralControlMark(name: offer.detail))
                    }
                }
                Spacer(minLength: StationSpace.xs)
                if offer.showsActions { microphoneAction(hideConnectionSettings: offer.hidesConnectionSettings) }
            }
            if offer.showsModes {
                captureChoices
            }
        }
        .padding(.horizontal, StationSpace.sm)
        .padding(.vertical, 10)
    }

    /// A property of this microphone, not a page switch. Radios stay in the title column.
    private var captureChoices: some View {
        VStack(alignment: .leading, spacing: StationSpace.xxs) {
            Text(StationL10n.text("收音内容"))
                .stationText(.label)
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            ForEach(MicrophoneCaptureMode.allCases, id: \.self) { mode in
                captureChoice(mode)
            }
        }
        .padding(.leading, StationMetrics.rowSubtitleLeading - 6)
        .background(PeripheralControlMark(name: "收音内容"))
        .background(PeripheralControlMark(name: "原样收音"))
        .background(PeripheralControlMark(name: "抑制外放"))
        .accessibilityRepresentation {
            Picker(StationL10n.text("收音内容"), selection: Binding(
                get: { station.microphone.mode },
                set: { station.microphone.setMode($0) }
            )) {
                ForEach(MicrophoneCaptureMode.allCases, id: \.self) { mode in
                    Text(StationL10n.text(mode.title) + "，" + StationL10n.text(mode.detail)).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
        }
    }

    private func captureChoice(_ mode: MicrophoneCaptureMode) -> some View {
        let selected = station.microphone.mode == mode
        return Button {
            station.microphone.setMode(mode)
        } label: {
            HStack(alignment: .top, spacing: StationSpace.xs) {
                Image(systemName: selected ? "circle.inset.filled" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    Text(StationL10n.text(mode.title))
                        .stationText(.body)
                    Text(StationL10n.text(mode.detail))
                        .stationText(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .focused($focusedCapture, equals: mode)
        .background { HoverWash(radius: StationRadius.sm) }
        .overlay {
            RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                .strokeBorder(focusedCapture == mode ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private func microphoneAction(hideConnectionSettings: Bool) -> some View {
        switch station.microphone.status {
        case .install, .updateDriver:
            Button(StationL10n.text("安装音频组件")) { station.microphone.openInstaller() }.buttonStyle(.bordered)
        case .waiting:
            Button(StationL10n.text("声音输入设置")) { station.microphone.openSoundInput() }.buttonStyle(.bordered)
        case .issue(.disabled):
            Button(StationL10n.text("打开手机功能管理")) { station.openMicrophoneSettingsOnPhone() }
                .buttonStyle(.bordered).disabled(station.feedback.activity != nil)
        case .issue(.paused):
            Button(StationL10n.text("查看恢复方法")) { station.openFeatures() }
                .buttonStyle(.bordered)
                .background(PeripheralControlMark(name: "查看恢复方法"))
        case .issue(.wireless) where hideConnectionSettings:
            EmptyView()
        case .issue(.wireless):
            Button(StationL10n.text("连接设置")) { station.showSettings(.connection) }
                .buttonStyle(.bordered)
                .background(PeripheralControlMark(name: "连接设置"))
        case .issue(.selectPhone) where station.link.phones.count > 1:
            Menu(StationL10n.text("选择手机")) {
                ForEach(station.link.phones, id: \.serial) { seat in
                    Button(StationL10n.text(seat.transport) + " · " + seat.identity) { station.link.selectPhone(seat.serial) }
                }
            }
        case .issue(.updatePhone):
            Button(StationL10n.text("查看更新")) { station.showSettings(.settingsGeneral) }.buttonStyle(.bordered)
        case .issue(.unavailable), .issue(.muted), .issue(.inUse), .issue(.otherPhone):
            Button(StationL10n.text("重试")) { station.microphone.retryNow() }.buttonStyle(.bordered)
        case .receiving:
            Button(StationL10n.text("停止")) { station.microphone.stop() }.buttonStyle(.bordered)
        default:
            EmptyView()
        }
    }
}

struct DiscoverPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: StationSpace.md) {
                Text(StationL10n.text("一些不常使用但有趣的工位玩法。"))
                    .stationText(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    StationRows.toggleRow(
                        StationL10n.text("灯光跟随声音"),
                        symbol: "waveform",
                        subtitle: StationL10n.text("跟随 Mac 播放的声音，需要本地连接"),
                        isOn: Binding(get: { station.torch.torchBeat }, set: { station.torch.setTorchBeat($0) }),
                        enabled: (station.link.serial != nil && station.canTorch) || station.torch.torchBeat)
                }
                .elevatedGroup()
                if station.torch.beatNeedsAudioPermission {
                    Button(StationL10n.text("打开「系统录音」")) { station.torch.openAudioCaptureSettings() }
                        .buttonStyle(.bordered)
                }
                StationOperationFeedback(station: station)
            }
            .stationPageContent()
        }
    }
}

/// Carries a peripherals control name into AppKit. SwiftUI draws titles itself, so the page test reads this mark.
final class PeripheralControlMarkView: NSView {
    var name = ""
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct PeripheralControlMark: NSViewRepresentable {
    var name: String
    func makeNSView(context: Context) -> PeripheralControlMarkView { PeripheralControlMarkView(frame: .zero) }
    func updateNSView(_ view: PeripheralControlMarkView, context: Context) { view.name = name }
}
