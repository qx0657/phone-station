import SwiftUI

struct MorePage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 16) {
                AppearanceSettings(appearance: station.appearance) { station.dialog = $0 }
                VStack(alignment: .leading, spacing: 6) {
                    StationRows.sectionTitle(StationL10n.text("这台 Mac"))
                    VStack(spacing: 0) {
                        StationRows.toggleRow(StationL10n.text("开机自启"), symbol: "desktopcomputer", subtitle: station.login.subtitle, isOn: loginBinding, enabled: true)
                        if station.login.needsApproval {
                            Button(StationL10n.text("打开系统设置")) { station.login.openSettings() }.buttonStyle(.borderless)
                                .padding(.leading, 38).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        StationRows.groupDivider.padding(.leading, 38)
                        StationRows.toggleRow(StationL10n.text("始终显示在 Dock"), symbol: "dock.rectangle",
                                              subtitle: StationL10n.text("关闭所有窗口后仍留在 Dock 和主菜单"),
                                              isOn: Binding(get: { station.alwaysShowInDock }, set: { station.alwaysShowInDock = $0 }),
                                              enabled: true)
                    }.elevatedGroup()
                }
                VStack(alignment: .leading, spacing: 6) {
                    StationRows.sectionTitle(StationL10n.text("手机上的手机工位"))
                    PhoneAppInstallControls(station: station).elevatedGroup()
                }
                DisclosureGroup(StationL10n.text("本机工具检查")) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(station.login.dependencyDetails, id: \.0) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.1 ? "checkmark.circle.fill" : "exclamationmark.circle")
                                    .foregroundStyle(item.1 ? StationPalette.connected : StationPalette.caution).accessibilityHidden(true)
                                Text(item.0)
                                Spacer(minLength: 8)
                                Text(item.1 ? StationL10n.text("已找到") : StationL10n.text("未找到")).foregroundStyle(.secondary)
                            }.font(.subheadline)
                        }
                        Text(StationL10n.text("会话提醒按项目说明安装一次。"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 8)
                }.font(.subheadline)
                StationOperationFeedback(station: station)
                Button(StationL10n.text("退出手机工位")) { station.quit() }.buttonStyle(.borderless)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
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
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(StationL10n.text("手机工位"))
                            .font(.system(size: 16, weight: .semibold))
                        Text(StationL10n.format("版本 {0}", "\(StationRows.appVersion())"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Text(StationL10n.text("从菜单栏连接这台手机，掉线后自动重连，配对、安装手机上的应用、打开 MCP，投屏、截取画面、录屏，控制亮屏和闪光灯，并运行保存的 adb 命令。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(StationL10n.text("打开项目说明")) { station.login.openGuide() }
                    .buttonStyle(.bordered)
                Text(StationL10n.text("停止、撤销、权限、活动记录和安全相关操作不收费。买断和订阅的开关只改配置，现在没有拦截。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
