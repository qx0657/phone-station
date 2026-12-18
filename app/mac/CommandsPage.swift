import SwiftUI

struct CommandsPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: StationSpace.md) {
                if let blocker = station.remoteBlocker([.shell]), station.link.serial == nil {
                    RemotePermissionHint(station: station, blocker: blocker)
                } else if let status = station.commands.routeStatus {
                    Text(StationL10n.text(status))
                        .stationText(.body)
                        .foregroundStyle(routeNeedsAttention(status) ? StationPalette.caution : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let pending = station.commands.pendingCommand {
                    pendingCommandCard(pending)
                }
                if station.feedback.activity != nil {
                    StationRows.feedbackBanner(station.feedback.activity ?? "", busy: true)
                }
                savedCommands
                terminalSection
                if let output = station.commands.commandOutput,
                   !station.commands.commands.contains(where: { $0.id == output.commandID }) {
                    commandOutputCard(output)
                }
            }
            .stationPageContent()
        }
    }

    private var savedCommands: some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            StationRows.sectionTitle("已保存的命令")
            Text(StationL10n.text("在控制中心或菜单栏右键菜单中展开「快捷命令」。点一行执行，铅笔用来修改，右键调整顺序。"))
                .stationText(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                if station.commands.commands.isEmpty {
                    Text(StationL10n.text("还没有保存的命令。"))
                        .stationText(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, StationSpace.sm)
                        .padding(.vertical, StationSpace.xs)
                        .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
                    StationRows.groupDivider
                }
                ForEach(Array(station.commands.commands.enumerated()), id: \.element.id) { index, command in
                    if index > 0 { StationRows.groupDivider }
                    commandRow(command, index: index)
                }
                if !station.commands.commands.isEmpty {
                    StationRows.groupDivider
                }
                StationRows.navigationRow(StationL10n.text("新建命令"), symbol: "plus") { station.commands.beginNew() }
            }
            .elevatedGroup()
        }
    }

    private var terminalSection: some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            StationRows.sectionTitle("交互终端")
            shellRow
        }
    }

    private func routeNeedsAttention(_ status: String) -> Bool {
        status != "本地 adb" && status != "远程 shell，限时 15 秒" && status != "正在检查远程 shell 状态…"
    }

    private func rowReason(_ command: SavedAdbCommand) -> String? {
        guard station.commands.runningCommandID == nil, station.commands.pendingCommand == nil else { return nil }
        guard let reason = station.commands.disabledReason(for: command) else { return nil }
        if reason == station.commands.routeStatus { return nil }
        return reason
    }

    private func commandRow(_ command: SavedAdbCommand, index: Int) -> some View {
        let reason = station.commands.disabledReason(for: command)
        let shownReason = rowReason(command)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    station.commands.run(command)
                } label: {
                    HStack(alignment: .top, spacing: StationSpace.sm) {
                        if station.commands.runningCommandID == command.id {
                            ProgressView().controlSize(.small)
                                .frame(width: StationMetrics.rowIconWidth, height: 18)
                                .padding(.top, 1)
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: "terminal")
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.secondary)
                                .frame(width: StationMetrics.rowIconWidth, height: 18)
                                .padding(.top, 1)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: StationSpace.xxs) {
                            Text(command.name)
                                .stationText(.body)
                            Text(command.arguments)
                                .stationText(.code)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let shownReason {
                                Text(StationL10n.text(shownReason))
                                    .stationText(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, StationSpace.sm)
                    .padding(.vertical, StationSpace.xs)
                    .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressFadeStyle())
                .disabled(reason != nil)
                Button {
                    station.commands.beginEdit(command)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .frame(width: StationMetrics.compactButtonHeight, height: StationMetrics.compactButtonHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFadeStyle())
                .background { HoverWash(radius: StationRadius.xs) }
                .padding(.trailing, StationSpace.xs)
                .accessibilityLabel(StationL10n.format("编辑{0}", "\(command.name)"))
                .help(StationL10n.format("编辑{0}", "\(command.name)"))
            }
            if station.commands.commandOutput?.commandID == command.id, let output = station.commands.commandOutput {
                StationRows.groupDivider
                outputWell(output)
                    .padding(.horizontal, StationSpace.sm)
                    .padding(.vertical, StationSpace.xs)
            }
        }
        .background { HoverWash(radius: StationRadius.sm) }
        .contextMenu {
            Button(StationL10n.text("上移")) { station.commands.move(command.id, earlier: true) }
                .disabled(index == 0)
            Button(StationL10n.text("下移")) { station.commands.move(command.id, earlier: false) }
                .disabled(index == station.commands.commands.count - 1)
            Button(StationL10n.text("复制参数")) { station.commands.copyArguments(command) }
        }
    }

    private func outputWell(_ output: CommandOutput) -> some View {
        VStack(alignment: .leading, spacing: StationSpace.xxs) {
            HStack(spacing: StationSpace.xs) {
                Spacer(minLength: StationSpace.xs)
                Button(StationL10n.text("复制")) { station.commands.copyOutput() }
                    .buttonStyle(.borderless)
                    .stationText(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(output.text)
                .stationText(.code)
                .textSelection(.enabled)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(StationSpace.xs)
                .background(StationPalette.background, in: RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous))
        }
    }

    private func pendingCommandCard(_ pending: CommandSession.PendingCommand) -> some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            Text(StationL10n.format("「{0}」结果未确认", "\(pending.name)"))
                .stationText(.bodyMedium)
            Text(StationL10n.text("查询原任务不会重新执行。结束跟进也不会停止手机上的命令。"))
                .stationText(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(StationL10n.text(pending.jobID))
                .stationText(.code)
                .textSelection(.enabled)
            HStack {
                Button(StationL10n.text("查询原任务")) { station.commands.recoverCommand() }
                    .disabled(!station.commands.canRecoverCommand)
                Spacer()
                Button(StationL10n.text("结束跟进")) { station.commands.finishFollowingCommand() }
                    .disabled(station.feedback.activity != nil)
            }
            .buttonStyle(.borderless)
            .stationText(.body)
        }
        .padding(StationSpace.sm)
        .elevatedGroup()
    }

    private func commandOutputCard(_ output: CommandOutput) -> some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            HStack(spacing: StationSpace.xs) {
                Text(output.name)
                    .stationText(.bodyMedium)
                    .lineLimit(1)
                Spacer(minLength: StationSpace.xs)
                Button(StationL10n.text("复制")) { station.commands.copyOutput() }
                    .buttonStyle(.borderless)
                    .stationText(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(output.text)
                .stationText(.code)
                .textSelection(.enabled)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(StationSpace.xs)
                .background(StationPalette.background, in: RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous))
        }
        .padding(StationSpace.sm)
        .elevatedGroup()
    }

    private var shellRow: some View {
        Button {
            station.commands.openDeviceShell()
        } label: {
            HStack(spacing: StationSpace.sm) {
                Image(systemName: "terminal")
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: StationMetrics.rowIconWidth)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    Text(StationL10n.text(station.commands.shellTitle))
                        .stationText(.body)
                    if station.commands.pendingCommand == nil, station.commands.shellDetail != station.commands.routeStatus {
                        Text(station.commands.shellTerminalName.map { StationL10n.format(station.commands.shellDetail, $0) }
                             ?? StationL10n.text(station.commands.shellDetail))
                            .stationText(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: StationSpace.xs)
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, StationSpace.xs)
            .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: StationRadius.sm) }
        .disabled(!station.commands.canOpenShell)
        .opacity(station.commands.canOpenShell || station.feedback.activity != nil ? 1 : 0.55)
        .elevatedGroup()
    }
}

