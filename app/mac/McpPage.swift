import SwiftUI

enum AISection { case model, clients }

struct McpPage: View {
    @ObservedObject var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker(StationL10n.text("AI 接入"), selection: $station.aiSection) {
                Text(StationL10n.text("模型服务")).tag(AISection.model)
                Text(StationL10n.text("MCP 接入")).tag(AISection.clients)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.horizontal, 28)
            if station.aiSection == .model {
                ScrollView {
                    AIProviderSettings(store: station.aiProvider)
                        .padding(.horizontal, 28).padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                McpClientsPage(station: station)
            }
        }
    }
}

private struct McpClientsPage: View {
    @ObservedObject var station: Station
    @Environment(\.stationTextFactor) private var textFactor

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 680 && textFactor <= 1.25
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    StationOperationFeedback(station: station)
                    if wide {
                        HStack(alignment: .top, spacing: 0) {
                            PhoneMcpBlock(station: station, mt: station.mt)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .padding(.trailing, 32)
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(width: 1)
                                .accessibilityHidden(true)
                            MtAccessBlock(access: station.mt, stationEndpoint: station.mcp.endpoint, stationToken: station.mcp.token)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .padding(.leading, 32)
                        }
                        .frame(minHeight: max(0, geo.size.height - 28), alignment: .top)
                    } else {
                        VStack(alignment: .leading, spacing: 32) {
                            PhoneMcpBlock(station: station, mt: station.mt)
                            StationRows.groupDivider
                            MtAccessBlock(access: station.mt, stationEndpoint: station.mcp.endpoint, stationToken: station.mcp.token)
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 4)
                .padding(.bottom, 32)
                .frame(width: geo.size.width, alignment: .topLeading)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .onAppear {
                station.refreshMtPhone()
                station.mt.show()
            }
            .onDisappear { station.mt.hide() }
        }
    }
}

