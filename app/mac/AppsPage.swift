import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PhoneApp: Identifiable {
    let package: String
    let label: String
    let system: Bool
    let enabled: Bool?
    let bytes: Int64?
    let lastUsed: Int64?
    var icon: Data?
    var id: String { package }
    init?(_ row: [String: Any]) {
        guard let pkg = row["package"] as? String, !pkg.isEmpty else { return nil }
        package = pkg; label = row["label"] as? String ?? pkg; system = row["system"] as? Bool ?? true
        enabled = row["enabled"] as? Bool
        bytes = (row["bytes"] as? NSNumber)?.int64Value
        lastUsed = (row["lastUsed"] as? NSNumber)?.int64Value
        icon = (row["icon"] as? String).flatMap { Data(base64Encoded: $0) }
    }
}

@MainActor
final class AppGroups: ObservableObject {
    @Published private(set) var members: [String: [String]]
    var names: [String] { members.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        members = defaults.dictionary(forKey: "phoneAppGroups") as? [String: [String]] ?? [:]
    }
    func save(_ name: String, _ packages: Set<String>) {
        members[name] = packages.sorted()
        defaults.set(members, forKey: "phoneAppGroups")
    }
    func toggle(_ package: String, in name: String) {
        var set = Set(members[name] ?? [])
        if set.contains(package) { set.remove(package) } else { set.insert(package) }
        save(name, set)
    }
    func remove(_ name: String) {
        members.removeValue(forKey: name)
        defaults.set(members, forKey: "phoneAppGroups")
    }
}

