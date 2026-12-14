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

struct AppsPage: View {
    @ObservedObject var station: Station
    @ObservedObject private var groups: AppGroups
    @ObservedObject private var catalog: LibraryStore<String, [PhoneApp]>
    private let icons: AppImageCache
    private let route: WorkstationReadRoute
    @StationViewState private var query = ""
    @StationViewState private var scope: String
    @StationViewState private var order: String
    @StationViewState private var notice = ""
    @StationViewState private var detail: PhoneApp?
    @StationViewState private var editor: GroupDraft?
    @StationViewState private var draftName = ""
    @StationViewState private var selected: Set<String> = []
    @StationViewState private var newEmptyGroup: String?
    @StationViewState private var dragPage = UUID()
    @Namespace private var positions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StationViewState private var command: AppCommand?
    @StationViewState private var working: Set<String> = []
    @StationViewState private var pinning = false
    @StationViewState private var pinProgress: (done: Int, total: Int)?
    @StationViewState private var shellReady = false
    @StationViewState private var shellReason = "需要已授权的 Shizuku"
    @StationViewState private var installFailed = false
    @StationViewState private var iconEpoch = 0

    private enum GroupDraft: Equatable {
        case create(Set<String>), rename(String)
    }
    private struct AppCommand: Identifiable {
        enum Kind { case freeze, stop, clear, uninstall, uninstallUpdates }
        let id = UUID()
        let app: PhoneApp
        let targets: [PhoneApp]
        let title: String
        let impact: String
        let kind: Kind

        var names: String { targets.map(\.label).joined(separator: "、") }
    }

