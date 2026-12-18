import SwiftUI

struct ActivityRow: Identifiable {
    let id: String
    let timeMs: Int64
    let time: String
    let sourceKind: String
    let source: String
    let action: String
    let result: String

    // Older phones return these background requests alongside operation receipts.
    private static let backgroundActions: Set<String> = [
        "activity.list", "clipboard.exchange", "clipboard.state", "controls.status", "device.status",
        "event.states", "event.wait", "meta.initialize", "meta.ping", "meta.tools",
        "notification.icon", "notification.poll", "notification.status", "operation.status",
        "screen.capturestatus", "screen.status", "shell.status", "terminal.read"
    ]

    static func receipt(_ item: [String: Any]) -> ActivityRow? {
        guard let id = item["id"] as? String, !id.isEmpty,
              let action = item["action"] as? String, !action.isEmpty,
              !backgroundActions.contains(action) else { return nil }
        let millis = Self.millis(item)
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        return ActivityRow(id: id, timeMs: millis, time: stamp.string(from: date),
                           sourceKind: item["sourceKind"] as? String ?? "mac",
                           source: item["source"] as? String ?? "",
                           action: action, result: item["result"] as? String ?? "")
    }

    /// List order is time descending, then the full id. An explicit id never falls back to the first row.
    static func present(_ items: [[String: Any]], id: String? = nil) -> [ActivityRow] {
        var rows = items.compactMap(receipt).filter { !noise($0) }
        if let id, !id.isEmpty {
            rows = rows.filter { $0.id == id }
        }
        return rows.sorted { left, right in
            if left.timeMs != right.timeMs { return left.timeMs > right.timeMs }
            return left.id < right.id
        }
    }

    private static func millis(_ item: [String: Any]) -> Int64 {
        if let number = item["time"] as? NSNumber { return number.int64Value }
        if let number = item["time"] as? Int { return Int64(number) }
        if let number = item["time"] as? Int64 { return number }
        return 0
    }

    private static func noise(_ row: ActivityRow) -> Bool {
        guard row.action == "storage.batch" else { return false }
        let state = row.result.components(separatedBy: " · ").first ?? ""
        return state == "preview" || state == "status"
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    var actionTitle: String {
        switch action {
        case "screen.open": return "打开投屏"
        case "screen.close": return "关闭投屏"
        case "screen.capture": return "截取画面"
        case "file.list": return "浏览文件"
        case "terminal.open": return "打开终端"
        case "clipboard.set": return "同步剪贴板"
        case "camera.snapshot": return "请求拍照"
        case "apps.uninstall": return "卸载应用"
        case "apps.setenabled": return "冻结或解冻应用"
        case "apps.open": return "打开应用"
        case "apps.forcestop": return "强行停止"
        case "apps.clear": return "清除数据"
        case "install.run": return "安装应用"
        case "apps.pingroup": return "固定应用分组"
        case "media.delete", "trash.put": return "移入回收站"
        case "trash.restore": return "恢复文件"
        case "storage.batch": return "清理缓存"
        case "传输", "transfer", "file.pull", "file.read", "share.pull": return "传输"
        default: return action
        }
    }

    var resultText: String {
        let parts = result.components(separatedBy: " · ")
        let state: String
        switch parts.first {
        case "complete": state = "已完成"
        case "failed": state = "失败"
        case "running": state = "进行中"
        case "unknown": state = "结果未知"
        case "requested": state = "已请求"
        case "partial": state = "部分完成"
        case "canceled": state = "已取消"
        case "expired": state = "已过期"
        default: state = parts.first ?? ""
        }
        return ([state] + parts.dropFirst()).map { StationL10n.text($0) }.joined(separator: " · ")
    }
}

@MainActor
final class ActivityListModel: ObservableObject {
    @Published var rows: [ActivityRow] = []
    @Published var notice = ""
    @Published var detail = ""
    @Published var cameraNote = ""
}

struct CameraDevices: View {
    @ObservedObject var station: Station
    @ObservedObject var model: ActivityListModel

    private var camera: CameraSession { station.camera }
    private var offer: PeripheralPageOffer.Camera { PeripheralPageOffer.current(station).camera }

