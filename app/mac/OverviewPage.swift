import SwiftUI

struct OverviewPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 24) {
                VStack(spacing: 0) {
                    DeviceOverview(station: station)
                    ScreenActionRow(station: station, includesFiles: true)
                        .padding(8)
                        .background(StationPalette.tile)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09))
                        .allowsHitTesting(false)
                }
                StationOperationFeedback(station: station)
                if station.remoteControls.pendingCapture != nil {
                    HStack {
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
                    }
                    .buttonStyle(.link)
                }
                ActivityList(station: station, model: station.activity)
            }
            .padding(.horizontal, 28)
            .padding(.top, 40)
            .padding(.bottom, 28)
        }
    }

    @ViewBuilder private var attention: some View {
        let issues = station.health.issues
        if !station.isPhonePaused && (!issues.isEmpty || station.health.failure != nil) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(StationL10n.text("需要处理")).stationFont(size: 17, weight: .semibold)
                        .accessibilityAddTraits(.isHeader)
                    if !issues.isEmpty {
                        Text(issues.count.formatted()).stationFont(size: 13, weight: .medium)
                            .foregroundStyle(StationPalette.secondaryInk).monospacedDigit()
                    }
                }
                ForEach(issues) { issue in
                    Button { station.openIssue(issue) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(StationPalette.caution)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(StationL10n.text(issue.title)).stationFont(size: 14, weight: .medium)
                                Text(StationL10n.text(issue.detail)).stationFont(size: 12).foregroundStyle(StationPalette.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(StationPalette.secondaryInk).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFadeStyle())
                    .background(StationPalette.caution.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    .background { HoverWash(radius: 8) }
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
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 9) {
                DeskDeviceMenu(station: station)
                Text(detail(connection))
                    .stationFont(size: 13)
                    .foregroundStyle(StationPalette.deviceInk.opacity(0.83))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Button {
                        if connection.phase == .paused { station.openFeatures() }
                        else { station.showSettings(.connection) }
                    } label: {
                        HStack(spacing: 6) {
                            Text(StationL10n.text(connection.phase == .paused ? "查看恢复方法" : "连接设置"))
                                .stationFont(size: 12, weight: .medium)
                            Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    if connection.phase == .online, let battery = station.link.battery {
                        DeskBattery(reading: battery)
                    }
                }
                .padding(.top, 5)
            }
            Spacer(minLength: 0)
            if textFactor <= 1.25 {
                DeviceConnectionDiagram(phase: connection.phase)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(StationPalette.deviceInk)
        .padding(.horizontal, 24)
        .padding(.vertical, 23)
        .background(StationPalette.deviceSurface)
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
        .stationFont(size: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.charging
            ? StationL10n.format("电量 {0}%，充电中", "\(reading.percent)")
            : StationL10n.format("电量 {0}%", "\(reading.percent)"))
    }
}

struct ScreenWorkspace: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 16) {
                ScreenActionRow(station: station)
                if station.screen.isRecording {
                    OngoingTaskList(station: station, queue: station.transfers)
                }
                Text(StationL10n.text("安全界面可能黑屏。界面会说明原因，不绕过保护。"))
                    .font(.caption).foregroundStyle(.secondary)
                FilesPage(station: station)
                StationOperationFeedback(station: station)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .onAppear { station.files.refresh() }
    }
}

struct TransferList: View {
    @ObservedObject var queue: TransferQueue

    var body: some View {
        if !queue.items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(StationL10n.text("传到手机")).font(.headline)
                ForEach(queue.items) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(detail(item))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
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
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }
}