struct AppsPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var groups: AppGroups
    @ObservedObject private var catalog: LibraryStore<String, [PhoneApp]>
    @ObservedObject private var iconShelf: LibraryShelf<Data>
    private let route: WorkstationReadRoute
    @StationViewState private var iconPages: Set<[String]> = []
    @StationViewState private var query = ""
    @StationViewState private var scope: String
    @StationViewState private var order: String
    @StationViewState private var notice = ""
    @StationViewState private var detail: PhoneApp?
    @StationViewState private var editor: GroupDraft?
    @StationViewState private var command: AppCommand?
    @StationViewState private var busy = false
    @StationViewState private var removeGroup = false

    private struct GroupDraft: Identifiable { let id = UUID(); let name: String?; var seed: String? = nil }
    private struct AppCommand: Identifiable {
        let id = UUID()
        let app: PhoneApp
        let title: String
        let mode: String
        let enable: Bool?
        var impact: String {
            if enable != nil { return "通过 Shizuku 更改此应用在手机上的启用状态。" }
            return mode == "standard" ? "下一步在手机的系统弹窗中确认卸载。" : "手机将直接卸载此应用及其数据。"
        }
    }

    init(station: Station) {
        self.station = station
        groups = station.appGroups
        route = station.workstationReadRoute
        catalog = station.library.apps
        iconShelf = station.library.appIcons
        var initialScope = station.library.appsScope
        if initialScope.hasPrefix("group/"), station.appGroups.members[String(initialScope.dropFirst(6))] == nil {
            initialScope = "user"
        }
        if initialScope != station.library.appsScope { station.library.appsScope = initialScope }
        _scope = State(initialValue: initialScope)
        _order = State(initialValue: station.library.appsOrder)
    }
    private var slot: LibraryStore<String, [PhoneApp]>.Slot { catalog.slot("list", owner: route.cacheKey) }
    private var apps: [PhoneApp] { slot.value ?? [] }
    private var loading: Bool { route.available && slot.value == nil && slot.failure.isEmpty }
    private var error: String { slot.blockingFailure }
    private var group: String? { scope.hasPrefix("group/") ? String(scope.dropFirst(6)) : nil }
    private var visible: [PhoneApp] {
        let packages = group.flatMap { groups.members[$0] }.map(Set.init)
        return apps.filter {
            (packages?.contains($0.id) ?? (scope == "system" ? $0.system : !$0.system)) &&
            (query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.package.localizedCaseInsensitiveContains(query))
        }.sorted {
            if order == "size", $0.bytes != $1.bytes { return ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            if order == "used", $0.lastUsed != $1.lastUsed { return ($0.lastUsed ?? -1) > ($1.lastUsed ?? -1) }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    scopePill(title: "我的应用", tag: "user", symbol: nil)
                    scopePill(title: "系统应用", tag: "system", symbol: nil)
                }
                Spacer(minLength: 4)
                LibrarySearch(prompt: "搜索应用或包名", text: $query).frame(maxWidth: 220)
                Menu {
                    Picker(StationL10n.text("排序"), selection: $order) {
                        Text(StationL10n.text("名称")).tag("name")
                        Text(StationL10n.text("安装包大小")).tag("size")
                        Text(StationL10n.text("最近使用")).tag("used")
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(StationL10n.text("排序"))
                    .accessibilityLabel(StationL10n.text("排序"))
                if slot.refreshing { ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新")) }
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { loadApps(force: true) }.disabled(!route.available || busy)
            }
            if !groups.names.isEmpty {
                HStack(spacing: 6) {
                    Text(StationL10n.text("桌面分组")).font(.callout).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(groups.names, id: \.self) { name in
                                scopePill(title: name, tag: "group/" + name, symbol: "square.grid.2x2", translate: false)
                            }
                        }
                    }
                }
            }
            VStack(spacing: 0) {
                if let group {
                    HStack(spacing: 10) {
                        Label(group, systemImage: "square.grid.2x2").font(.headline)
                        Text(StationL10n.format("{0} 个应用", String(groups.members[group]?.count ?? 0)))
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(StationL10n.text("编辑分组")) { editor = GroupDraft(name: group) }.controlSize(.small)
                        Button(StationL10n.text("固定到手机桌面…")) { pin(group) }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                            .disabled(!route.available || loading || busy)
                        LibraryButton(title: "移除分组", symbol: "trash", iconOnly: true) { removeGroup = true }.controlSize(.small)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .disabled(loading || busy)
                    Divider()
                }
                appList
                Divider()
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    if route.available && !loading && error.isEmpty { Text(StationL10n.format("{0} 个应用", String(visible.count))).foregroundStyle(.secondary) }
                    Spacer()
                    LibraryButton(title: "新建分组", symbol: "folder.badge.plus") { editor = GroupDraft(name: nil) }
                        .disabled(!route.available || apps.isEmpty || busy)
                    LibraryButton(title: "选择 APK…", symbol: "plus") { chooseAPK() }.disabled(!route.available || busy)
                }.font(.callout).padding(.horizontal, 12).frame(minHeight: 42)
            }.librarySurface()
            if let item = station.transfers.items.first(where: { $0.id == station.pendingAPK }), let path = FileShare.phoneDownload(item.name) {
                HStack {
                    Text(item.name).lineLimit(1); Spacer()
                    if item.state == .failed { Button(StationL10n.text("重试传送")) { station.transfers.retry(item.id) } }
                    else if item.state == .sending || item.state == .queued { ProgressView(value: Double(item.sent), total: max(1, Double(item.total))).frame(width: 90) }
                    Button(StationL10n.text("安装已传到手机的 APK")) { install(path) }.disabled(item.state != .done || busy || !route.available || station.pendingAPKRoute != route)
                }
            }
            if !slot.refreshFailure.isEmpty { Text(StationL10n.text(slot.refreshFailure)).foregroundStyle(StationPalette.caution).textSelection(.enabled) }
            if !notice.isEmpty { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
            StationOperationFeedback(station: station)
        }
        .libraryPageInsets()
        .onChange(of: scope) { _, next in station.library.appsScope = next }
        .onChange(of: order) { _, next in station.library.appsOrder = next }
        .task { loadApps(force: false) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard route.available, let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in acceptAPK(url) } }
            }
            return true
        }
        .sheet(item: $detail) { app in appDetail(app) }
        .sheet(item: $editor) { draft in
            AppGroupEditor(apps: apps, groups: groups, existing: draft.name, seed: draft.seed) { scope = "group/" + $0; query = "" }
        }
        .alert(StationL10n.text(command?.title ?? "确定"), isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }), presenting: command) { value in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("继续"), role: value.enable == true ? nil : .destructive) { execute(value) }
        } message: { Text($0.app.label + "\n" + StationL10n.text($0.impact)) }
        .alert(StationL10n.text("移除 Mac 上的分组？"), isPresented: $removeGroup) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移除分组"), role: .destructive) { if let group { scope = "user"; groups.remove(group) } }
        } message: { Text(StationL10n.text("已固定的桌面入口可在手机桌面上移除。")) }
    }
    @ViewBuilder private var appList: some View {
        if !route.available { LibraryConnection(station: station, detail: "连接后自动显示手机上的应用。") }
        else if loading { LibraryMessage(symbol: "square.grid.2x2", title: "正在读取手机应用", loading: true) }
        else if !error.isEmpty { LibraryReadError(station: station, message: error) { loadApps(force: true) } }
        else if visible.isEmpty {
            LibraryMessage(symbol: "square.grid.2x2", title: query.isEmpty ? "这个列表里没有应用" : "没有匹配的应用",
                           actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }
        } else {
            let rows = visible
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 175, maximum: 330), spacing: 8)], alignment: .leading, spacing: 5) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, app in
                        Button { detail = app } label: {
                            HStack(spacing: 10) {
                                appIcon(app, size: 40)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(app.label).fontWeight(.medium).lineLimit(1)
                                    Text(app.enabled == false ? StationL10n.text("已停用") : app.bytes.map(TransferBytes.text) ?? "—")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.padding(9).contentShape(Rectangle()).background { HoverWash(radius: 7) }
                        }.buttonStyle(.plain).help(app.package)
                            .task(id: app.package) {
                                // Fetch a bounded group when its first visible cell appears.
                                let start = index / 8 * 8
                                await loadIcons(rows[start..<min(rows.count, start + 8)].map(\.package))
                            }
                            .contextMenu { manageActions(app) }
                    }
                }.padding(8)
            }
        }
    }
    private func appIcon(_ app: PhoneApp, size: CGFloat) -> some View {
        Group {
            if let data = app.icon ?? iconShelf.value(app.id, owner: route.cacheKey), let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").resizable().scaledToFit().padding(size * 0.18).foregroundStyle(.secondary)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
    private func scopePill(title: String, tag: String, symbol: String?, translate: Bool = true) -> some View {
        let active = scope == tag
        return Button { scope = tag } label: {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.caption) }
                Text(translate ? StationL10n.text(title) : title).lineLimit(1)
            }
            .font(.system(size: 13, weight: active ? .medium : .regular))
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(active ? Color.primary.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .background { if !active { HoverWash(radius: 7) } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
    private func appDetail(_ app: PhoneApp) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                appIcon(app, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(app.label).font(.title2.bold()).lineLimit(1)
                        if app.enabled == false {
                            Text(StationL10n.text("已停用"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(StationPalette.caution)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(StationPalette.caution.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(app.package).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Divider()
            LabeledContent(StationL10n.text("安装包大小"), value: app.bytes.map(TransferBytes.text) ?? "—")
            LabeledContent(StationL10n.text("最近使用"), value: app.lastUsed.map { Date(timeIntervalSince1970: Double($0) / 1000).formatted() } ?? StationL10n.text("暂无使用记录"))
            if app.system {
                Label(StationL10n.text("系统应用只读"), systemImage: "lock").foregroundStyle(.secondary)
            } else {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button(StationL10n.text("在手机上确认卸载…")) { ask(app, "卸载应用？", "standard") }.disabled(busy)
                        if app.enabled != false {
                            Button(StationL10n.text("停用 · Shizuku…")) { ask(app, "停用应用？", "enhanced", false) }.disabled(busy)
                        }
                        if app.enabled != true {
                            Button(StationL10n.text("启用 · Shizuku…")) { ask(app, "启用应用？", "enhanced", true) }.disabled(busy)
                        }
                    }
                    Button(StationL10n.text("静默卸载 · Shizuku…"), role: .destructive) { ask(app, "静默卸载应用？", "enhanced") }.disabled(busy)
                }
            }
            Divider()
            HStack {
                Menu {
                    groupMenuItems(for: app)
                } label: {
                    Label(StationL10n.text("桌面分组"), systemImage: "square.grid.2x2")
                }.fixedSize().disabled(busy)
                Spacer()
                Button(StationL10n.text("完成")) { detail = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 440)
    }
    @ViewBuilder private func groupMenuItems(for app: PhoneApp) -> some View {
        ForEach(groups.names, id: \.self) { name in
            let included = groups.members[name]?.contains(app.id) == true
            Button { groups.toggle(app.id, in: name) } label: {
                if included { Label(name, systemImage: "checkmark") } else { Text(name) }
            }
        }
        if !groups.names.isEmpty { Divider() }
        Button(StationL10n.text("新建分组…")) {
            detail = nil
            editor = GroupDraft(name: nil, seed: app.id)
        }
    }
    @ViewBuilder private func manageActions(_ app: PhoneApp) -> some View {
        Menu(StationL10n.text("桌面分组")) { groupMenuItems(for: app) }
        Divider()
        if !app.system {
            Button(StationL10n.text("在手机上确认卸载…")) { ask(app, "卸载应用？", "standard") }
            if app.enabled != false {
                Button(StationL10n.text("停用 · Shizuku…")) { ask(app, "停用应用？", "enhanced", false) }
            }
            if app.enabled != true {
                Button(StationL10n.text("启用 · Shizuku…")) { ask(app, "启用应用？", "enhanced", true) }
            }
            Button(StationL10n.text("静默卸载 · Shizuku…"), role: .destructive) { ask(app, "静默卸载应用？", "enhanced") }
        } else { Text(StationL10n.text("系统应用只读")) }
    }
    private func ask(_ app: PhoneApp, _ title: String, _ mode: String, _ enable: Bool? = nil) {
        detail = nil
        command = AppCommand(app: app, title: title, mode: mode, enable: enable)
    }
    private func loadApps(force: Bool) {
        guard route.available else { return }
        let owner = route.cacheKey
        let session = route
        let reader = station
        let fetch: @MainActor () async throws -> [PhoneApp] = {
            var result: [PhoneApp] = []
            var offset = 0
            repeat {
                let page = try await reader.libraryCall(session, "apps_list", ["icons": "none", "offset": offset, "limit": 400])
                guard let rows = page["apps"] as? [[String: Any]], page["listed"] as? Bool != false else {
                    throw ClipboardRPC.Failure(message: "手机没有返回应用列表，请检查手机版本。")
                }
                result.append(contentsOf: rows.compactMap(PhoneApp.init))
                offset += rows.count
                if rows.isEmpty || page["hasMore"] as? Bool != true { break }
            } while !Task.isCancelled
            try Task.checkCancellation()
            var seen = Set<String>()
            return result.filter { seen.insert($0.id).inserted }
        }
        if force { catalog.reload("list", owner: owner, session: session, fetch: fetch) }
        else { catalog.ensure("list", owner: owner, session: session, fetch: fetch) }
    }
    private func loadIcons(_ packages: [String]) async {
        // Older phones include icons in the initial reply.
        let owner = route.cacheKey
        let wanted = packages.filter { pkg in iconShelf.value(pkg, owner: owner) == nil && apps.first(where: { $0.id == pkg })?.icon == nil }
        guard !wanted.isEmpty, iconPages.insert(wanted).inserted else { return }
        do {
            let page = try await station.libraryCall(route, "apps_list", ["packages": wanted, "icons": "selected", "limit": 8])
            var found: [String: Data] = [:]
            for app in (page["apps"] as? [[String: Any]] ?? []).compactMap(PhoneApp.init) where wanted.contains(app.id) {
                if let icon = app.icon { found[app.id] = icon }
            }
            iconShelf.merge(found, owner: owner)
        } catch { iconPages.remove(wanted) }
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; notice = ""
        Task {
            defer { busy = false }
            do { try await work() }
            catch { if !(error is CancellationError) { notice = StationL10n.text(error.localizedDescription) } }
        }
    }
    private func execute(_ value: AppCommand) {
        run {
            var args: [String: Any] = ["package": value.app.id, "mode": value.mode, "confirm": true]
            if let enabled = value.enable { args["enabled"] = enabled }
            let result = try await station.libraryCall(route, value.enable == nil ? "apps_uninstall" : "apps_set_enabled", args)
            guard let id = result["id"] as? String else { throw ClipboardRPC.Failure(message: "请刷新并核实操作结果") }
            notice = StationL10n.format(value.mode == "standard" ? "请在手机上确认卸载，回执 {0}" : "操作已提交，回执 {0}", id)
            loadApps(force: true)
        }
    }
    private func pin(_ name: String) {
        let packages = groups.members[name] ?? []
        guard (1...32).contains(packages.count) else { notice = StationL10n.text("分组需要名称和 1 至 32 个应用"); return }
        run {
            let result = try await station.libraryCall(route, "apps_pin_group", ["title": name, "packages": packages])
            switch result["state"] as? String {
            case "requested": notice = StationL10n.text("请在手机桌面确认添加分组入口。")
            case "updated": notice = StationL10n.text("已更新手机桌面的分组入口。")
            default: throw ClipboardRPC.Failure(message: "手机未确认固定请求")
            }
        }
    }
    private func chooseAPK() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .data]
        if panel.runModal() == .OK, let url = panel.url { acceptAPK(url) }
    }
    private func acceptAPK(_ url: URL) {
        guard url.pathExtension.lowercased() == "apk", route == station.workstationReadRoute else { return }
        station.pendingAPK = station.acceptDroppedFile(url); station.pendingAPKRoute = route
    }
    private func install(_ path: String) {
        run {
            let result = try await station.libraryCall(route, "app_install", ["path": path], timeout: 90)
            if let exit = result["exitCode"] as? NSNumber, exit.intValue != 0 { throw ClipboardRPC.Failure(message: "安装失败，请检查手机提示") }
            notice = StationL10n.text("已提交安装，请核实手机上的结果。")
            station.pendingAPK = nil
            loadApps(force: true)
        }
    }
}

private struct AppGroupEditor: View {
    let apps: [PhoneApp]
    @ObservedObject var groups: AppGroups
    let existing: String?
    let saved: (String) -> Void
    @StationViewState private var name: String
    @StationViewState private var selected: Set<String>
    @StationViewState private var query = ""
    @Environment(\.dismiss) private var dismiss

    init(apps: [PhoneApp], groups: AppGroups, existing: String?, seed: String? = nil, saved: @escaping (String) -> Void) {
        self.apps = apps; self.groups = groups; self.existing = existing; self.saved = saved
        _name = State(initialValue: existing ?? "")
        var initial = Set(existing.flatMap { groups.members[$0] } ?? [])
        if let seed { initial.insert(seed) }
        _selected = State(initialValue: initial)
    }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(StationL10n.text(existing == nil ? "新建应用分组" : "编辑分组")).font(.title3.bold())
            TextField(StationL10n.text("分组名称"), text: $name).disabled(existing != nil)
            LibrarySearch(prompt: "搜索应用或包名", text: $query)
            List {
                ForEach(apps.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }) { app in
                    Toggle(isOn: Binding(get: { selected.contains(app.id) }, set: {
                        if $0 { selected.insert(app.id) } else { selected.remove(app.id) }
                    })) { HStack { Text(app.label); Spacer(); Text(app.package).font(.caption).foregroundStyle(.secondary).lineLimit(1) } }
                }
                ForEach(selected.subtracting(apps.map(\.id)).sorted(), id: \.self) { id in
                    Toggle(id, isOn: Binding(get: { selected.contains(id) }, set: { if !$0 { selected.remove(id) } }))
                }
            }
            HStack {
                Text(StationL10n.format("已选 {0} 项", String(selected.count))).foregroundStyle(.secondary); Spacer()
                Button(StationL10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(StationL10n.text("保存分组")) { groups.save(trimmed, selected); saved(trimmed); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || trimmed.utf16.count > 40 || selected.isEmpty || (existing == nil && groups.members[trimmed] != nil))
            }
        }.padding(20).frame(width: 430, height: 450)
    }
}
