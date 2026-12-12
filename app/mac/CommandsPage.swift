import SwiftUI

struct CommandsPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 16) {
                if let blocker = station.remoteBlocker([.shell]), station.link.serial == nil {
                    RemotePermissionHint(station: station, blocker: blocker)
                } else if let status = station.commands.routeStatus {
                    Text(StationL10n.text(status))
                        .font(.subheadline)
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
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var savedCommands: some View {
        VStack(alignment: .leading, spacing: 6) {
            StationRows.sectionTitle("已保存的命令")
            Text(StationL10n.text("在控制中心或菜单栏右键菜单中展开「快捷命令」。点一行执行，铅笔用来修改，右键调整顺序。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            VStack(spacing: 0) {
                if station.commands.commands.isEmpty {
                    Text(StationL10n.text("还没有保存的命令。"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StationRows.groupDivider.padding(.horizontal, 10)
                }
                ForEach(Array(station.commands.commands.enumerated()), id: \.element.id) { index, command in
                    if index > 0 { StationRows.groupDivider.padding(.horizontal, 10) }
                    commandRow(command, index: index)
                }
                if !station.commands.commands.isEmpty {
                    StationRows.groupDivider.padding(.horizontal, 10)
                }
                StationRows.navigationRow(StationL10n.text("新建命令"), symbol: "plus") { station.commands.beginNew() }
            }
            .elevatedGroup()
        }
    }

    private var terminalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                    HStack(alignment: .top, spacing: 8) {
                        if station.commands.runningCommandID == command.id {
                            ProgressView().controlSize(.small)
                                .frame(width: 16, height: 16)
                                .padding(.top, 3)
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: "terminal")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                                .padding(.top, 3)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(command.name)
                                .font(.body)
                            Text(command.arguments)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let shownReason {
                                Text(StationL10n.text(shownReason))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFadeStyle())
                .padding(.trailing, 6)
                .accessibilityLabel(StationL10n.format("编辑{0}", "\(command.name)"))
                .help(StationL10n.format("编辑{0}", "\(command.name)"))
            }
            if station.commands.commandOutput?.commandID == command.id, let output = station.commands.commandOutput {
                StationRows.groupDivider.padding(.horizontal, 10)
                outputWell(output)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .background { HoverWash(radius: 0) }
        .contextMenu {
            Button(StationL10n.text("上移")) { station.commands.move(command.id, earlier: true) }
                .disabled(index == 0)
            Button(StationL10n.text("下移")) { station.commands.move(command.id, earlier: false) }
                .disabled(index == station.commands.commands.count - 1)
            Button(StationL10n.text("复制参数")) { station.commands.copyArguments(command) }
        }
    }

    private func outputWell(_ output: CommandOutput) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                Button(StationL10n.text("复制")) { station.commands.copyOutput() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Text(output.text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(StationPalette.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func pendingCommandCard(_ pending: CommandSession.PendingCommand) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(StationL10n.format("「{0}」结果未确认", "\(pending.name)"))
                .font(.body)
            Text(StationL10n.text("查询原任务不会重新执行。结束跟进也不会停止手机上的命令。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(StationL10n.text(pending.jobID))
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
            HStack {
                Button(StationL10n.text("查询原任务")) { station.commands.recoverCommand() }
                    .disabled(!station.commands.canRecoverCommand)
                Spacer()
                Button(StationL10n.text("结束跟进")) { station.commands.finishFollowingCommand() }
                    .disabled(station.feedback.activity != nil)
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .elevatedGroup()
    }

    private func commandOutputCard(_ output: CommandOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(output.name)
                    .font(.body)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(StationL10n.text("复制")) { station.commands.copyOutput() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Text(output.text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(StationPalette.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(10)
        .elevatedGroup()
    }

    private var shellRow: some View {
        Button {
            station.commands.openDeviceShell()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "terminal")
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(StationL10n.text(station.commands.shellTitle))
                    if station.commands.pendingCommand == nil, station.commands.shellDetail != station.commands.routeStatus {
                        Text(station.commands.shellTerminalName.map { StationL10n.format(station.commands.shellDetail, $0) }
                             ?? StationL10n.text(station.commands.shellDetail))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.forward.square")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .background { HoverWash(radius: 0) }
        .font(.body)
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
                VStack(alignment: .leading, spacing: 14) {
                    fieldBlock(StationL10n.text("名称")) {
                        TextField(StationL10n.text("例如 前台应用"), text: $commands.commandDraft.name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                    }
                    fieldBlock(StationL10n.text("参数")) {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $commands.commandDraft.arguments)
                                .font(.system(size: 12, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .frame(height: 68)
                            if commands.commandDraft.arguments.isEmpty {
                                Text("shell \"dumpsys window | grep mCurrentFocus\"")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(2)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    draftPreview
                    DisclosureGroup(StationL10n.text("参数怎么写")) {
                        Text(StationL10n.text("本地连接时，这些参数接在 adb -s 序列号 后面。远程可执行 shell 后的手机命令，需要 Shizuku 已启动并授权。管道放在一对引号里，在手机上执行。命令限时 15 秒，不提供交互输入。"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                    }
                    .font(.subheadline)
                    if let errorText = commands.commandEditError, !draftIssueMatches(errorText) {
                        Text(StationL10n.text(errorText))
                            .font(.subheadline)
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
                            .foregroundStyle(StationPalette.recording)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var draftPreview: some View {
        if let hint = commands.draftHint(commands.commandDraft.arguments) {
            switch hint {
            case .local(let arguments):
                Text(StationL10n.format("adb -s 序列号 {0}", arguments))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case .remote(let shell):
                Text(StationL10n.format("远程 shell：{0}", shell))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case .issue(let message):
                Text(StationL10n.text(message))
                    .font(.subheadline)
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
        VStack(alignment: .leading, spacing: 6) {
            Text(StationL10n.text(title))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(StationPalette.tile)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
        }
    }
}