    var body: some View {
        VStack(alignment: .leading, spacing: StationSpace.xs) {
            HStack(spacing: StationSpace.sm) {
                Image(systemName: camera.state == .running || camera.state == .switching ? "web.camera.fill" : "web.camera")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(offer.iconSecondary ? Color.secondary : (camera.state == .running || camera.state == .switching ? StationPalette.connected : Color.primary))
                    .frame(width: StationMetrics.rowIconWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                    let status = offer.status ?? subtitle
                    Text(StationL10n.text("摄像头"))
                        .stationText(.body)
                        .background(PeripheralControlMark(name: "摄像头"))
                    Text(StationL10n.text(status))
                        .stationText(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(PeripheralControlMark(name: status))
                    if !offer.detail.isEmpty {
                        Text(StationL10n.text(offer.detail))
                            .stationText(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(PeripheralControlMark(name: offer.detail))
                    }
                }
                Spacer(minLength: StationSpace.xs)
                if offer.showsActions {
                    if camera.state == .idle && station.link.serial == nil && !station.isPhonePaused {
                        Button(StationL10n.text("连接设置")) { station.showSettings(.connection) }
                            .buttonStyle(.bordered)
                            .background(PeripheralControlMark(name: "连接设置"))
                    } else if camera.state == .idle {
                        Button(StationL10n.text("启动摄像头")) {
                            if let serial = station.link.serial { camera.start(serial: serial) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(station.link.serial == nil || station.isPhonePaused)
                        .background(PeripheralControlMark(name: "启动摄像头"))
                    } else {
                        Button(StationL10n.text("停止摄像头")) { camera.stop() }
                            .buttonStyle(.bordered)
                            .disabled(camera.state == .stopping)
                    }
                }
            }
            if offer.showsLens || offer.showsInfo {
                VStack(alignment: .leading, spacing: StationSpace.xs) {
                    if offer.showsLens {
                        Picker(StationL10n.text("镜头"), selection: Binding(
                            get: { camera.facing }, set: { camera.facing = $0 }
                        )) {
                            ForEach(CameraFacing.allCases, id: \.self) { facing in
                                Text(StationL10n.text(facing.title)).tag(facing)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .stationText(.body)
                        .disabled(camera.state == .stopping)
                        .background(PeripheralControlMark(name: "镜头"))
                        .background(PeripheralControlMark(name: "后置摄像头"))
                        .background(PeripheralControlMark(name: "前置摄像头"))
                    }
                    if offer.showsInfo {
                        Button(StationL10n.text("查看摄像头信息")) { Task { await loadCameras() } }
                            .buttonStyle(.borderless)
                            .stationText(.body)
                            .disabled(!station.mcp.requestAvailable)
                            .background(PeripheralControlMark(name: "查看摄像头信息"))
                    }
                }
                .padding(.leading, StationMetrics.rowSubtitleLeading)
            }
            if !camera.notice.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: StationSpace.xs) {
                    Text(StationL10n.text(camera.notice))
                        .stationText(.caption)
                        .foregroundStyle(StationPalette.caution)
                        .fixedSize(horizontal: false, vertical: true)
                    if camera.notice.contains("OBS") {
                        Button(StationL10n.text(camera.obsInstalled ? "打开 OBS" : "下载 OBS")) { camera.openOBS() }
                            .buttonStyle(.borderless)
                            .stationText(.label)
                    }
                }
                .padding(.leading, StationMetrics.rowSubtitleLeading)
            }
            if !model.cameraNote.isEmpty {
                Text(model.cameraNote)
                    .stationText(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, StationMetrics.rowSubtitleLeading)
            }
        }
        .padding(.horizontal, StationSpace.sm)
        .padding(.vertical, 10)
    }

    private var subtitle: String {
        switch camera.state {
        case .starting: return "正在启动手机摄像头和 OBS…"
        case .running: return "手机画面已接入 OBS 虚拟摄像头。"
        case .switching: return "正在切换镜头…"
        case .stopping: return "正在停止摄像头…"
        case .idle:
            if station.isPhonePaused { return "手机工位已暂停。" }
            if station.link.serial == nil { return "连接本地手机后，可通过 OBS 用于会议。" }
            return "通过 OBS 在会议中使用手机摄像头。"
        }
    }

    private func loadCameras() async {
        guard station.mcp.requestAvailable else {
            model.cameraNote = StationL10n.text("还没有连上手机。")
            return
        }
        do {
            let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                    name: "camera_sources", arguments: [:], timeout: 25)
            let page = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let dir = page["snapshotDir"] as? String ?? "Pictures/手机工位"
            let note = page["enhancedNote"] as? String ?? ""
            model.cameraNote = dir + "\n" + note
        } catch {
            model.cameraNote = error.localizedDescription
        }
    }

}

struct ActivityPage: View {
    @ObservedObject var station: Station

    var body: some View {
        StationPageScroll {
            ActivityList(station: station, model: station.activity)
                .stationPageContent()
        }
    }
}

struct ActivityList: View {
    @ObservedObject var station: Station
    @ObservedObject var model: ActivityListModel

    @StationViewState private var loading = false
    @StationViewState private var requestID = UUID()

    private var route: WorkstationReadRoute { station.workstationReadRoute }

    var body: some View {
        VStack(alignment: .leading, spacing: StationSpace.sm) {
            HStack(alignment: .firstTextBaseline, spacing: StationSpace.sm) {
                Text(StationL10n.text("时间、来源、操作、结果和回执编号。点开只查询原编号，不重新执行。剪贴板正文和通知正文不入库。"))
                    .stationText(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: StationSpace.xs)
                if route.available {
                    Button { Task { await reload(id: nil) } } label: {
                        Label(StationL10n.text("刷新"), systemImage: "arrow.clockwise")
                            .stationText(.body)
                    }
                    .buttonStyle(.borderless)
                    .tint(StationPalette.secondaryInk)
                    .disabled(loading)
                }
            }
            if !route.available || model.rows.isEmpty {
                Label {
                    Text(emptyMessage)
                        .stationText(.body)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "clock").accessibilityHidden(true) }
                .foregroundStyle(StationPalette.secondaryInk)
                .padding(.vertical, StationSpace.xs)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        if row.id != model.rows.first?.id { StationRows.groupDivider }
                        Button {
                            if model.detail == row.id { model.detail = "" }
                            else { Task { await reload(id: row.id) } }
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: StationSpace.sm) {
                                Image(systemName: row.sourceKind == "ai" ? "sparkles" : row.sourceKind == "person" ? "person" : "laptopcomputer")
                                    .font(.system(size: 14, weight: .regular))
                                    .foregroundStyle(StationPalette.secondaryInk)
                                    .frame(width: StationMetrics.rowIconWidth)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                                    Text(StationL10n.text(row.actionTitle))
                                        .stationText(.bodyMedium)
                                    let source = row.source.isEmpty || row.source == kind(row.sourceKind) ? kind(row.sourceKind) : kind(row.sourceKind) + " · " + row.source
                                    Text(source + " · " + row.resultText)
                                        .stationText(.caption)
                                        .foregroundStyle(StationPalette.secondaryInk)
                                }
                                Spacer(minLength: StationSpace.xxs)
                                Text(row.time)
                                    .stationText(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(StationPalette.secondaryInk)
                            }
                            .padding(.horizontal, StationSpace.sm)
                            .padding(.vertical, StationSpace.xs)
                            .frame(maxWidth: .infinity, minHeight: StationMetrics.rowMinHeight, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFadeStyle())
                        .background { HoverWash(radius: StationRadius.sm) }
                        if model.detail == row.id {
                            Text(StationL10n.format("回执 {0}", row.id))
                                .stationText(.code)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .padding(.leading, StationMetrics.rowInsetLeading)
                                .padding(.trailing, StationSpace.sm)
                                .padding(.bottom, StationSpace.xs)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .elevatedGroup()
                if !model.notice.isEmpty {
                    Text(StationL10n.text(model.notice))
                        .stationText(.caption)
                        .foregroundStyle(StationPalette.secondaryInk)
                }
            }
        }
        .task(id: route) {
            model.rows = []
            model.detail = ""
            model.notice = ""
            await reload(id: nil)
        }
        .onDisappear { requestID = UUID() }
    }

    private var emptyMessage: String {
        if !route.available { return StationL10n.text("连接手机服务后可查看活动记录。") }
        if loading { return StationL10n.text("正在读取活动记录…") }
        return StationL10n.text(model.notice.isEmpty ? "没有可显示的操作回执。" : model.notice)
    }

    private func kind(_ value: String) -> String {
        switch value {
        case "person": return StationL10n.text("人")
        case "ai": return StationL10n.text("AI 客户端")
        default: return StationL10n.text("Mac")
        }
    }

    private func reload(id: String?) async {
        let request = UUID()
        let original = route
        requestID = request
        loading = original.available
        defer { if requestID == request { loading = false } }
        guard original.available else { return }
        do {
            var arguments: [String: Any] = [:]
            if let id, !id.isEmpty { arguments["id"] = id }
            let data = try await ClipboardRPC.call(endpoint: original.endpoint, token: original.token,
                                                    name: "activity_list", arguments: arguments, timeout: 25)
            let page = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard requestID == request, original == route, !Task.isCancelled else { return }
            let items = page["items"] as? [[String: Any]] ?? []
            let rows = ActivityRow.present(items, id: id)
            if let id, let row = rows.first(where: { $0.id == id }), let index = model.rows.firstIndex(where: { $0.id == id }) {
                model.rows[index] = row
                model.detail = id
            } else if id == nil {
                model.rows = rows
                model.detail = ""
            }
            model.notice = ""
        } catch {
            guard requestID == request, original == route, !Task.isCancelled else { return }
            model.notice = error.localizedDescription
            if id == nil { model.rows = [] }
        }
    }
}
