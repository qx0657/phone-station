import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PhoneApp: Identifiable {
    let package: String
    let label: String
    let system: Bool
    var enabled: Bool?
    let bytes: Int64?
    let lastUsed: Int64?
    var icon: Data?
    var version: Int64
    var updated: Bool
    var guardReason: String
    var id: String { package }

    init?(_ row: [String: Any]) {
        guard let pkg = row["package"] as? String, !pkg.isEmpty else { return nil }
        package = pkg
        label = row["label"] as? String ?? pkg
        system = row["system"] as? Bool ?? true
        enabled = row["enabled"] as? Bool
        bytes = (row["bytes"] as? NSNumber)?.int64Value
        lastUsed = (row["lastUsed"] as? NSNumber)?.int64Value
        icon = (row["icon"] as? String).flatMap { Data(base64Encoded: $0) }
        version = (row["version"] as? NSNumber)?.int64Value ?? 0
        updated = row["updated"] as? Bool ?? false
        guardReason = row["guardReason"] as? String ?? ""
    }

    init(_ entry: AppListEntry) {
        package = entry.package
        label = entry.label
        system = entry.system
        enabled = entry.enabled
        bytes = entry.bytes
        lastUsed = entry.lastUsed
        icon = nil
        version = entry.version
        updated = entry.updated
        guardReason = entry.guardReason
    }

    var entry: AppListEntry {
        AppListEntry(package: package, label: label, system: system, enabled: enabled, bytes: bytes,
                     lastUsed: lastUsed, version: version, updated: updated, guardReason: guardReason)
    }
}

@MainActor
final class AppGroups: ObservableObject {
    @Published private(set) var members: [String: [String]]
    var names: [String] { members.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    private var pinned: Set<String>
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        members = defaults.dictionary(forKey: "phoneAppGroups") as? [String: [String]] ?? [:]
        pinned = Set(defaults.stringArray(forKey: "phoneAppGroupsPinned") ?? [])
    }
    func isPinned(_ name: String) -> Bool { pinned.contains(name) }
    func markPinned(_ name: String) {
        guard members[name] != nil else { return }
        pinned.insert(name)
        defaults.set(pinned.sorted(), forKey: "phoneAppGroupsPinned")
    }
    func save(_ name: String, _ packages: Set<String>) {
        members[name] = packages.sorted()
        defaults.set(members, forKey: "phoneAppGroups")
    }
    @discardableResult
    func apply(_ suggestions: [AIAppGroup], checked: Set<String>, installed: Set<String>) -> Int {
        var updated = members
        var changed = 0
        for suggestion in suggestions where checked.contains(suggestion.name) {
            let existing = Set(updated[suggestion.name] ?? [])
            let additions = installed.intersection(suggestion.packages).subtracting(existing)
            guard !additions.isEmpty else { continue }
            updated[suggestion.name] = existing.union(additions).sorted()
            changed += 1
        }
        if changed > 0 {
            members = updated
            defaults.set(updated, forKey: "phoneAppGroups")
        }
        return changed
    }
    func toggle(_ package: String, in name: String) {
        var set = Set(members[name] ?? [])
        if set.contains(package) { set.remove(package) } else { set.insert(package) }
        save(name, set)
    }
    func remove(_ name: String) {
        members.removeValue(forKey: name)
        pinned.remove(name)
        defaults.set(members, forKey: "phoneAppGroups")
        defaults.set(pinned.sorted(), forKey: "phoneAppGroupsPinned")
    }
}

