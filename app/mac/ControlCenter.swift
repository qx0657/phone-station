import SwiftUI

/// One layer of menu-bar controls. Deeper work opens the main window.
struct ControlCenter: View {
    @ObservedObject var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ControlTile(title: station.screen.isMirroring ? "关闭投屏" : "投屏", symbol: "display",
                            active: station.screen.isMirroring,
                            enabled: station.screen.isMirroring || station.canStartScreen) {
                    station.screen.isMirroring ? station.screen.stopMirror() : station.screen.startMirror()
                }
                ControlTile(title: "截图", symbol: "camera", enabled: station.canScreenshot) { station.screenshot() }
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
                ControlTile(title: "手电", symbol: station.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                            active: station.torchOn, enabled: station.canTorch || station.torch.torchBeat) {
                    station.setTorch(!station.torchOn)
                }
                ControlTile(title: "麦克风", symbol: station.microphone.status == .receiving ? "mic.fill" : "mic",
                            active: station.microphone.status == .receiving) {
                    station.showWorkspace(.peripherals)
                }
                ControlTile(title: "摄像头", symbol: "web.camera") {
                    station.showPeripheralsCamera()
                }
                .help(StationL10n.text("打开外设里的摄像头。菜单栏不拍摄。"))
            }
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
            HStack {
                Button(StationL10n.text("打开手机工位")) { station.showWorkspace(.overview) }.buttonStyle(.borderless)
                Spacer()
                Button(StationL10n.text("设置")) { station.showSettings(.settingsGeneral) }.buttonStyle(.borderless)
                Button(StationL10n.text("退出")) { station.quit() }.buttonStyle(.borderless)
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

/// Menu-bar ongoing rows stay limited to recording, microphone capture, and transfers.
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
        if station.screen.isRecording || station.microphone.status == .receiving || !activeTransfers.isEmpty || (includesRinging && station.remoteControls.findingPhone) || embeddedAway {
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
                        if includesRinging && station.remoteControls.findingPhone {
                            labeledRow("正在响铃", symbol: "bell.fill") { station.remoteControls.setFindPhone(false) }
                        }
                        ForEach(activeTransfers) { item in
                            namedRow(item.name, symbol: "arrow.up.doc") { queue.cancel(item.id) }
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
