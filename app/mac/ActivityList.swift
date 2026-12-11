import SwiftUI

struct ActivityRow: Identifiable {
    let id: String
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
        let millis = (item["time"] as? NSNumber)?.int64Value ?? 0
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        return ActivityRow(id: id, time: stamp.string(from: date),
                           sourceKind: item["sourceKind"] as? String ?? "mac",
                           source: item["source"] as? String ?? "",
                           action: action, result: item["result"] as? String ?? "")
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
        case "media.delete", "trash.put": return "移入回收站"
        case "trash.restore": return "恢复文件"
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "web.camera")
                    .foregroundStyle(Color.primary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(StationL10n.text("摄像头"))
                    Text(StationL10n.text("拍照需要手机端确认。当前版本仅能查看接口信息。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button(StationL10n.text("查看摄像头信息")) { Task { await loadCameras() } }
                    .buttonStyle(.bordered)
                    .disabled(!station.mcp.requestAvailable)
            }
            if !model.cameraNote.isEmpty {
                Text(model.cameraNote).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 30)
            }
        }
        .padding(10)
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

struct ActivityList: View {
    @ObservedObject var station: Station
    @ObservedObject var model: ActivityListModel

    @StationViewState private var expanded = false
    @StationViewState private var loading = false
    @StationViewState private var requestID = UUID()

    private var route: WorkstationReadRoute { station.workstationReadRoute }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(StationL10n.text("活动记录")).stationFont(size: 17, weight: .semibold)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if route.available {
                    Button { Task { await reload(id: nil) } } label: {
                        Label(StationL10n.text("刷新"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .tint(StationPalette.secondaryInk)
                    .disabled(loading)
                }
            }
            Divider()
            if !route.available || model.rows.isEmpty {
                Label {
                    Text(emptyMessage)
                        .stationFont(size: 13)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "clock").accessibilityHidden(true) }
                .foregroundStyle(StationPalette.secondaryInk)
                .padding(.vertical, 8)
            } else {
                ForEach(model.rows.prefix(expanded ? model.rows.count : 4)) { row in
                    Button {
                        if model.detail == row.id { model.detail = "" }
                        else { Task { await reload(id: row.id) } }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: row.sourceKind == "ai" ? "sparkles" : row.sourceKind == "person" ? "person" : "laptopcomputer")
                                .foregroundStyle(StationPalette.secondaryInk).frame(width: 20).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(StationL10n.text(row.actionTitle)).stationFont(size: 14, weight: .medium)
                                let source = row.source.isEmpty || row.source == kind(row.sourceKind) ? kind(row.sourceKind) : kind(row.sourceKind) + " · " + row.source
                                Text(source + " · " + row.resultText).stationFont(size: 12).foregroundStyle(StationPalette.secondaryInk)
                            }
                            Spacer(minLength: 4)
                            Text(row.time).stationFont(size: 12).monospacedDigit().foregroundStyle(StationPalette.secondaryInk)
                        }
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFadeStyle())
                    .background { HoverWash(radius: 6) }
                    if model.detail == row.id {
                        Text(StationL10n.format("回执 {0}", row.id)).font(.caption.monospaced())
                            .textSelection(.enabled).padding(.leading, 32)
                    }
                    Divider()
                }
                if !model.notice.isEmpty { Text(StationL10n.text(model.notice)).font(.caption).foregroundStyle(StationPalette.secondaryInk) }
                if model.rows.count > 4 {
                    Button(StationL10n.text(expanded ? "收起记录" : "展开全部记录")) { expanded.toggle() }
                        .buttonStyle(.borderless)
                        .tint(StationPalette.secondaryInk)
                }
            }
        }
        .task(id: route) {
            model.rows = []
            model.detail = ""
            model.notice = ""
            expanded = false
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
            let rows = items.compactMap(ActivityRow.receipt)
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