struct FilesWorkspace: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 12) {
                PhoneBrowser(station: station, model: station.phoneFiles)
                TransferList(queue: station.transfers)
                TrashBrowser(station: station, model: station.phoneFiles)
                Text(StationL10n.text("Android/data、Android/obb 和其他应用私有目录没有浏览入口。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(StationL10n.text("在屏幕里查看最近截图")) { station.showWorkspace(.screen) }
                    .buttonStyle(.bordered)
                StationOperationFeedback(station: station)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .stationFileDrop(station)
    }
}

struct TrashRow: Identifiable {
    let id: String
    let name: String
    let original: String
    let bytes: Int64
    let trashedAt: Int64
    let directory: Bool
    let expired: Bool
}

struct CleanupSuggestion: Identifiable {
    let id: String
    let title: String
    let impact: String
    let bytes: Int64
    let paths: [String]
}

struct CleanPackage: Identifiable {
    let id: String
    let bytes: Int64
    let own: Bool
    let impact: String
}

struct CleanupPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 12) {
                CleanupBrowser(station: station, model: station.phoneFiles)
                Text(StationL10n.text(LicenseCatalog.note(.buyout)))
                    .font(.caption).foregroundStyle(.secondary)
                StationOperationFeedback(station: station)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct CleanupBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhoneFilesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(StationL10n.text("存储")).stationFont(size: 13, weight: .medium)
                Spacer()
                Button(StationL10n.text("扫描存储")) { Task { await scan() } }
                    .buttonStyle(.bordered)
            }
            Text(StationL10n.text("扫描只读，不删除。Android/data 和 Android/obb 只报大小。没有一键全清。还没有在这台手机上验证。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.scanSummary.isEmpty {
                Text(StationL10n.text("还没有扫描")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(model.scanSummary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.suggestions) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(item.title) · \(TransferBytes.text(item.bytes))")
                    Text(item.impact).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(item.paths, id: \.self) { path in
                        HStack {
                            Text(path).font(.caption).lineLimit(1)
                            Spacer()
                            Button(StationL10n.text("移入回收站")) { Task { await trash(path) } }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            HStack {
                Button(StationL10n.text("预览本应用缓存")) { Task { await preview("standard") } }
                    .buttonStyle(.bordered)
                Button(StationL10n.text("预览其他应用缓存")) { Task { await preview("enhanced") } }
                    .buttonStyle(.bordered)
            }
            if model.cleanPackages.isEmpty {
                Text(StationL10n.text(model.cleanStatus.isEmpty ? "没有可清理的应用" : model.cleanStatus))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(model.cleanPackages) { item in
                    Text("\(item.id) · \(TransferBytes.text(item.bytes)) · \(item.impact)")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                Button(StationL10n.text(model.cleanConfirm ? "再点一次，清理缓存且不能恢复" : "清理这些缓存")) {
                    if model.cleanConfirm {
                        Task { await clean() }
                    } else {
                        model.cleanConfirm = true
                    }
                }
                .buttonStyle(.bordered)
                Text(StationL10n.text("缓存清理不能恢复。")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func scan() async {
        guard ready else {
            model.scanSummary = ""
            model.suggestions = []
            model.cleanStatus = "连上手机后可以扫描存储"
            return
        }
        do {
            let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                    name: "storage_scan", arguments: [:], timeout: 60)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            model.scanSummary = Self.summary(object)
            model.suggestions = Self.suggestions(object)
        } catch {
            model.scanSummary = ""
            model.suggestions = []
            model.cleanStatus = error.localizedDescription
        }
    }

    private func preview(_ mode: String) async {
        guard ready else {
            model.cleanStatus = "连上手机后可以扫描存储"
            return
        }
        model.cleanMode = mode
        model.cleanConfirm = false
        do {
            let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                    name: "storage_clean", arguments: ["action": "preview", "mode": mode], timeout: 60)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let raw = object?["packages"] as? [[String: Any]] ?? []
            model.cleanPackages = raw.compactMap { item in
                guard let name = item["package"] as? String, !name.isEmpty else { return nil }
                return CleanPackage(id: name, bytes: (item["bytes"] as? NSNumber)?.int64Value ?? 0,
                                    own: item["own"] as? Bool ?? false, impact: item["impact"] as? String ?? "")
            }
            model.cleanStatus = model.cleanPackages.isEmpty ? "没有可清理的应用" : ""
        } catch {
            model.cleanPackages = []
            model.cleanStatus = error.localizedDescription
        }
    }

    private func clean() async {
        let names = model.cleanPackages.map(\.id)
        model.cleanConfirm = false
        do {
            _ = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                             name: "storage_clean",
                                             arguments: ["action": "execute", "mode": model.cleanMode, "confirm": true, "packages": names],
                                             timeout: 60)
            model.cleanStatus = "缓存已清理，不能恢复。"
            model.cleanPackages = []
        } catch {
            model.cleanStatus = error.localizedDescription
        }
    }

    private func trash(_ path: String) async {
        guard ready else { return }
        do {
            _ = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                             name: "trash_put", arguments: ["path": path])
            await scan()
        } catch {
            model.cleanStatus = error.localizedDescription
        }
    }

    private var ready: Bool {
        station.mcp.requestAvailable && !station.mcp.endpoint.isEmpty && !station.mcp.token.isEmpty
    }

    private static func summary(_ object: [String: Any]?) -> String {
        let names = ["apps": "应用", "photos": "照片", "videos": "视频", "audio": "音频", "documents": "文档", "cache": "缓存", "other": "其他"]
        let rows = object?["categories"] as? [[String: Any]] ?? []
        return rows.map { row in
            let kind = row["kind"] as? String ?? ""
            let title = StationL10n.text(names[kind] ?? kind)
            let bytes = (row["bytes"] as? NSNumber)?.int64Value ?? 0
            let browsable = row["browsable"] as? Bool ?? true
            let size = TransferBytes.text(bytes)
            return browsable ? "\(title) \(size)" : "\(title) \(size)\(StationL10n.text("，不可浏览"))"
        }.joined(separator: "\n")
    }

    private static func suggestions(_ object: [String: Any]?) -> [CleanupSuggestion] {
        let rows = object?["suggestions"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            let kind = row["kind"] as? String ?? ""
            guard !kind.isEmpty else { return nil }
            let items = row["items"] as? [[String: Any]] ?? []
            var paths: [String] = []
            for item in items {
                if let path = item["path"] as? String, !path.isEmpty { paths.append(path) }
                if let many = item["paths"] as? [String] { paths.append(contentsOf: many) }
            }
            return CleanupSuggestion(id: kind, title: row["title"] as? String ?? kind,
                                     impact: row["impact"] as? String ?? "",
                                     bytes: (row["bytes"] as? NSNumber)?.int64Value ?? 0, paths: paths)
        }
    }
}

struct TrashBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject var model: PhoneFilesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(StationL10n.text("最近删除")).font(.headline)
                Spacer()
                Button(StationL10n.text("刷新")) { Task { await reload() } }
                    .buttonStyle(.bordered)
            }
            Text(StationL10n.text("保留 30 天。恢复会放回原位置，彻底删除需要确认。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.trash.isEmpty {
                Text(StationL10n.text(model.trashStatus.isEmpty ? "回收站是空的" : model.trashStatus))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(model.trash) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            if item.expired { Text(StationL10n.text("已过保留期")).font(.caption).foregroundStyle(StationPalette.caution) }
                            Text(item.original).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(TransferBytes.text(item.bytes)) · \(Self.when(item.trashedAt))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button(StationL10n.text("恢复")) { Task { await restore(item.id) } }
                            .buttonStyle(.bordered)
                        Button(StationL10n.text(model.confirming == item.id ? "再点一次，彻底删除" : "彻底删除")) {
                            if model.confirming == item.id {
                                model.confirming = nil
                                Task { await purge(item.id) }
                            } else {
                                model.confirming = item.id
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        guard station.mcp.requestAvailable, !station.mcp.endpoint.isEmpty, !station.mcp.token.isEmpty else {
            model.trash = []
            model.trashStatus = "连上手机后可以看最近删除"
            return
        }
        do {
            model.trash = try await load()
            model.trashStatus = ""
        } catch {
            model.trash = []
            model.trashStatus = error.localizedDescription
        }
    }

    private func restore(_ id: String) async {
        await act("trash_restore", ["id": id])
    }

    private func purge(_ id: String) async {
        await act("trash_purge", ["id": id, "confirm": true])
    }

    private func act(_ name: String, _ arguments: [String: Any]) async {
        do {
            _ = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                 name: name, arguments: arguments)
            await reload()
        } catch {
            model.trashStatus = error.localizedDescription
        }
    }

    private func load() async throws -> [TrashRow] {
        let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                    name: "trash_list", arguments: [:])
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let raw = object?["items"] as? [[String: Any]] ?? []
        return raw.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            let bytes = (item["bytes"] as? NSNumber)?.int64Value ?? 0
            let at = (item["trashedAt"] as? NSNumber)?.int64Value ?? 0
            return TrashRow(id: id, name: item["name"] as? String ?? id, original: item["original"] as? String ?? "",
                            bytes: bytes, trashedAt: at, directory: item["directory"] as? Bool ?? false,
                            expired: item["expired"] as? Bool ?? false)
        }
    }

    private static func when(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(millis) / 1000))
    }
}

