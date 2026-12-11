import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppListModel: ObservableObject {
    @Published var apps: [PhoneApp] = []
    @Published var notice = ""
    @Published var usageNote = ""
    @Published var confirm: String?
    @Published var pendingTransfer: UUID?
}

struct PhoneApp: Identifiable {
    let package: String
    let label: String
    let system: Bool
    let bytes: Int64?
    let lastUsed: Int64?
    let icon: Data?
    var id: String { package }
}

struct AppsPage: View {
    @ObservedObject var station: Station
    @ObservedObject var model: AppListModel

    private var ready: Bool {
        station.mcp.requestAvailable && !station.mcp.endpoint.isEmpty && !station.mcp.token.isEmpty
    }

    private var pendingAPK: TransferQueue.Item? {
        station.transfers.items.first { $0.id == model.pendingTransfer }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(StationL10n.text("刷新")) { Task { await reload() } }
                    .buttonStyle(.plain)
                    .stationFont(size: 13)
                    .foregroundStyle(.secondary)
                if let item = pendingAPK, let path = FileShare.phoneDownload(item.name) {
                    Button(StationL10n.text("安装已传到手机的 APK")) { Task { await install(path) } }
                        .buttonStyle(.bordered)
                        .disabled(!ready || item.state != .done)
                    Text(path).font(.caption).lineLimit(1)
                }
            }
            Text(StationL10n.text("系统应用只读。标准模式卸载打开系统确认，增强模式才静默卸载和停用。用量拿不到就留空。拖入的 APK 走现有传送队列，再安装手机上的那份。还没有在这台手机上验证。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.usageNote.isEmpty {
                Text(model.usageNote).font(.caption).foregroundStyle(.secondary)
            }
            if model.apps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(StationL10n.text(model.notice.isEmpty ? "还没有应用列表" : model.notice))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.apps) { app in
                            row(app)
                            if app.id != model.apps.last?.id {
                                StationRows.groupDivider
                            }
                        }
                    }
                }
            }
            if !model.notice.isEmpty, !model.apps.isEmpty {
                Text(model.notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await reload() }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension.lowercased() == "apk" else { return }
                Task { @MainActor in
                    model.pendingTransfer = station.acceptDroppedFile(url)
                }
            }
            return true
        }
    }

    private func row(_ app: PhoneApp) -> some View {
        HStack(alignment: .center, spacing: 10) {
            icon(app.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.label).lineLimit(1)
                Text(app.package).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(detail(app)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if app.system {
                Text(StationL10n.text("只读")).font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    Button(StationL10n.text(model.confirm == "standard:\(app.package)" ? "再点一次，打开系统卸载" : "卸载")) {
                        confirm("standard:\(app.package)") { Task { await uninstall(app.package, "standard") } }
                    }.buttonStyle(.bordered).controlSize(.small)
                    Button(StationL10n.text(model.confirm == "enhanced:\(app.package)" ? "再点一次，静默卸载" : "增强模式卸载")) {
                        confirm("enhanced:\(app.package)") { Task { await uninstall(app.package, "enhanced") } }
                    }.buttonStyle(.bordered).controlSize(.small)
                    Button(StationL10n.text(model.confirm == "disable:\(app.package)" ? "再点一次，停用" : "停用")) {
                        confirm("disable:\(app.package)") { Task { await setEnabled(app.package, false) } }
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func icon(_ data: Data?) -> some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app").foregroundStyle(.secondary)
            }
        }
        .frame(width: 28, height: 28)
    }

    private func detail(_ app: PhoneApp) -> String {
        let size = app.bytes.map { TransferBytes.text($0) } ?? StationL10n.text("占用未知")
        let used = app.lastUsed.map { date($0) } ?? StationL10n.text("用量未授权，留空")
        return "\(size) · \(used)"
    }

    private func date(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    private func confirm(_ key: String, _ action: () -> Void) {
        if model.confirm == key {
            model.confirm = nil
            action()
        } else {
            model.confirm = key
        }
    }

    private func reload() async {
        guard ready else {
            model.notice = StationL10n.text("连上手机后可以看应用")
            return
        }
        do {
            let listed = try await call("apps_list", [:], 40)
            model.usageNote = listed["usageNote"] as? String ?? ""
            model.apps = ((listed["apps"] as? [[String: Any]]) ?? []).compactMap { row in
                guard let package = row["package"] as? String else { return nil }
                let icon = (row["icon"] as? String).flatMap { Data(base64Encoded: $0) }
                return PhoneApp(package: package, label: row["label"] as? String ?? package,
                                 system: row["system"] as? Bool ?? false,
                                 bytes: (row["bytes"] as? NSNumber)?.int64Value,
                                 lastUsed: (row["lastUsed"] as? NSNumber)?.int64Value,
                                 icon: icon)
            }
            if model.apps.isEmpty { model.notice = StationL10n.text("手机没有返回应用") }
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func uninstall(_ package: String, _ mode: String) async {
        do {
            let result = try await call("apps_uninstall", ["package": package, "mode": mode, "confirm": true], 40)
            model.notice = receipt(result, mode == "enhanced" ? "已提交静默卸载" : "已打开系统卸载确认")
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func setEnabled(_ package: String, _ enabled: Bool) async {
        do {
            let result = try await call("apps_set_enabled",
                                         ["package": package, "enabled": enabled, "mode": "enhanced", "confirm": true], 40)
            model.notice = receipt(result, enabled ? "已提交启用" : "已提交停用")
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func install(_ path: String) async {
        do {
            let result = try await call("app_install", ["path": path], 60)
            model.notice = receipt(result, "已沿用现有安装路径提交")
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func receipt(_ result: [String: Any], _ fallback: String) -> String {
        let id = (result["id"] as? String) ?? (result["jobId"] as? String) ?? (result["operationId"] as? String) ?? ""
        if id.isEmpty { return StationL10n.text(fallback) + "。" }
        return StationL10n.format("{0}，回执 {1}。", StationL10n.text(fallback), id)
    }

    private func call(_ name: String, _ arguments: [String: Any], _ timeout: TimeInterval) async throws -> [String: Any] {
        let data = try await ClipboardRPC.call(endpoint: station.mcp.endpoint, token: station.mcp.token,
                                                name: name, arguments: arguments, timeout: timeout)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
