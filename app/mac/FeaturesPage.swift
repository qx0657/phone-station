import SwiftUI

struct FeaturesPage: View {
    @ObservedObject var station: Station
    private var groups: [PhoneFeatureGroup] { station.featureGroup.map { [$0] } ?? PhoneFeatureGroup.allCases }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StationBackHeader(station: station, title: station.featureGroup.map { StationL10n.text($0.title) } ?? StationL10n.text("手机能力与授权"), settings: true)
            StationPageScroll(maxHeight: 560) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(station.isPhonePaused ? StationL10n.text("手机工位已暂停") : station.phoneFeatures != nil ? StationL10n.text("手机工位已开启") : StationL10n.text("手机功能状态尚未确认"))
                        .font(.subheadline)
                        .foregroundStyle(station.isPhonePaused ? StationPalette.caution : Color.secondary)
                    Text(station.isPhonePaused
                         ? StationL10n.text("在手机首页点「恢复使用」。功能选择与配对会保留，暂停期间可调整选择。")
                         : StationL10n.text("在手机「设置 → 功能管理」中选择功能。服务可用后，仍需对应功能与权限就绪。"))
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let state = station.phoneFeatures {
                        ForEach(groups, id: \.self) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                if station.featureGroup == nil { StationRows.sectionTitle(group.title) }
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(group.keys, id: \.self) { key in
                                        if key != group.keys.first { StationRows.groupDivider }
                                        featureRow(key, state: state)
                                    }
                                }.elevatedGroup()
                            }
                        }
                    }
                    if let group = station.featureGroup {
                        Button(StationL10n.text("显示全部能力")) { station.showAllFeatures() }.buttonStyle(.borderless)
                        if group == .commands {
                            StationRows.navigationRow(StationL10n.text("命令与终端"), symbol: "terminal", detail: StationL10n.text("运行已保存命令，打开交互终端")) { station.showWorkspace(.commands) }.elevatedGroup()
                            PhoneAppInstallControls(station: station).elevatedGroup()
                        }
                        if group == .screen {
                            Button(StationL10n.text("打开屏幕")) { station.showWorkspace(.screen) }.buttonStyle(.bordered)
                        }
                        if group != .commands, let blocker = station.remoteBlocker(remoteFeatures(group)) {
                            RemotePermissionHint(station: station, blocker: blocker)
                        }
                    }
                    if station.link.serial != nil {
                        Button(StationL10n.text("打开手机功能管理")) { station.setup.openFeatures(serial: station.link.serial) }
                            .buttonStyle(.bordered).disabled(station.feedback.activity != nil)
                    }
                    Button(StationL10n.text("重新检查状态")) { station.refresh() }.buttonStyle(.borderless)
                    Button(StationL10n.text("查看远程访问范围")) { station.openRemotePermissions() }.buttonStyle(.borderless)
                    StationOperationFeedback(station: station)
                }.padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 20)
            }
        }.onAppear { station.remoteControls.refresh() }
    }

    private func featureRow(_ key: String, state: PhoneFeatureState) -> some View {
        let selected = state.selected[key] == true
        let reason = state.reasons?[key]
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: featureMark(key))
                    .frame(width: 18)
                    .foregroundStyle(selected && state.master ? Color.primary : Color.secondary)
                    .accessibilityHidden(true)
                Text(StationL10n.text(PhoneFeatureState.title(key))).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(!selected ? StationL10n.text("未选择") : state.master ? StationL10n.text("已选择") : StationL10n.text("已暂停"))
                    .foregroundStyle(selected && state.master ? StationPalette.connected : .secondary).fixedSize()
            }.font(.system(size: 13))
            if selected && state.master, let reason, reason != "已开启", reason != "已关闭" {
                Text(StationL10n.text(reason)).font(.caption).foregroundStyle(StationPalette.caution).fixedSize(horizontal: false, vertical: true)
                Button(station.link.serial != nil ? StationL10n.text("打开手机权限页") : StationL10n.text("查看权限处理方法")) {
                    station.setup.openPermissions(serial: station.link.serial)
                }.buttonStyle(.borderless).font(.caption)
            }
        }.padding(12)
    }

    private func featureMark(_ key: String) -> String {
        switch key {
        case "clipboard": return "doc.on.clipboard"
        case "notifications": return "bell"
        case "alerts": return "bell.badge"
        case "files.read", "files.write": return "folder"
        case "open": return "arrow.up.forward.app"
        case "shell": return "terminal"
        case "capture": return "camera"
        case "screen": return "display"
        case "awake": return "sun.max"
        case "torch": return "flashlight.off.fill"
        default: return "circle"
        }
    }

    private func remoteFeatures(_ group: PhoneFeatureGroup) -> [RemoteFeature] {
        switch group {
        case .sharing: return [.clipboard, .notifications]
        case .commands: return [.install]
        case .screen: return [.screen, .capture, .controls]
        case .files: return [.fileAccess]
        }
    }
}