struct RelayPage: View {
    @ObservedObject var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(StationL10n.text("接力"), selection: $station.relayTab) {
                Text(StationL10n.text("剪贴板")).tag(RelayTab.clipboard)
                Text(StationL10n.text("通知")).tag(RelayTab.notifications)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 28)
            .padding(.top, 4)
            if station.relayTab == .clipboard {
                ClipboardPage(station: station, clipboard: station.clipboard)
            } else {
                NotificationPage(station: station, notifications: station.notifications)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct PeripheralsPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: station.remoteControls.findingPhone ? "bell.fill" : "bell.badge").frame(width: 20)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(StationL10n.text("找手机"))
                            Text(StationL10n.text(station.remoteControls.findPhoneReason ?? "静音也响，临时最大音量，最多 30 秒"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        Button(StationL10n.text(station.remoteControls.findingPhone ? "停止响铃" : "响铃找手机")) {
                            station.remoteControls.setFindPhone(!station.remoteControls.findingPhone)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!station.remoteControls.canFindPhone && !station.remoteControls.findingPhone)
                    }
                    .padding(10)
                    StationRows.groupDivider
                    StationRows.toggleRow(StationL10n.text("保持亮屏"), symbol: "sun.max",
                                          isOn: Binding(get: { station.stayAwakeOn }, set: { station.setStayAwake($0) }),
                                          enabled: station.canStayAwake)
                    StationRows.groupDivider
                    StationRows.toggleRow(StationL10n.text("手电筒"), symbol: station.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                                          isOn: Binding(get: { station.torchOn }, set: { station.setTorch($0) }),
                                          enabled: station.canTorch || station.torch.torchBeat)
                    StationRows.groupDivider
                    StationRows.toggleRow(StationL10n.text("灯光跟随声音"), symbol: "waveform",
                                          subtitle: StationL10n.text("跟随 Mac 播放的声音，需要本地连接"),
                                          isOn: Binding(get: { station.torch.torchBeat }, set: { station.torch.setTorchBeat($0) }),
                                          enabled: (station.link.serial != nil && station.canTorch) || station.torch.torchBeat)
                }
                .elevatedGroup()
                microphone
                CameraDevices(station: station, model: station.activity)
                    .id("peripherals-camera")
                if station.torch.beatNeedsAudioPermission {
                    Button(StationL10n.text("打开「系统录音」")) { station.torch.openAudioCaptureSettings() }
                        .buttonStyle(.bordered)
                }
                StationOperationFeedback(station: station)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .environment(\.stationScrollID, station.peripheralCamera ? "peripherals-camera" : nil)
    }

    private var microphone: some View {
        let microphone = station.microphone
        let blocked: Bool = {
            switch microphone.status {
            case .updateDriver, .issue: return true
            default: return false
            }
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: microphone.status == .receiving ? "mic.fill" : "mic")
                    .foregroundStyle(microphone.status == .receiving ? StationPalette.connected : blocked ? StationPalette.caution : Color.primary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(StationL10n.text("手机工位麦克风"))
                    Text(StationL10n.text(microphone.subtitle)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                microphoneAction
            }
            if microphone.driverReady {
                Picker(StationL10n.text("收音内容"), selection: Binding(get: { microphone.mode }, set: { microphone.setMode($0) })) {
                    ForEach(MicrophoneCaptureMode.allCases, id: \.self) { mode in
                        Text(StationL10n.text(mode.title)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(StationL10n.text(microphone.mode.detail)).font(.caption).foregroundStyle(.secondary)
            }
            Text(StationL10n.text(LicenseCatalog.note(.buyout))).font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .elevatedGroup()
    }

    @ViewBuilder private var microphoneAction: some View {
        switch station.microphone.status {
        case .install, .updateDriver:
            Button(StationL10n.text("安装音频组件")) { station.microphone.openInstaller() }.buttonStyle(.bordered)
        case .waiting:
            Button(StationL10n.text("声音输入设置")) { station.microphone.openSoundInput() }.buttonStyle(.bordered)
        case .issue(.disabled):
            Button(StationL10n.text("打开手机功能管理")) { station.openMicrophoneSettingsOnPhone() }
                .buttonStyle(.bordered).disabled(station.feedback.activity != nil)
        case .issue(.paused):
            Button(StationL10n.text("查看恢复方法")) { station.openFeatures() }.buttonStyle(.bordered)
        case .issue(.wireless):
            Button(StationL10n.text("连接设置")) { station.showSettings(.connection) }.buttonStyle(.bordered)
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
