import SwiftUI

/// One layer of menu-bar controls. Deeper work opens the main window.
struct ControlCenter: View {
    @ObservedObject var station: Station
    @ObservedObject var quickCommands: QuickCommandPopover

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ControlTile(title: station.screen.isMirroring ? "关闭投屏" : "投屏", symbol: "display",
                            active: station.screen.isMirroring,
                            enabled: station.screen.isMirroring || station.canStartScreen,
                            help: station.link.serial == nil
                                ? (station.remoteScreenGate()?.reason ?? (station.remoteControls.screenPath == "projection" ? ScreenControlCopy.inputHint("projection") : nil))
                                : nil) {
                    station.screen.isMirroring ? station.screen.stopMirror() : station.screen.startMirror()
                }
                ControlTile(title: "截图", symbol: "camera", enabled: station.canScreenshot,
                            help: station.remoteCaptureGate()?.reason) { station.screenshot() }
                ControlTile(title: station.screen.isRecording ? "停止" : "录屏",
                            symbol: station.screen.isRecording ? "stop.circle.fill" : "video",
                            active: station.screen.isRecording,
                            enabled: (station.screen.isRecording && !station.screen.isStoppingRecording) || station.canStartScreen) {
                    station.screen.isRecording ? station.screen.stopRecording() : station.screen.startRecording()
                }
                ControlTile(title: station.remoteControls.findingPhone ? "停止" : "找手机",
                            symbol: station.remoteControls.findingPhone ? "bell.fill" : "bell",
                            active: station.remoteControls.findingPhone,
                            enabled: station.remoteControls.canFindPhone || station.remoteControls.findingPhone) {
                    station.remoteControls.setFindPhone(!station.remoteControls.findingPhone)
                }
                ControlTile(title: "亮屏", symbol: "sun.max", active: station.stayAwakeOn, enabled: station.canStayAwake) {
                    station.setStayAwake(!station.stayAwakeOn)
                }
                ControlTile(title: "Shell", symbol: "terminal", enabled: station.commands.canOpenShell,
                            help: station.commands.shellDetail, helpArgument: station.commands.shellTerminalName) {
                    station.commands.openDeviceShell()
                }
            }
            if let gate = station.remoteScreenGate() ?? station.remoteCaptureGate() {
                controlReason(gate)
            } else if station.link.serial == nil && station.remoteControls.screenPath == "projection" {
                Text(StationL10n.text(ScreenControlCopy.inputHint("projection")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            commandStrip
            OngoingTaskList(station: station, queue: station.transfers)
            if !station.files.recentFiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(StationL10n.text("最近")).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach(station.files.recentFiles.prefix(4), id: \.path) { file in
                            recentThumb(file)
                        }
                    }
                }
            }
            Text(StationL10n.text("拖文件到这里发送到手机"))
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                ControlTextButton(title: "打开手机工位") { station.showWorkspace(.overview) }
                Spacer(minLength: 12)
                ControlTextButton(title: "设置") { station.showSettings(.settingsGeneral) }
                ControlTextButton(title: "退出") { station.quit() }
            }
            if let text = station.feedbackText {
                StationRows.feedbackBanner(text, busy: station.feedback.activity != nil)
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(StationPalette.background)
        .stationFileDrop(station)
        .environment(\.locale, station.appearance.locale)
        .environment(\.stationTextFactor, station.appearance.textFactor)
        .onAppear { station.files.refresh() }
        .onDisappear { station.files.dismissPreview() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(StationL10n.text(station.workstationDeviceName)).stationFont(size: 17, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
                Text(station.workstationConnection.summary).stationFont(size: 12).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if station.workstationConnection.phase == .online, let battery = station.link.battery {
                DeskBattery(reading: battery)
                    .foregroundStyle(battery.percent < 20 && !battery.charging ? StationPalette.caution : Color.secondary)
            }
        }
    }

    private func controlReason(_ gate: ScreenControlCopy.Gate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(StationL10n.text(gate.reason))
                .font(.caption)
                .foregroundStyle(StationPalette.caution)
                .fixedSize(horizontal: false, vertical: true)
            if let action = gate.action {
                Button(StationL10n.text(action)) { station.applyScreenGate(gate) }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var commandStrip: some View {
        VStack(alignment: .leading, spacing: 2) {
            StationRows.groupDivider
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            ControlCenterCommandRow(title: StationL10n.text("快捷命令"), trailing: "chevron.right",
                                    active: quickCommands.isShown, busy: station.commands.runningCommandID != nil) {
                quickCommands.show(station: station)
            }
            .background { QuickCommandAnchor(menu: quickCommands).allowsHitTesting(false) }
            .onHover { inside in
                if inside { quickCommands.show(station: station) }
                else { quickCommands.scheduleDismissal() }
            }
            if let output = station.commands.commandOutput {
                quickOutput(output)
                    .padding(.top, 6)
            }
        }
    }

    private func quickOutput(_ output: CommandOutput) -> some View {
        let lines = output.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(output.name).font(.caption).lineLimit(1)
                Spacer(minLength: 8)
                Button(StationL10n.text("复制")) { station.commands.copyOutput() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            Text(lines.prefix(3).joined(separator: "\n"))
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if lines.count > 3 {
                Button(StationL10n.text("在窗口中查看")) { station.showWorkspace(.commands) }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func recentThumb(_ file: URL) -> some View {
        let image = station.files.recentThumbnails[file.path]
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: RecentFileStyle.kind(for: file) == "录屏" ? "film" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onDrag { NSItemProvider(object: file as NSURL) }
        .onTapGesture { station.showWorkspace(.screen) }
        .accessibilityLabel(file.lastPathComponent)
        .help(StationL10n.text("拖出文件，或打开屏幕图库"))
    }
}

private struct ControlCenterCommandRow: View {
    var title: String
    var trailing: String? = nil
    var active = false
    var busy = false
    var enabled = true
    var action: () -> Void
    @StationViewState private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .stationFont(size: 13, weight: .medium)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if busy {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                }
                if let trailing {
                    Image(systemName: trailing)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StationPalette.secondaryInk)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .focused($focused)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(active || (enabled && hovering) ? StationChrome.controlHoverAlpha : 0))
                .animation(.easeOut(duration: 0.12), value: active || (enabled && hovering))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
        .onHover { hovering = $0 }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }
}

private struct QuickCommandList: View {
    @ObservedObject var station: Station
    var onRun: (SavedAdbCommand) -> Void

    var body: some View {
        let maxHeight: CGFloat = 280
        let width = min(360, 208 * max(1, station.appearance.textFactor))
        ViewThatFits(in: .vertical) {
            rows.fixedSize(horizontal: false, vertical: true)
            ScrollView { rows }.frame(height: maxHeight)
        }
        .frame(width: width)
        .frame(maxHeight: maxHeight)
        .background(StationPalette.background)
        .environment(\.stationTextFactor, station.appearance.textFactor)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 2) {
            if station.commands.commands.isEmpty {
                Text(StationL10n.text("还没有保存的命令。"))
                    .stationFont(size: 13)
                    .foregroundStyle(StationPalette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            } else {
                ForEach(station.commands.commands) { command in
                    let reason = station.commands.disabledReason(for: command)
                    ControlCenterCommandRow(title: command.name, enabled: reason == nil) { onRun(command) }
                        .help(reason.map { StationL10n.text($0) } ?? command.arguments)
                }
            }
        }
        .padding(6)
    }
}

private struct ControlTextButton: View {
    var title: String
    var action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            Text(StationL10n.text(title))
                .stationFont(size: 13)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .focused($focused)
        .background {
            HoverWash(radius: 8, alpha: StationChrome.controlHoverAlpha, tracksOutsideKeyWindow: true)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }
}

private struct QuickCommandAnchor: NSViewRepresentable {
    var menu: QuickCommandPopover

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        menu.anchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

@MainActor
final class QuickCommandPopover: NSObject, ObservableObject, NSPopoverDelegate {
    @Published private(set) var isShown = false
    fileprivate weak var anchor: NSView?
    private let popover = NSPopover()
    private var dismissal: Task<Void, Never>?

    override init() {
        super.init()
        popover.animates = false
        popover.behavior = .applicationDefined
        popover.delegate = self
    }

    func show(station: Station) {
        dismissal?.cancel()
        guard !isShown, let anchor, anchor.window?.isVisible == true else { return }
        let list = QuickCommandList(station: station) { [weak self] command in
            self?.dismiss()
            station.commands.run(command)
        }
        .onHover { [weak self] inside in
            if inside { self?.dismissal?.cancel() }
            else { self?.scheduleDismissal() }
        }
        let host = NSHostingController(rootView: list)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
        isShown = popover.isShown
    }

    func scheduleDismissal() {
        dismissal?.cancel()
        guard isShown else { return }
        // Leave time to cross from the row to the submenu.
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            let pointer = NSEvent.mouseLocation
            if !self.contains(pointer), !self.anchorContains(pointer) { self.dismiss() }
        }
    }

    func contains(_ point: NSPoint) -> Bool {
        isShown && popover.contentViewController?.view.window?.frame.contains(point) == true
    }

    func anchorContains(_ point: NSPoint) -> Bool {
        guard let anchor, let window = anchor.window else { return false }
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil)).contains(point)
    }

    @discardableResult
    func dismiss() -> Bool {
        guard isShown else { return false }
        popover.performClose(nil)
        return true
    }

    func popoverDidClose(_ notification: Notification) {
        dismissal?.cancel()
        dismissal = nil
        isShown = false
    }
}

/// The same stop actions remain available while the user is on another page.
struct OngoingTaskList: View {
    @ObservedObject var station: Station
    @ObservedObject var queue: TransferQueue

    var includesRinging = false

    private var activeTransfers: [TransferQueue.Item] {
        queue.items.filter { $0.state == .queued || $0.state == .sending }
    }

    private var embeddedAway: Bool {
        station.screen.isMirroring && station.screen.presentation == .embedded && station.page != .screen
    }

    var body: some View {
        if station.screen.isRecording || station.microphone.status == .receiving || station.camera.state != .idle || !activeTransfers.isEmpty || (includesRinging && station.remoteControls.findingPhone) || embeddedAway {
            VStack(alignment: .leading, spacing: 6) {
                Text(StationL10n.text("正在进行")).font(.headline).accessibilityAddTraits(.isHeader)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        if embeddedAway {
                            HStack(spacing: 8) {
                                Image(systemName: "display").foregroundStyle(StationPalette.connected).frame(width: 18).accessibilityHidden(true)
                                Text(StationL10n.text("页内投屏正在运行")).lineLimit(1)
                                Spacer(minLength: 8)
                                Button(StationL10n.text("查看画面")) { station.showWorkspace(.screen) }.buttonStyle(.bordered)
                                Button(StationL10n.text("关闭投屏")) { station.screen.stopMirror() }.buttonStyle(.bordered)
                            }
                        }
                        if station.screen.isRecording {
                            labeledRow(station.screen.isStoppingRecording ? "保存中…" : "录屏",
                                       symbol: "record.circle", detail: recordingDuration) {
                                station.screen.stopRecording()
                            }
                            .disabled(station.screen.isStoppingRecording)
                        }
                        if station.microphone.status == .receiving {
                            labeledRow("麦克风正在使用", symbol: "mic.fill") { station.microphone.stop() }
                        }
                        if station.camera.state != .idle {
                            labeledRow("摄像头正在使用", symbol: "web.camera.fill") { station.camera.stop() }
                                .disabled(station.camera.state == .stopping)
                        }
                        if includesRinging && station.remoteControls.findingPhone {
                            labeledRow("正在响铃", symbol: "bell.fill") { station.remoteControls.setFindPhone(false) }
                        }
                        ForEach(activeTransfers) { item in
                            namedRow(item.displayName, symbol: "arrow.up.doc") { queue.cancel(item.id) }
                        }
                    }
                }
            }
        }
    }

    private var recordingDuration: String {
        guard let start = station.screen.recordingStarted else { return "" }
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func labeledRow(_ title: String, symbol: String, detail: String? = nil, stop: @escaping () -> Void) -> some View {
        row(StationL10n.text(title), symbol: symbol, detail: detail, stop: stop)
    }

    private func namedRow(_ name: String, symbol: String, stop: @escaping () -> Void) -> some View {
        row(name, symbol: symbol, stop: stop)
    }

    private func row(_ title: String, symbol: String, detail: String? = nil, stop: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(StationPalette.connected).frame(width: 18).accessibilityHidden(true)
            Text(title).lineLimit(1).truncationMode(.middle)
            if let detail, !detail.isEmpty {
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(StationL10n.text("停止"), action: stop).buttonStyle(.bordered)
        }
    }
}
