import SwiftUI

struct ConnectionPage: View {
    @ObservedObject var station: Station
    @StationViewState private var showsPairing = false
    @StationViewState private var showsDiagnostics = false

    var body: some View {
        StationPageScroll(maxHeight: 640) {
            VStack(alignment: .leading, spacing: 0) {
                StationBackHeader(station: station, title: StationL10n.text("连接"), settings: true)
                VStack(alignment: .leading, spacing: StationSpace.md) {
                    VStack(alignment: .leading, spacing: StationSpace.xs) {
                        StationRows.sectionTitle(StationL10n.text("本地连接"))
                        VStack(alignment: .leading, spacing: 0) {
                            let adbOnline = station.link.serial != nil
                            let usb = adbOnline && station.link.transport == "USB 连接"
                            let lanFact = station.mcp.lanFact(adbOnline: adbOnline, usb: usb)
                            StationRows.connectionRow(station.link.transport == "USB 连接" ? "USB" : StationL10n.text("无线调试"),
                                symbol: station.link.transport == "USB 连接" ? "cable.connector" : "wifi",
                                status: station.link.adbStatusLabel, online: adbOnline,
                                checking: !adbOnline && (!station.isPhonePaused || station.link.isManualConnecting) && (station.link.isChecking || station.link.isReconnecting))
                            VStack(alignment: .leading, spacing: StationSpace.sm) {
                                if station.link.isUnverified {
                                    Text(StationL10n.text(station.link.deviceDetail))
                                        .stationText(.caption)
                                        .foregroundStyle(StationPalette.caution)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if station.link.needsWirelessPairing {
                                    pairingPrompt
                                }
                                if station.link.serial == nil {
                                    let connecting = station.isPhonePaused ? station.link.isManualConnecting : station.link.isReconnecting
                                    Button(connecting ? StationL10n.text("正在连接…") : StationL10n.text("连接本地手机")) { station.link.connect() }
                                        .stationText(.body)
                                        .buttonStyle(.borderedProminent)
                                        .disabled(station.feedback.activity != nil || station.link.isChecking || connecting)
                                } else if station.link.transport == "无线连接" {
                                    Button(StationL10n.text("断开无线连接")) { station.link.disconnect() }
                                        .stationText(.body)
                                        .buttonStyle(.bordered).disabled(station.feedback.activity != nil)
                                }
                                DisclosureGroup(StationL10n.text("配对与连接说明"), isExpanded: $showsPairing) {
                                    VStack(alignment: .leading, spacing: StationSpace.xs) {
                                        Text(StationL10n.text("已配对的无线调试或 USB 可直接连接。无线断开成功后，本次运行暂停自动重连；再次连接即可恢复。"))
                                            .stationText(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                        Text(StationL10n.text("也可以用配对码。手机打开「无线调试 → 使用配对码配对」，停在该页面后填入 6 位码。地址会自动查找。"))
                                            .stationText(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                        TextField(StationL10n.text("6 位配对码"), text: Binding(get: { station.setup.pairCode }, set: { station.setup.pairCode = $0 }))
                                            .stationText(.body)
                                            .textFieldStyle(.roundedBorder).accessibilityLabel(StationL10n.text("6 位配对码"))
                                        Button(StationL10n.text("使用配对码配对")) { station.setup.pair() }
                                            .stationText(.body)
                                            .buttonStyle(.bordered).disabled(station.feedback.activity != nil)
                                    }.padding(.top, StationSpace.xs)
                                }.stationText(.body)
                            }.padding(.horizontal, StationSpace.sm).padding(.bottom, StationSpace.sm)
                            StationRows.groupDivider
                            StationRows.toggleRow("允许局域网连接", symbol: "wifi",
                                subtitle: "已配对的手机可以直接把文件送到这台电脑。无线调试断开时，命令也走这里。",
                                isOn: Binding(get: { station.mcp.lanEnabled }, set: { station.mcp.setLan($0) }),
                                enabled: station.feedback.activity == nil && !station.mcp.lanBusy)
                            if !lanFact.isEmpty {
                                Text(StationL10n.text(lanFact))
                                    .stationText(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.leading, StationMetrics.rowInsetLeading)
                                    .padding(.trailing, StationSpace.sm)
                                    .padding(.bottom, StationSpace.sm)
                            }
                        }.elevatedGroup()
                    }
                    VStack(alignment: .leading, spacing: StationSpace.xs) {
                        StationRows.sectionTitle(StationL10n.text("远程连接"))
                        VStack(spacing: 0) {
                            StationRows.navigationRow(StationL10n.text("远程接入"), symbol: "network",
                                detail: !station.mcp.remoteOnline && station.isPhonePaused ? StationL10n.text("已暂停") : station.mcp.remoteStatusLabel) {
                                station.showSettings(.remoteRelay)
                            }
                            StationRows.groupDivider
                            StationRows.navigationRow(StationL10n.text("工位配对"), symbol: "person.2", detail: StationL10n.text("检查邀请码格式")) {
                                station.showSettings(.stationPair)
                            }
                        }.elevatedGroup()
                    }
                    StationOperationFeedback(station: station)
                    DisclosureGroup(StationL10n.text("连接检查"), isExpanded: $showsDiagnostics) {
                        VStack(spacing: 0) {
                            StationRows.connectionRow(StationL10n.text("当前通道"), symbol: "point.3.connected.trianglepath.dotted",
                                status: StationL10n.text(station.mcp.diagnosticRoute(usb: station.link.serial != nil && station.link.transport == "USB 连接")),
                                online: station.mcp.listening)
                            StationRows.groupDivider
                            StationRows.connectionRow(StationL10n.text("本地 MCP"), symbol: "cable.connector",
                                status: station.mcp.localOnline ? StationL10n.text("可用") : StationL10n.text("未连通"), online: station.mcp.localOnline)
                            StationRows.groupDivider
                            StationRows.connectionRow(StationL10n.text("远程 MCP"), symbol: "network",
                                status: !station.mcp.remoteOnline && station.isPhonePaused ? StationL10n.text("已暂停") : station.mcp.remoteStatusLabel,
                                online: station.mcp.remoteOnline, checking: !station.isPhonePaused && station.mcp.remoteChecking)
                            StationRows.groupDivider
                            StationRows.navigationRow(StationL10n.text("AI 接入"), symbol: "point.3.connected.trianglepath.dotted",
                                detail: station.mcpPresentation.summary, needsAttention: station.mcpPresentation.needsAttention) {
                                station.showAI()
                            }
                            StationRows.groupDivider
                            StationRows.navigationRow(StationL10n.text("手机权限与状态"), symbol: "checkmark.shield") { station.openFeatures() }
                        }.elevatedGroup().padding(.top, StationSpace.xs)
                    }.stationText(.body)
                }.stationPageContent()
            }
        }
        .onAppear { refreshPairing() }
        .onDisappear { station.pairing.stop() }
        .onChange(of: station.panelVisible) { refreshPairing() }
        .onChange(of: station.settingsOpen) { refreshPairing() }
        .onChange(of: station.link.needsWirelessPairing) { refreshPairing() }
    }

    private func refreshPairing() {
        guard station.surfaceVisible, station.link.needsWirelessPairing else {
            if !station.link.needsWirelessPairing, case .waiting = station.pairing.phase {
                station.pairing.stop()
            }
            return
        }
        station.pairing.startIfIdle()
    }

    private var pairingPrompt: some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            Text(StationL10n.text("扫描二维码配对"))
                .stationText(.bodyMedium)
            Text(StationL10n.text("手机打开「开发者选项 → 无线调试 → 使用二维码配对设备」，扫描下面的二维码。页面上的地址不用填写。"))
                .stationText(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let image = station.pairing.image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 168, height: 168)
                    .padding(StationSpace.xs)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous))
                    .accessibilityLabel(StationL10n.text("无线调试配对二维码"))
            }
            if case .failed(let message) = station.pairing.phase {
                Text(StationL10n.text(message))
                    .stationText(.caption).foregroundStyle(StationPalette.caution).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(StationL10n.text("正在等待手机扫描…"))
                    .stationText(.caption).foregroundStyle(.secondary)
            }
            Button(StationL10n.text("重新生成二维码")) { station.pairing.start() }
                .stationText(.body)
                .buttonStyle(.bordered)
                .disabled(station.feedback.activity != nil)
        }
    }
}