struct CommandEditor: View {
    @ObservedObject var commands: CommandSession
    @ObservedObject private var appearance = StationAppearance.shared

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 0) {
                StationRows.subpageHeader(commands.commandDraft.id == nil ? StationL10n.text("新建命令") : StationL10n.text("编辑命令"),
                                          backTitle: StationL10n.text("命令与终端")) {
                    commands.openPage(.commands)
                }
                VStack(alignment: .leading, spacing: StationSpace.md) {
                    fieldBlock(StationL10n.text("名称")) {
                        TextField(StationL10n.text("例如 前台应用"), text: $commands.commandDraft.name)
                            .textFieldStyle(.plain)
                            .stationText(.body)
                    }
                    fieldBlock(StationL10n.text("参数")) {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $commands.commandDraft.arguments)
                                .stationText(.code)
                                .scrollContentBackground(.hidden)
                                .frame(height: 68)
                            if commands.commandDraft.arguments.isEmpty {
                                Text("shell \"dumpsys window | grep mCurrentFocus\"")
                                    .stationText(.code)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(2)
                                    .padding(.top, StationSpace.xs)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    draftPreview
                    DisclosureGroup(StationL10n.text("参数怎么写")) {
                        Text(StationL10n.text("本地连接时，这些参数接在 adb -s 序列号 后面。远程可执行 shell 后的手机命令，需要 Shizuku 已启动并授权。管道放在一对引号里，在手机上执行。命令限时 15 秒，不提供交互输入。"))
                            .stationText(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, StationSpace.xs)
                    }
                    .stationText(.body)
                    if let errorText = commands.commandEditError, !draftIssueMatches(errorText) {
                        Text(StationL10n.text(errorText))
                            .stationText(.caption)
                            .foregroundStyle(StationPalette.recording)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        commands.save()
                    } label: {
                        Text(StationL10n.text("保存"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    if let id = commands.commandDraft.id {
                        Button(StationL10n.text("删除这条命令")) { commands.delete(id: id) }
                            .buttonStyle(.borderless)
                            .stationText(.body)
                            .foregroundStyle(StationPalette.recording)
                            .frame(maxWidth: .infinity)
                    }
                }
                .stationPageContent()
            }
        }
    }

    @ViewBuilder private var draftPreview: some View {
        if let hint = commands.draftHint(commands.commandDraft.arguments) {
            switch hint {
            case .local(let arguments):
                Text(StationL10n.format("adb -s 序列号 {0}", arguments))
                    .stationText(.code)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case .remote(let shell):
                Text(StationL10n.format("远程 shell：{0}", shell))
                    .stationText(.code)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case .issue(let message):
                Text(StationL10n.text(message))
                    .stationText(.caption)
                    .foregroundStyle(StationPalette.recording)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func draftIssueMatches(_ errorText: String) -> Bool {
        if case .issue(let message)? = commands.draftHint(commands.commandDraft.arguments) {
            return message == errorText
        }
        return false
    }

    private func fieldBlock<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            Text(StationL10n.text(title))
                .stationText(.label)
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, StationSpace.xs)
                .background {
                    RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                        .fill(StationPalette.tile)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
        }
    }
}