private struct PhoneMcpBlock: View {
    @ObservedObject var station: Station
    @ObservedObject var mt: MtAccessSession
    @Environment(\.stationTextFactor) private var textFactor

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(StationL10n.text("手机工位"))
                        .stationFont(size: 18, weight: .semibold)
                    Text(StationL10n.text(serviceStatus))
                        .stationFont(size: 13)
                        .foregroundStyle(StationPalette.secondaryInk)
                }
                Spacer(minLength: 8)
                Toggle(StationL10n.text("手机工位 MCP"), isOn: Binding(get: { serviceOn }, set: { want in
                    if want { station.mcp.start() }
                    else if station.canOperate { station.mcp.stop() }
                }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .disabled(!switchEnabled)
                .opacity(switchEnabled ? 1 : 0.4)
            }
            AddressPlate {
                if station.mcp.requestAvailable {
                    Text(station.mcp.endpoint)
                        .font(.system(size: (16 * textFactor).rounded(), design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(StationL10n.text(idleCopy))
                        .stationFont(size: 15)
                        .foregroundStyle(StationPalette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if station.mcp.requestAvailable {
                HStack(spacing: 16) {
                    AccessPlateButton(title: copiedConfig, primary: configIsPrimary, isDefault: configIsPrimary) {
                        station.mcp.copyStationConfig()
                    }
                    Button(station.mcp.copied == .endpoint ? StationL10n.text("已复制") : StationL10n.text("复制地址")) {
                        station.mcp.copyEndpoint()
                    }
                    .buttonStyle(.borderless)
                    Button(station.mcp.copied == .authorization ? StationL10n.text("已复制") : StationL10n.text("复制 Authorization")) {
                        station.mcp.copyToken()
                    }
                    .buttonStyle(.borderless)
                    .disabled(station.mcp.token.isEmpty)
                    Spacer(minLength: 0)
                }
                .stationFont(size: 13)
            } else if station.isPhonePaused {
                AccessPlateButton(title: "查看恢复方法", primary: true) { station.openFeatures() }
            }
            Button { station.openFeatures() } label: {
                HStack(spacing: 5) {
                    Text(StationL10n.text("能力与授权"))
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(StationPalette.secondaryInk)
            }
            .buttonStyle(.borderless)
            .stationFont(size: 13)
            .help(StationL10n.text("文件、命令、屏幕和通知。删除进回收站。"))
            .accessibilityHint(StationL10n.text("文件、命令、屏幕和通知。删除进回收站。"))
        }
    }

    private var configIsPrimary: Bool { !mt.checkIsPrimary }

    private var copiedConfig: String {
        station.mcp.copied == .config ? "已复制" : "复制接入配置"
    }

    private var idleCopy: String {
        if station.isPhonePaused { return "已暂停" }
        if serviceOn && !station.canOperate { return "仅远程时，请在手机「MCP 服务」中关闭。" }
        return "打开后，电脑上的 AI 使用固定网关地址。"
    }

    private var serviceOn: Bool {
        if station.feedback.activity == "正在打开 MCP服务…" || station.feedback.activity == "正在停止 MCP服务…" { return true }
        return station.mcp.gatewayReady || station.mcp.listening
    }

    private var switchEnabled: Bool {
        if station.isPhonePaused || station.feedback.activity != nil { return false }
        if serviceOn { return station.canOperate }
        return !station.mcp.remoteChecking
    }

    private var serviceStatus: String {
        if station.isPhonePaused { return "已暂停" }
        switch station.feedback.activity {
        case "正在打开 MCP服务…": return "正在打开"
        case "正在停止 MCP服务…": return "正在停止"
        default: break
        }
        if station.mcp.listening { return "可用" }
        if station.mcp.gatewayReady { return "等待手机" }
        return "未启动"
    }
}

private struct MtAccessBlock: View {
    @ObservedObject var access: MtAccessSession
    let stationEndpoint: String
    let stationToken: String
    @Environment(\.stationTextFactor) private var textFactor
    @FocusState private var addressFocused: Bool
    @StationViewState private var confirm: Confirm?

    private enum Confirm: Identifiable {
        case token, access
        var id: Self { self }
    }

    private var stationReady: Bool { !stationEndpoint.isEmpty && !stationToken.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(StationL10n.text("MT 管理器"))
                    .stationFont(size: 18, weight: .semibold)
                Spacer(minLength: 8)
                if let mark {
                    Text(mark)
                        .stationFont(size: 13)
                        .foregroundStyle(StationPalette.secondaryInk)
                        .multilineTextAlignment(.trailing)
                }
            }
            AddressPlate(focused: addressFocused) {
                TextField("", text: Binding(get: { access.draftAddress }, set: { access.editAddress($0) }),
                          prompt: Text(StationL10n.text("粘贴 MT 显示的局域网地址")).foregroundStyle(StationPalette.secondaryInk))
                    .textFieldStyle(.plain)
                    .font(.system(size: (16 * textFactor).rounded(), design: .monospaced))
                    .focused($addressFocused)
                    .disabled(access.phase == .checking)
                    .accessibilityLabel(StationL10n.text("MT 地址"))
            }
            VStack(alignment: .leading, spacing: 10) {
                if !access.phoneReady {
                    note("先识别到这台手机，再保存 MT 地址。", caution: true)
                } else if access.showsSuggestionNote {
                    note("按这台手机当前的局域网地址和默认端口 8787 填的。", caution: false)
                }
                if access.showsResult, case .down(let reason) = access.phase {
                    Text(reasonText(reason))
                        .stationFont(size: 13)
                        .foregroundStyle(StationPalette.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let offer = access.lanReplacement {
                    VStack(alignment: .leading, spacing: 2) {
                        Button(StationL10n.text("改用现在的局域网地址")) { access.useCurrentLanHost() }
                            .buttonStyle(.borderless).stationFont(size: 13)
                        Text(offer)
                            .font(.system(size: (13 * textFactor).rounded(), design: .monospaced))
                            .foregroundStyle(StationPalette.secondaryInk)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if access.tokenOpen {
                    Text(StationL10n.text("MT 令牌")).stationFont(size: 12).foregroundStyle(StationPalette.secondaryInk)
                    SecureField("", text: Binding(get: { access.draftToken }, set: { access.editToken($0) }),
                                prompt: Text(StationL10n.text(access.hasToken ? "已保存，留空则保留" : "可选 · 保存到 Mac 钥匙串")))
                        .textFieldStyle(.plain)
                        .font(.system(size: (14 * textFactor).rounded()))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(StationPalette.stageWell, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }
                        .accessibilityLabel(StationL10n.text("MT 令牌"))
                }
                if !access.notice.isEmpty {
                    note(access.notice, caution: true)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    actionButtons
                    Spacer(minLength: 8)
                }
                VStack(alignment: .leading, spacing: 10) { actionButtons }
            }
            .disabled(access.phase == .checking)
            if access.savedAddress != nil || access.hasToken {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { quietLinks }
                    VStack(alignment: .leading, spacing: 6) { quietLinks }
                }
                .buttonStyle(.borderless)
                .stationFont(size: 13)
            }
            Text(StationL10n.text("同一局域网。APK 反编译和 ZIP 只在这一路，删除不进手机工位的回收站。"))
                .stationFont(size: 13)
                .foregroundStyle(StationPalette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .alert(StationL10n.text(confirm == .access ? "清除 MT 接入？" : "清除令牌？"),
               isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
               presenting: confirm) { which in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text(which == .token ? "清除令牌" : "清除 MT 接入"), role: .destructive) {
                switch which {
                case .token: access.clearToken()
                case .access: access.clearAccess()
                }
            }
        } message: { which in
            Text(StationL10n.text(which == .token
                ? "只去掉这台手机保存在这台 Mac 上的 MT 令牌，地址仍保留。"
                : "去掉这台手机保存在这台 Mac 上的 MT 地址和令牌。"))
        }
    }

    private var mark: String? {
        guard access.phoneReady else { return nil }
        if access.phase == .checking { return StationL10n.text("正在检查…") }
        if access.showsResult, case .up(let tools, let more) = access.phase {
            return StationL10n.format(more ? "在听 · {0}+" : "在听 · {0}", String(tools))
        }
        if access.draftSaved == true { return StationL10n.text("已保存") }
        return StationL10n.text("未保存")
    }

    @ViewBuilder private var actionButtons: some View {
        AccessPlateButton(title: "检查这个地址", primary: access.checkIsPrimary, enabled: access.canCheckDraft,
                          isDefault: access.checkIsPrimary) { access.checkDraft() }
        if !access.tokenOpen {
            AccessPlateButton(title: access.hasToken ? "更换令牌" : "使用令牌", primary: false) { access.revealToken() }
        }
        if access.savedAddress != nil {
            AccessPlateButton(title: copied(.mtConfig, "复制 MT 配置"), primary: mtCopyIsPrimary, isDefault: mtCopyIsPrimary) {
                access.copyMtConfig()
            }
        }
        if access.savedAddress != nil && stationReady {
            AccessPlateButton(title: copied(.config, "复制两路接入配置"), primary: false) {
                access.copyConfig(stationEndpoint: stationEndpoint, stationToken: stationToken)
            }
        }
    }

    private var mtCopyIsPrimary: Bool {
        guard access.savedAddress != nil, access.showsResult, case .up = access.phase else { return false }
        return !stationReady && !access.checkIsPrimary
    }

    @ViewBuilder private var quietLinks: some View {
        if access.savedAddress != nil {
            Button(copied(.address, "复制 MT 地址")) { access.copyAddress() }
        }
        if access.hasToken {
            Button(copied(.authorization, "复制 MT 的 Authorization")) { access.copyAuthorization() }
        }
        if access.hasToken {
            Button(StationL10n.text("清除令牌…")) { confirm = .token }
                .foregroundStyle(StationPalette.recording)
        }
        if access.savedAddress != nil {
            Button(StationL10n.text("清除 MT 接入…")) { confirm = .access }
                .foregroundStyle(StationPalette.recording)
        }
    }

    private func note(_ key: String, caution: Bool) -> some View {
        Text(StationL10n.text(key))
            .stationFont(size: 13)
            .foregroundStyle(caution ? StationPalette.caution : StationPalette.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func reasonText(_ reason: MtDown) -> String {
        if case .http(let code) = reason { return StationL10n.format(reason.message, String(code)) }
        return StationL10n.text(reason.message)
    }

    private func copied(_ kind: MtCopied, _ title: String) -> String {
        access.copied == kind ? "已复制" : title
    }
}

private struct AddressPlate<Content: View>: View {
    var focused: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, 18)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .background(StationPalette.stageWell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(focused ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: focused ? 2 : 1)
            }
    }
}

private struct AccessPlateButton: View {
    let title: String
    var primary: Bool
    var enabled: Bool = true
    var isDefault: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(StationL10n.text(title))
                .stationFont(size: 13, weight: .semibold)
                .foregroundStyle(primary ? StationPalette.primaryActionForeground : Color.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    primary ? StationPalette.primaryActionBackground : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .modifier(AccessDefaultShortcut(enabled: isDefault && enabled))
    }
}

private struct AccessDefaultShortcut: ViewModifier {
    var enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(.defaultAction)
        } else {
            content
        }
    }
}
