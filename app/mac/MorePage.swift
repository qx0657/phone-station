import SwiftUI

struct MorePage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: StationSpace.md) {
                AppearanceSettings(appearance: station.appearance) { station.dialog = $0 }
                VStack(alignment: .leading, spacing: StationSpace.xs) {
                    StationRows.sectionTitle(StationL10n.text("这台 Mac"))
                    VStack(spacing: 0) {
                        StationRows.toggleRow(StationL10n.text("开机自启"), symbol: "desktopcomputer", subtitle: station.login.subtitle, isOn: loginBinding, enabled: true)
                        if station.login.needsApproval {
                            Button(StationL10n.text("打开系统设置")) { station.login.openSettings() }
                                .buttonStyle(.borderless)
                                .stationText(.caption)
                                .padding(.leading, StationMetrics.rowInsetLeading)
                                .padding(.bottom, StationSpace.xs)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        StationRows.groupDivider
                        StationRows.toggleRow(StationL10n.text("始终显示在 Dock"), symbol: "dock.rectangle",
                                              subtitle: StationL10n.text("关闭所有窗口后仍留在 Dock 和主菜单"),
                                              isOn: Binding(get: { station.alwaysShowInDock }, set: { station.alwaysShowInDock = $0 }),
                                              enabled: true)
                    }.elevatedGroup()
                }
                VStack(alignment: .leading, spacing: StationSpace.xs) {
                    StationRows.sectionTitle(StationL10n.text("手机上的手机工位"))
                    PhoneAppInstallControls(station: station).elevatedGroup()
                }
                DisclosureGroup(StationL10n.text("本机工具检查")) {
                    VStack(alignment: .leading, spacing: StationSpace.xs) {
                        ForEach(station.login.dependencyDetails, id: \.0) { item in
                            HStack(spacing: StationSpace.sm) {
                                Image(systemName: item.1 ? "checkmark.circle.fill" : "exclamationmark.circle")
                                    .font(.system(size: 14, weight: .regular))
                                    .frame(width: StationMetrics.rowIconWidth)
                                    .foregroundStyle(item.1 ? StationPalette.connected : StationPalette.caution)
                                    .accessibilityHidden(true)
                                Text(item.0).stationText(.body)
                                Spacer(minLength: StationSpace.xs)
                                Text(item.1 ? StationL10n.text("已找到") : StationL10n.text("未找到"))
                                    .stationText(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(StationL10n.text("会话提醒按项目说明安装一次。"))
                            .stationText(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, StationSpace.xs)
                }.stationText(.body)
                StationOperationFeedback(station: station)
                Button(StationL10n.text("退出手机工位")) { station.quit() }
                    .stationText(.body)
                    .buttonStyle(.borderless)
            }
            .stationPageContent()
        }
        .onAppear { station.login.refresh() }
    }

    private var loginBinding: Binding<Bool> {
        Binding(get: { station.login.opensAtLogin }, set: { station.login.setOpensAtLogin($0) })
    }
}

struct AboutPage: View {
    @ObservedObject var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: StationSpace.md) {
            VStack(alignment: .leading, spacing: StationSpace.md) {
                HStack(alignment: .center, spacing: StationSpace.sm) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: StationSpace.xxs) {
                        Text(StationL10n.text("手机工位"))
                            .stationText(.sectionTitle)
                        Text(StationL10n.format("版本 {0}", "\(StationRows.appVersion())"))
                            .stationText(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Text(StationL10n.text("从菜单栏连接这台手机，掉线后自动重连，配对、安装手机上的应用、打开 MCP，投屏、截取画面、录屏、保持亮屏，并运行保存的 adb 命令。"))
                    .stationText(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(StationL10n.text("打开项目说明")) { station.login.openGuide() }
                    .stationText(.body)
                    .buttonStyle(.bordered)
            }
            .stationPageContent()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