    init(station: Station) {
        self.station = station
        groups = station.appGroups
        route = station.workstationReadRoute
        catalog = station.library.apps
        icons = station.library.appImages
        _scope = State(initialValue: station.library.appsScope == "system" ? "system" : "user")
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
    private var listKey: AppListCacheKey { AppListCacheKey(endpoint: route.cacheKey.endpoint, device: route.cacheKey.device ?? "") }
    private var pendingItem: TransferQueue.Item? { station.transfers.items.first { $0.id == station.pendingAPK } }
    private var installing: Bool { station.library.installingAPK != nil && station.library.installingAPK == station.pendingAPK }
    private var visible: [PhoneApp] {
        apps.filter {
            ($0.system == (scope == "system")) &&
            (query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.package.localizedCaseInsensitiveContains(query))
        }.sorted {
            if order == "size", $0.bytes != $1.bytes { return ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            if order == "used", $0.lastUsed != $1.lastUsed { return ($0.lastUsed ?? -1) > ($1.lastUsed ?? -1) }
            let comparison = $0.label.localizedStandardCompare($1.label)
            return comparison == .orderedSame ? $0.package < $1.package : comparison == .orderedAscending
        }
    }

    var body: some View {
        let filtered = visible
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    scopePill("我的应用", tag: "user")
                    scopePill("系统应用", tag: "system")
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
            VStack(alignment: .leading, spacing: 0) {
                appToolbar(count: filtered.count)
                if scope == "user", !groups.failure.isEmpty {
                    Text(groups.failure).font(.callout).foregroundStyle(StationPalette.caution)
                        .textSelection(.enabled).padding(.horizontal, 12).padding(.bottom, 8)
                }
                Divider()
                if scope == "user", case .create = editor {
                    groupNameField(creating: true).padding(10)
                    Divider()
                }
                appList(filtered).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .librarySurface()
            transferStatus
            if !slot.refreshFailure.isEmpty { Text(StationL10n.text(slot.refreshFailure)).foregroundStyle(StationPalette.caution).textSelection(.enabled) }
            if !notice.isEmpty { Text(notice).foregroundStyle(.secondary).textSelection(.enabled) }
            StationOperationFeedback(station: station)
        }
        .libraryPageInsets()
        .onChange(of: scope) { _, next in
            station.library.appsScope = next
            selected = []
            editor = nil
        }
        .onChange(of: query) { _, _ in selected = []; newEmptyGroup = nil }
        .onChange(of: groups.members) { old, new in
            guard !pinning else { return }
            let changed = groups.names.filter { old[$0] != new[$0] && groups.pinnedTitle($0) != nil }
            if !changed.isEmpty { pin(changed) }
        }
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
        .alert(StationL10n.text(command?.title ?? "确定"), isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }), presenting: command) { value in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("继续"), role: value.kind == .freeze ? nil : .destructive) { execute(value) }
        } message: { Text($0.names + "\n" + StationL10n.text($0.impact)) }
    }

    private func appToolbar(count: Int) -> some View {
        HStack(spacing: 9) {
            if scope == "user", let progress = groups.progress {
                ProgressView(value: Double(progress.processed), total: Double(progress.total))
                    .progressViewStyle(.linear).frame(maxWidth: 60)
                Text(StationL10n.format("正在整理 {0}/{1}", String(progress.processed), String(progress.total)))
                    .monospacedDigit().foregroundStyle(.secondary)
                Button(StationL10n.text("取消")) { groups.cancel() }
            } else if let pinProgress {
                Text(StationL10n.format("正在放到桌面 {0}/{1}", String(pinProgress.done), String(pinProgress.total)))
                    .monospacedDigit().foregroundStyle(.secondary)
            } else {
                Text(selected.isEmpty ? StationL10n.format("{0} 个应用", String(count)) :
                        StationL10n.format("已选 {0} 项", String(selected.count)))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            if scope == "user" {
                if groups.canUndo {
                    LibraryButton(title: "撤销分组", symbol: "arrow.uturn.backward", iconOnly: true) { groups.undo() }
                }
                if groups.progress == nil {
                    LibraryButton(title: "智能分组", symbol: "sparkles", action: organize)
                        .disabled(!route.available || pinning || !apps.contains { !$0.system })
                }
                LibraryButton(title: "新建分组", symbol: "folder.badge.plus") { beginGroup(.create(selected)) }
                    .disabled(!route.available || loading || pinning)
                LibraryButton(title: "固定到桌面", symbol: "pin") { pin(groups.names) }
                    .disabled(!route.available || pinning || groups.progress != nil
                              || DesktopPin.targets(groups.names, groups.members).isEmpty)
            }
            LibraryButton(title: "安装 APK", symbol: "plus") { chooseAPK() }.disabled(!route.available)
        }
        .font(.callout).controlSize(.small)
        .padding(.horizontal, 12).frame(minHeight: 40)
    }

    private func organize() {
        editor = nil
        newEmptyGroup = nil
        var client: AIChatClient?
        groups.organize(apps.map {
            AIAppInfo(label: $0.label, package: $0.package, system: $0.system)
        }, isCurrent: { station.workstationReadRoute == route }) { batch in
            if client == nil, let provider = station.aiProvider.saved {
                client = try station.aiProvider.client(for: provider)
            }
            guard let client else { throw AIError("其余应用需在「AI 接入」配置模型服务。") }
            return try await SmartGrouping.classify(batch, client: client)
        }
    }

    private func beginGroup(_ draft: GroupDraft) {
        detail = nil
        if case let .rename(name) = draft {
            draftName = name
        } else {
            draftName = ""
            query = ""
            newEmptyGroup = nil
        }
        editor = draft
    }

    private func groupNameField(creating: Bool) -> some View {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        return InlineAppGroupName(name: $draftName, creating: creating, valid: groups.canName(name)) {
            switch editor {
            case let .create(seed):
                groups.create(name, packages: seed.intersection(apps.filter { !$0.system }.map(\.id)))
                if seed.isEmpty { newEmptyGroup = name }
            case let .rename(old):
                groups.rename(old, to: name)
                if groups.members[name]?.isEmpty == true { newEmptyGroup = name }
            case nil: return
            }
            selected = []
            query = ""
            editor = nil
        } cancel: { editor = nil }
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

    @ViewBuilder private func appList(_ filtered: [PhoneApp]) -> some View {
        if !route.available { LibraryConnection(station: station, detail: "连接后自动显示手机上的应用。") }
        else if loading { LibraryMessage(symbol: "square.grid.2x2", title: "正在读取手机应用", loading: true) }
        else if !error.isEmpty { LibraryReadError(station: station, message: error) { loadApps(force: true) } }
        else if filtered.isEmpty {
            LibraryMessage(symbol: "square.grid.2x2", title: query.isEmpty ? "这个列表里没有应用" : "没有匹配的应用",
                           actionTitle: query.isEmpty ? nil : "清除搜索") { query = "" }
        } else {
            let sections = scope == "system" ? [AppGroupSection(id: .grid, apps: filtered)] :
                AppGroupSection.sections(for: filtered, names: groups.names, members: groups.members,
                                         showEmptyTargets: !selected.isEmpty && query.isEmpty,
                                         editing: query.isEmpty ? newEmptyGroup : nil)
            appGrid(sections)
        }
    }

    private func appGrid(_ sections: [AppGroupSection]) -> some View {
        // Older versions allowed membership in multiple groups. Give legacy copies distinct geometry IDs.
        var seen: Set<String> = [], repeated: Set<String> = []
        for section in sections {
            for app in section.apps where !seen.insert(app.id).inserted { repeated.insert(app.id) }
        }
        return GeometryReader { geo in
            let available = max(1, geo.size.width - 16)
            let columns = max(1, Int((available + 8) / 183))
            let width = (available - 8 * CGFloat(columns - 1)) / CGFloat(columns)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(sections) { section in
                        Section {
                            let items = section.apps
                            let starts = Array(stride(from: 0, to: items.count, by: columns))
                            ForEach(starts, id: \.self) { start in
                                HStack(spacing: 8) {
                                    ForEach(items[start..<min(start + columns, items.count)]) { app in
                                        appCell(app, geometryID: repeated.contains(app.id) ? app.id + "/" + (section.id.name ?? "") : app.id)
                                            .frame(width: width)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .modifier(dropZone(section.id))
                            }
                        } header: {
                            if section.id != .grid { sectionHeader(section).modifier(dropZone(section.id)) }
                        }
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: groups.members)
                .padding(8)
            }
        }
    }

    private func dropZone(_ section: AppGroupSection.Kind) -> AppGroupDropZone {
        AppGroupDropZone(enabled: scope == "user" && section != .grid) { drag in
            guard drag.page == dragPage, station.workstationReadRoute == route else { return }
            let packages = drag.packages.intersection(apps.filter { !$0.system }.map(\.id))
            groups.move(packages, to: section.name)
            selected = []
            newEmptyGroup = nil
        }
    }

    @ViewBuilder private func sectionHeader(_ section: AppGroupSection) -> some View {
        if let name = section.id.name, editor == .rename(name) {
            groupNameField(creating: false).padding(6)
        } else {
            HStack(spacing: 7) {
                Text(section.id.name.map(AppGroupSection.title) ?? StationL10n.text("未分组"))
                    .font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(String(section.apps.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Rectangle().fill(.primary.opacity(0.08)).frame(height: 1).padding(.leading, 3)
                if let name = section.id.name {
                    Menu {
                        Button(StationL10n.text("重命名")) { beginGroup(.rename(name)) }
                        Button(StationL10n.text("固定到手机桌面")) { pin([name]) }
                            .disabled(!route.available || pinning)
                        Divider()
                        Button(StationL10n.text("解散分组"), role: .destructive) { groups.dissolve(name) }
                    } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
                    .help(StationL10n.format("管理分组「{0}」", name))
                    .accessibilityLabel(StationL10n.format("管理分组「{0}」", name))
                }
            }
            .padding(.horizontal, 7).padding(.top, 8).padding(.bottom, 3)
        }
    }

    private func appCell(_ app: PhoneApp, geometryID: String) -> some View {
        appTile(app)
            .modifier(AppGroupMotion(active: !app.system && !reduceMotion, id: geometryID, space: positions))
            .modifier(OptionalAppDrag(enabled: !app.system) { self.dragProvider(for: app) })
    }

    private func appTile(_ app: PhoneApp) -> some View {
        Button {
            if !app.system && NSEvent.modifierFlags.contains(.command) {
                if !selected.insert(app.id).inserted { selected.remove(app.id) }
            } else {
                selected = []
                detail = fresh(app)
            }
        } label: {
            appTileLabel(app)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected.contains(app.id) ? .isSelected : [])
        .help(app.system ? app.package : StationL10n.format("{0} · ⌘ 点按多选", app.package))
        .task(id: app.package + "#" + String(app.version) + "#" + String(iconEpoch)) {
            icons.want(package: app.package, version: app.version, owner: route.cacheKey)
        }
        .contextMenu { manageActions(fresh(app)) }
    }

    private func appTileLabel(_ app: PhoneApp) -> some View {
        HStack(spacing: 10) {
            appIcon(app, size: 40).opacity(app.enabled == false ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.label).fontWeight(.medium).lineLimit(1)
                Text(caption(app))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(app.enabled == false ? StationPalette.caution : .secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(9).contentShape(Rectangle())
        .background(selected.contains(app.id) ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .background { HoverWash(radius: 7) }
    }

    private func dragProvider(for app: PhoneApp) -> NSItemProvider {
        if !selected.contains(app.id) { selected = [app.id] }
        return AppGroupDrag(page: dragPage, packages: selected).provider
    }

    private func caption(_ app: PhoneApp) -> String {
        if working.contains(app.id) { return StationL10n.text("正在处理") }
        if app.enabled == false { return StationL10n.text("已冻结") }
        return app.bytes.map(TransferBytes.text) ?? "—"
    }

    private func appIcon(_ app: PhoneApp, size: CGFloat) -> some View {
        PhoneAppIcon(app: app, size: size, owner: route.cacheKey, icons: icons)
    }

    private func scopePill(_ title: String, tag: String) -> some View {
        let active = scope == tag
        return Button { scope = tag } label: {
            Text(StationL10n.text(title)).lineLimit(1)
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
                if !current.system {
                    Menu { groupMenuItems(for: current) } label: {
                        Label(StationL10n.text("移到分组"), systemImage: "folder")
                    }.fixedSize()
                }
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
                if app.enabled == false && app.guardReason.isEmpty {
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
        let packages = selected.contains(app.id) ? selected : [app.id]
        ForEach(groups.names, id: \.self) { name in
            Button { groups.move(packages, to: name) } label: {
                if packages.isSubset(of: groups.members[name] ?? []) {
                    Label(AppGroupSection.title(name), systemImage: "checkmark")
                } else { Text(AppGroupSection.title(name)) }
            }
        }
        if !groups.names.isEmpty {
            Divider()
            Button(StationL10n.text("未分组")) { groups.move(packages, to: nil) }
        }
        Button(StationL10n.text("新建分组…")) { beginGroup(.create(packages)) }
    }

    @ViewBuilder private func manageActions(_ app: PhoneApp) -> some View {
        Button(StationL10n.text("打开")) { open(app) }
        if app.enabled == false && app.guardReason.isEmpty {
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
        if !app.system {
            Divider()
            Menu(StationL10n.text("移到分组")) { groupMenuItems(for: app) }
        }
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
            let targets = uninstallTargets(current)
            guard !targets.isEmpty else {
                notice = current.guardReason.isEmpty ? StationL10n.text("没有可以卸载的应用") : current.guardReason
                return
            }
            title = targets.count > 1 ? "卸载这些应用？" : "卸载应用？"
            impact = AppUninstall.confirmImpact(direct: shellReady, count: targets.count)
            command = AppCommand(app: targets[0], targets: targets, title: title, impact: impact, kind: kind)
            return
        case .uninstallUpdates:
            title = "卸载更新？"
            impact = "只卸掉系统应用的更新，保留系统版本。"
        }
        command = AppCommand(app: current, targets: [current], title: title, impact: impact, kind: kind)
    }

    private func uninstallTargets(_ app: PhoneApp) -> [PhoneApp] {
        let ids = selected.contains(app.id) ? selected : [app.id]
        let ordered = visible.filter { ids.contains($0.id) && !$0.system && $0.guardReason.isEmpty }
        if !ordered.isEmpty { return ordered.map { fresh($0) } }
        let current = fresh(app)
        return current.system || !current.guardReason.isEmpty ? [] : [current]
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
        guard current.guardReason.isEmpty else { notice = current.guardReason; return }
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
        let packages = value.kind == .uninstall ? value.targets.map(\.id) : [value.app.id]
        perform(packages) {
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
            case .uninstall:
                let enhanced = shellReady
                let outcomes = try await AppUninstall.run(value.targets.map(\.id)) { id in
                    let result = try await station.libraryCall(route, "apps_uninstall", [
                        "package": id, "mode": enhanced ? "enhanced" : "standard", "confirm": true
                    ])
                    let removed = (result["removed"] as? Bool) ?? (result["silent"] as? Bool == true)
                    if removed {
                        catalog.edit("list", owner: route.cacheKey) { rows in rows.removeAll { $0.id == id } }
                        persistList()
                    }
                    let impact = result["impact"] as? String ?? (removed ? "已卸载。" : "没有卸掉。")
                    return AppUninstall.Reply(removed: removed, impact: impact)
                }
                notice = StationL10n.text(AppUninstall.notice(outcomes))
            case .uninstallUpdates:
                let enhanced = shellReady
                let result = try await station.libraryCall(route, "apps_uninstall", [
                    "package": value.app.id, "mode": enhanced ? "enhanced" : "standard", "confirm": true, "updates": true
                ])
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
        perform(package.map { [$0] } ?? [], work)
    }

    private func perform(_ packages: [String], _ work: @escaping @MainActor () async throws -> Void) {
        let claimed = packages.filter { working.insert($0).inserted }
        if claimed.count != packages.count {
            for id in claimed { working.remove(id) }
            return
        }
        notice = ""
        Task {
            defer { for id in packages { working.remove(id) } }
            do { try await work() }
            catch { if !(error is CancellationError) { notice = StationL10n.text(error.localizedDescription) } }
        }
    }

    private func pin(_ names: [String]) {
        let chosen = DesktopPin.targets(names, groups.members)
        guard !pinning else { return }
        guard !chosen.isEmpty else {
            notice = StationL10n.text("没有可以放到桌面的分组。")
            return
        }
        pinning = true
        notice = ""
        let members = groups.members
        Task {
            defer { pinning = false; pinProgress = nil }
            do {
                let outcomes = try await DesktopPin.run(names, members, progress: { done, total in
                    pinProgress = (done, total)
                }) { name in
                    try await self.pinOne(name)
                }
                notice = pinNotice(outcomes)
            } catch {
                if !(error is CancellationError) { notice = StationL10n.text(error.localizedDescription) }
            }
        }
    }

    private func pinOne(_ name: String) async throws -> DesktopPin.Reply {
        let title = groups.pinnedTitle(name) ?? name
        var group = name
        var last: DesktopPin.Reply?
        while let packages = groups.members[group] {
            if packages.isEmpty {
                throw ClipboardRPC.Failure(message: "分组需要名称和至少 1 个应用")
            }
            let result = try await station.libraryCall(route, "apps_pin_group",
                                                        ["title": title, "packages": packages], timeout: 90)
            guard let state = result["state"] as? String, !state.isEmpty else {
                throw ClipboardRPC.Failure(message: "手机未确认固定请求")
            }
            let proceed = (result["proceed"] as? Bool) ?? (state == "updated" || state == "added")
            let clicked = (result["clicked"] as? Bool) ?? false
            let kept = (result["kept"] as? NSNumber)?.intValue ?? packages.count
            let total = (result["total"] as? NSNumber)?.intValue ?? packages.count
            groups.markPinned(group, title: title)
            let reply = DesktopPin.Reply(state: state, proceed: proceed, clicked: clicked, kept: kept, total: total)
            last = reply
            if !proceed { return reply }
            let next = groups.names.first { groups.pinnedTitle($0) == title } ?? group
            if next == group, groups.members[group] == packages { return reply }
            group = next
        }
        if let last { return last }
        throw ClipboardRPC.Failure(message: "分组需要名称和至少 1 个应用")
    }

    private func pinNotice(_ outcomes: [DesktopPin.Outcome]) -> String {
        DesktopPin.lines(outcomes).map { line in
            switch line.arguments.count {
            case 0: return StationL10n.format(line.template)
            case 1: return StationL10n.format(line.template, line.arguments[0])
            case 2: return StationL10n.format(line.template, line.arguments[0], line.arguments[1])
            default: return StationL10n.format(line.template, line.arguments[0], line.arguments[1], line.arguments[2])
            }
        }.joined()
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

private struct PhoneAppIcon: View {
    let app: PhoneApp
    let size: CGFloat
    let owner: LibraryCacheKey
    @ObservedObject var icons: AppImageCache

    var body: some View {
        Group {
            if let image = icons.image(package: app.package, version: app.version, owner: owner) {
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
}