struct AppsPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var groups: AppGroups
    @ObservedObject private var catalog: LibraryStore<String, [PhoneApp]>
    @ObservedObject private var icons: AppImageCache
    private let route: WorkstationReadRoute
    @StationViewState private var query = ""
    @StationViewState private var scope: String
    @StationViewState private var order: String
    @StationViewState private var notice = ""
    @StationViewState private var detail: PhoneApp?
    @StationViewState private var editor: GroupDraft?
    @StationViewState private var grouping: SmartGroupInput?
    @StationViewState private var command: AppCommand?
    @StationViewState private var working: Set<String> = []
    @StationViewState private var removeGroup = false
    @StationViewState private var shellReady = false
    @StationViewState private var shellReason = "需要已授权的 Shizuku"
    @StationViewState private var installFailed = false
    @StationViewState private var iconEpoch = 0

    private struct GroupDraft: Identifiable { let id = UUID(); let name: String?; var seed: String? = nil }
    private struct AppCommand: Identifiable {
        enum Kind { case freeze, stop, clear, uninstall, uninstallUpdates }
        let id = UUID()
        let app: PhoneApp
        let title: String
        let impact: String
        let kind: Kind
    }

    init(station: Station) {
        self.station = station
        groups = station.appGroups
        route = station.workstationReadRoute
        catalog = station.library.apps
        icons = station.library.appImages
        var initialScope = station.library.appsScope
        if initialScope.hasPrefix("group/"), station.appGroups.members[String(initialScope.dropFirst(6))] == nil {
            initialScope = "user"
        }
        if initialScope != station.library.appsScope { station.library.appsScope = initialScope }
        _scope = State(initialValue: initialScope)
        _order = State(initialValue: station.library.appsOrder)
        let capturedRoute = route
        station.library.appImages.fetch = { packages in
            let page = try await station.libraryCall(capturedRoute, "apps_list", [
                "packages": packages, "icons": "selected", "limit": min(32, max(1, packages.count))
            ])
            var found: [String: Data] = [:]
            for row in page["apps"] as? [[String: Any]] ?? [] {
                guard let pkg = row["package"] as? String, packages.contains(pkg),
                      let encoded = row["icon"] as? String,
                      let data = Data(base64Encoded: encoded), data.count >= 8 else { continue }
                found[pkg] = data
            }
            return found
        }
    }

    private var slot: LibraryStore<String, [PhoneApp]>.Slot { catalog.slot("list", owner: route.cacheKey) }
    private var apps: [PhoneApp] { slot.value ?? [] }
    private var loading: Bool { route.available && slot.value == nil && slot.failure.isEmpty }
    private var error: String { slot.blockingFailure }
    private var group: String? { scope.hasPrefix("group/") ? String(scope.dropFirst(6)) : nil }
    private var listKey: AppListCacheKey { AppListCacheKey(endpoint: route.cacheKey.endpoint, device: route.cacheKey.device ?? "") }
    private var pendingItem: TransferQueue.Item? { station.transfers.items.first { $0.id == station.pendingAPK } }
    private var installing: Bool { station.library.installingAPK != nil && station.library.installingAPK == station.pendingAPK }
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
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { loadApps(force: true) }.disabled(!route.available)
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
                            .disabled(!route.available || loading || working.contains("pin:" + group))
                        LibraryButton(title: "移除分组", symbol: "trash", iconOnly: true) { removeGroup = true }.controlSize(.small)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    Divider()
                }
                appList.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack {
                    if route.available && !loading && error.isEmpty { Text(StationL10n.format("{0} 个应用", String(visible.count))).foregroundStyle(.secondary) }
                    Spacer()
                    if scope == "user" {
                        LibraryButton(title: "智能分组", symbol: "sparkles") {
                            guard let provider = station.configuredAI() else { return }
                            grouping = SmartGroupInput(provider: provider, apps: apps.filter { !$0.system }.map {
                                AIAppInfo(label: $0.label, package: $0.package, system: $0.system)
                            })
                        }
                        .disabled(station.aiProvider.active != nil && (!route.available || !apps.contains { !$0.system }))
                    }
                    LibraryButton(title: "新建分组", symbol: "folder.badge.plus") { editor = GroupDraft(name: nil) }
                        .disabled(!route.available || apps.isEmpty)
                    LibraryButton(title: "安装 APK", symbol: "plus") { chooseAPK() }.disabled(!route.available)
                }.font(.callout).padding(.horizontal, 12).frame(minHeight: 42)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .librarySurface()
            transferStatus
            if !slot.refreshFailure.isEmpty { Text(StationL10n.text(slot.refreshFailure)).foregroundStyle(StationPalette.caution).textSelection(.enabled) }
            if !notice.isEmpty { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
            StationOperationFeedback(station: station)
        }
        .libraryPageInsets()
        .onChange(of: scope) { _, next in station.library.appsScope = next }
        .onChange(of: order) { _, next in station.library.appsOrder = next }
        .onChange(of: pendingItem?.state) { _, state in
            guard state == .done, let item = pendingItem, let path = FileShare.phoneDownload(item.name) else { return }
            install(path)
        }
        .task {
            loadApps(force: false)
            await refreshShell()
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard route.available, let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in acceptAPK(url) } }
            }
            return true
        }
        .sheet(item: $detail) { app in appDetail(app) }
        .sheet(item: $grouping) { input in
            SmartGroupSheet(input: input, store: station.aiProvider, groups: groups) { suggestions, checked in
                guard station.workstationReadRoute == route else { return }
                let count = groups.apply(suggestions, checked: checked, installed: Set(apps.map(\.package)))
                notice = StationL10n.format("已更新 {0} 个分组。", String(count))
            }
        }
        .sheet(item: $editor) { draft in
            AppGroupEditor(apps: apps, groups: groups, existing: draft.name, seed: draft.seed) {
                scope = "group/" + $0
                query = ""
                if groups.isPinned($0) { pin($0) }
            }
        }
        .alert(StationL10n.text(command?.title ?? "确定"), isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }), presenting: command) { value in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("继续"), role: value.kind == .freeze ? nil : .destructive) { execute(value) }
        } message: { Text($0.app.label + "\n" + StationL10n.text($0.impact)) }
        .alert(StationL10n.text("移除 Mac 上的分组？"), isPresented: $removeGroup) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移除分组"), role: .destructive) { if let group { scope = "user"; groups.remove(group) } }
        } message: { Text(StationL10n.text("已固定的桌面入口可在手机桌面上移除。")) }
    }

    @ViewBuilder private var transferStatus: some View {
        if let item = pendingItem {
            HStack(spacing: 8) {
                Text(item.name).lineLimit(1)
                Spacer()
                switch item.state {
                case .queued, .sending:
                    let pct = Int((Double(item.sent) / Double(max(item.total, 1))) * 100)
                    Text(StationL10n.format("正在传送 {0}%", String(min(100, max(0, pct)))))
                        .foregroundStyle(.secondary).monospacedDigit()
                    ProgressView(value: Double(item.sent), total: max(1, Double(item.total))).frame(width: 90)
                case .done:
                    if installing { Text(StationL10n.text("正在安装…")).foregroundStyle(.secondary) }
                    else if installFailed, let path = FileShare.phoneDownload(item.name) {
                        Button(StationL10n.text("重试安装")) { install(path) }
                    }
                case .failed:
                    Text(transferFailure(item)).foregroundStyle(StationPalette.caution).lineLimit(2)
                    Button(StationL10n.text("重试传送")) { installFailed = false; station.transfers.retry(item.id) }
                case .cancelled:
                    Text(StationL10n.text("已取消")).foregroundStyle(.secondary)
                }
            }.font(.callout)
        }
    }

    @ViewBuilder private var appList: some View {
        if !route.available { LibraryConnection(station: station, detail: "连接后自动显示手机上的应用。") }
        else if loading { LibraryMessage(symbol: "square.grid.2x2", title: "正在读取手机应用", loading: true) }
        else if !error.isEmpty { LibraryReadError(station: station, message: error) { loadApps(force: true) } }
        else if visible.isEmpty {
            LibraryMessage(symbol: "square.grid.2x2", title: query.isEmpty ? "这个列表里没有应用" : "没有匹配的应用",
                           actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }
        } else {
            GeometryReader { geo in
                let columns = max(1, Int((geo.size.width + 8) / 183))
                let rows = stride(from: 0, to: visible.count, by: columns).map { start in
                    Array(visible[start..<min(visible.count, start + columns)])
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(rows, id: \.first?.id) { row in
                            HStack(spacing: 8) {
                                ForEach(row) { app in appCell(app) }
                                if row.count < columns { Spacer(minLength: 0) }
                            }
                        }
                    }.padding(8)
                }
            }
        }
    }

    private func appCell(_ app: PhoneApp) -> some View {
        Button { detail = fresh(app) } label: {
            HStack(spacing: 10) {
                appIcon(app, size: 40).opacity(app.enabled == false ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.label).fontWeight(.medium).lineLimit(1)
                    Text(caption(app))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(app.enabled == false ? StationPalette.caution : .secondary)
                }
                Spacer(minLength: 0)
            }.padding(9).contentShape(Rectangle()).background { HoverWash(radius: 7) }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(app.package)
        .task(id: app.package + "#" + String(app.version) + "#" + String(iconEpoch)) {
            icons.want(package: app.package, version: app.version, owner: route.cacheKey)
        }
        .contextMenu { manageActions(fresh(app)) }
    }

    private func caption(_ app: PhoneApp) -> String {
        if working.contains(app.id) { return StationL10n.text("正在处理") }
        if app.enabled == false { return StationL10n.text("已冻结") }
        return app.bytes.map(TransferBytes.text) ?? "—"
    }

    private func appIcon(_ app: PhoneApp, size: CGFloat) -> some View {
        Group {
            if let image = icons.image(package: app.package, version: app.version, owner: route.cacheKey) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay {
                        Image(systemName: "app.dashed").resizable().scaledToFit().padding(size * 0.22).foregroundStyle(.secondary)
                    }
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
        let current = fresh(app)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                appIcon(current, size: 56).opacity(current.enabled == false ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(current.label).font(.title2.bold()).lineLimit(1)
                        if current.enabled == false {
                            Text(StationL10n.text("已冻结"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(StationPalette.caution)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(StationPalette.caution.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(current.package).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Divider()
            LabeledContent(StationL10n.text("安装包大小"), value: current.bytes.map(TransferBytes.text) ?? "—")
            LabeledContent(StationL10n.text("最近使用"), value: current.lastUsed.map { Date(timeIntervalSince1970: Double($0) / 1000).formatted() } ?? StationL10n.text("暂无使用记录"))
            if !current.guardReason.isEmpty {
                Text(current.guardReason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if current.system && !current.updated {
                Text(StationL10n.text("系统应用不能整包卸载")).font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            manageButtons(current)
            Divider()
            HStack {
                Menu { groupMenuItems(for: current) } label: {
                    Label(StationL10n.text("桌面分组"), systemImage: "square.grid.2x2")
                }.fixedSize()
                Spacer()
                Button(StationL10n.text("完成")) { detail = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 460)
    }

    @ViewBuilder private func manageButtons(_ app: PhoneApp) -> some View {
        let busy = working.contains(app.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(StationL10n.text("打开")) { open(app) }.disabled(busy)
                if app.enabled == false {
                    Button(StationL10n.text("解冻")) { unfreeze(app) }.disabled(busy)
                } else if app.guardReason.isEmpty {
                    Button(StationL10n.text("冻结")) { ask(app, .freeze) }.disabled(busy)
                }
                if app.guardReason.isEmpty {
                    Button(StationL10n.text("强行停止")) { ask(app, .stop) }.disabled(busy)
                    Button(StationL10n.text("清除数据")) { ask(app, .clear) }.disabled(busy)
                }
            }
            if app.guardReason.isEmpty {
                if !app.system {
                    Button(StationL10n.text("卸载"), role: .destructive) { ask(app, .uninstall) }.disabled(busy)
                } else if app.updated {
                    Button(StationL10n.text("卸载更新"), role: .destructive) { ask(app, .uninstallUpdates) }.disabled(busy)
                }
            }
        }
    }

    @ViewBuilder private func groupMenuItems(for app: PhoneApp) -> some View {
        ForEach(groups.names, id: \.self) { name in
            let included = groups.members[name]?.contains(app.id) == true
            Button {
                groups.toggle(app.id, in: name)
                if groups.isPinned(name) { pin(name) }
            } label: {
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
        Button(StationL10n.text("打开")) { open(app) }
        if app.enabled == false {
            Button(StationL10n.text("解冻")) { unfreeze(app) }
        } else if app.guardReason.isEmpty {
            Button(StationL10n.text("冻结")) { ask(app, .freeze) }
        }
        if app.guardReason.isEmpty {
            Button(StationL10n.text("强行停止")) { ask(app, .stop) }
            Button(StationL10n.text("清除数据")) { ask(app, .clear) }
            if !app.system {
                Button(StationL10n.text("卸载"), role: .destructive) { ask(app, .uninstall) }
            } else if app.updated {
                Button(StationL10n.text("卸载更新"), role: .destructive) { ask(app, .uninstallUpdates) }
            } else {
                Text(StationL10n.text("系统应用不能整包卸载"))
            }
        } else {
            Text(app.guardReason)
        }
        Divider()
        Menu(StationL10n.text("桌面分组")) { groupMenuItems(for: app) }
    }

    private func fresh(_ app: PhoneApp) -> PhoneApp { apps.first { $0.id == app.id } ?? app }

    private func ask(_ app: PhoneApp, _ kind: AppCommand.Kind) {
        let current = fresh(app)
        detail = nil
        if !current.guardReason.isEmpty {
            notice = current.guardReason
            return
        }
        if kind != .uninstall && kind != .uninstallUpdates && !shellReady {
            notice = shellReason
            return
        }
        let title: String
        let impact: String
        switch kind {
        case .freeze:
            title = "冻结应用？"
            impact = "此应用会停用，之后可以再解冻。"
        case .stop:
            title = "强行停止？"
            impact = "此应用会立刻停止。"
        case .clear:
            title = "清除数据？"
            impact = "此应用的数据会被清掉，不能恢复。"
        case .uninstall:
            title = "卸载应用？"
            impact = shellReady ? "手机将直接卸载此应用及其数据。" : "下一步在手机的系统弹窗中确认卸载。"
        case .uninstallUpdates:
            title = "卸载更新？"
            impact = "只卸掉系统应用的更新，保留系统版本。"
        }
        command = AppCommand(app: current, title: title, impact: impact, kind: kind)
    }

    private func open(_ app: PhoneApp) {
        let current = fresh(app)
        if current.enabled == false {
            notice = StationL10n.text("这个应用已冻结，先解冻再打开")
            return
        }
        perform(current.id) {
            let result = try await station.libraryCall(route, "apps_open", ["package": current.id])
            notice = StationL10n.text(result["impact"] as? String ?? "已请求打开。")
        }
    }

    private func unfreeze(_ app: PhoneApp) {
        let current = fresh(app)
        guard shellReady else { notice = shellReason; return }
        perform(current.id) {
            let result = try await station.libraryCall(route, "apps_set_enabled", [
                "package": current.id, "enabled": true, "mode": "enhanced", "confirm": true
            ])
            patch(current.id) { $0.enabled = true }
            notice = StationL10n.text(result["impact"] as? String ?? "已解冻。")
            loadApps(force: true)
        }
    }

    private func execute(_ value: AppCommand) {
        perform(value.app.id) {
            switch value.kind {
            case .freeze:
                guard shellReady else { notice = shellReason; return }
                let result = try await station.libraryCall(route, "apps_set_enabled", [
                    "package": value.app.id, "enabled": false, "mode": "enhanced", "confirm": true
                ])
                patch(value.app.id) { $0.enabled = false }
                notice = StationL10n.text(result["impact"] as? String ?? "已冻结。")
            case .stop:
                guard shellReady else { notice = shellReason; return }
                let result = try await station.libraryCall(route, "apps_force_stop", [
                    "package": value.app.id, "mode": "enhanced", "confirm": true
                ])
                notice = StationL10n.text(result["impact"] as? String ?? "已强行停止。")
            case .clear:
                guard shellReady else { notice = shellReason; return }
                let result = try await station.libraryCall(route, "apps_clear", [
                    "package": value.app.id, "mode": "enhanced", "confirm": true
                ])
                notice = StationL10n.text(result["impact"] as? String ?? "已清除数据。")
            case .uninstall, .uninstallUpdates:
                let enhanced = shellReady
                var args: [String: Any] = ["package": value.app.id, "mode": enhanced ? "enhanced" : "standard", "confirm": true]
                if value.kind == .uninstallUpdates { args["updates"] = true }
                let result = try await station.libraryCall(route, "apps_uninstall", args)
                if enhanced && value.kind == .uninstall {
                    catalog.edit("list", owner: route.cacheKey) { rows in rows.removeAll { $0.id == value.app.id } }
                    persistList()
                }
                notice = StationL10n.text(result["impact"] as? String ?? (enhanced ? "已提交。" : "已打开系统确认，还没有卸载。"))
            }
            loadApps(force: true)
        }
    }

    private func loadApps(force: Bool) {
        guard route.available else { return }
        let owner = route.cacheKey
        let session = route
        let reader = station
        let key = listKey
        if !force, catalog.slot("list", owner: owner).value == nil,
           let cached = AppListCache.load(key: key, directory: AppListCache.directory), !cached.isEmpty {
            catalog.present("list", owner: owner, cached.map(PhoneApp.init))
        }
        if force {
            icons.resetTries()
            iconEpoch += 1
        }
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
            let unique = result.filter { seen.insert($0.id).inserted }
            try? AppListCache.store(unique.map(\.entry), key: key, directory: AppListCache.directory)
            return unique
        }
        if force { catalog.reload("list", owner: owner, session: session, fetch: fetch) }
        else { catalog.ensure("list", owner: owner, session: session, fetch: fetch) }
    }

    private func patch(_ package: String, _ change: @escaping (inout PhoneApp) -> Void) {
        catalog.edit("list", owner: route.cacheKey) { rows in
            guard let index = rows.firstIndex(where: { $0.id == package }) else { return }
            change(&rows[index])
        }
        persistList()
        if detail?.id == package { detail = apps.first { $0.id == package } }
    }

    private func persistList() {
        try? AppListCache.store(apps.map(\.entry), key: listKey, directory: AppListCache.directory)
    }

    private func refreshShell() async {
        do {
            let status = try await station.libraryCall(route, "shell_run", ["action": "status"])
            shellReady = status["available"] as? Bool == true
            let reason = (status["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            shellReason = reason.isEmpty ? "需要已授权的 Shizuku" : reason
        } catch {
            if error is CancellationError { return }
            shellReady = false
            if shellReason.isEmpty { shellReason = "需要已授权的 Shizuku" }
        }
    }

    private func perform(_ package: String?, _ work: @escaping @MainActor () async throws -> Void) {
        if let package, !working.insert(package).inserted { return }
        notice = ""
        Task {
            defer { if let package { working.remove(package) } }
            do { try await work() }
            catch { if !(error is CancellationError) { notice = StationL10n.text(error.localizedDescription) } }
        }
    }

    private func pin(_ name: String) {
        let packages = groups.members[name] ?? []
        guard (1...32).contains(packages.count) else { notice = StationL10n.text("分组需要名称和 1 至 32 个应用"); return }
        perform("pin:" + name) {
            let result = try await station.libraryCall(route, "apps_pin_group", ["title": name, "packages": packages])
            switch result["state"] as? String {
            case "requested":
                groups.markPinned(name)
                notice = StationL10n.text("请在手机桌面确认添加分组入口。")
            case "updated":
                groups.markPinned(name)
                notice = StationL10n.text("已更新手机桌面的分组入口。")
            default:
                throw ClipboardRPC.Failure(message: "手机未确认固定请求")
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
        installFailed = false
        station.pendingAPK = station.acceptDroppedFile(url)
        station.pendingAPKRoute = route
    }

    private func install(_ path: String) {
        guard station.library.installingAPK == nil, route.available else { return }
        let token = station.pendingAPK
        station.library.installingAPK = token
        installFailed = false
        notice = StationL10n.text("正在安装…")
        Task {
            defer { if station.library.installingAPK == token { station.library.installingAPK = nil } }
            do {
                let result = try await station.libraryCall(route, "app_install", ["path": path], timeout: 90)
                if let exit = result["exitCode"] as? NSNumber, exit.intValue != 0 {
                    let err = (result["stderr"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let out = (result["stdout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let reason = !err.isEmpty ? err : (!out.isEmpty ? out : "安装失败")
                    throw ClipboardRPC.Failure(message: String(reason.prefix(180)))
                }
                notice = StationL10n.text("已安装。")
                station.pendingAPK = nil
                loadApps(force: true)
            } catch {
                if !(error is CancellationError) {
                    installFailed = true
                    notice = StationL10n.text(error.localizedDescription)
                }
            }
        }
    }

    private func transferFailure(_ item: TransferQueue.Item) -> String {
        if item.detail.hasPrefix("HTTP "), let code = item.detail.split(separator: " ").last {
            return StationL10n.format("传送失败（HTTP {0}）", String(code))
        }
        if item.detail.isEmpty { return StationL10n.text("传送失败") }
        return item.detail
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
        self.apps = apps
        self.groups = groups
        self.existing = existing
        self.saved = saved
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
                Text(StationL10n.format("已选 {0} 项", String(selected.count))).foregroundStyle(.secondary)
                Spacer()
                Button(StationL10n.text("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(StationL10n.text("保存分组")) { groups.save(trimmed, selected); saved(trimmed); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || trimmed.utf16.count > 40 || selected.isEmpty || (existing == nil && groups.members[trimmed] != nil))
            }
        }.padding(20).frame(width: 430, height: 450)
    }
}
