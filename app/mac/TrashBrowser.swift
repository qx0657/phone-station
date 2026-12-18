import SwiftUI

struct TrashRow: Identifiable {
    let id: String
    let name: String
    let original: String
    let bytes: Int64
    let expired: Bool
    let trashedAt: Int64
    init?(_ row: [String: Any]) {
        guard let id = row["id"] as? String, let name = row["name"] as? String, let original = row["original"] as? String else { return nil }
        self.id = id; self.name = name; self.original = original
        bytes = (row["bytes"] as? NSNumber)?.int64Value ?? 0
        expired = row["expired"] as? Bool == true
        trashedAt = (row["trashedAt"] as? NSNumber)?.int64Value ?? 0
    }
}

struct TrashBrowser: View {
    @ObservedObject var station: Station
    @ObservedObject private var store: LibraryStore<String, [TrashRow]>
    @StationViewState private var notice = ""
    @StationViewState private var purge: TrashRow?
    @StationViewState private var busy = false
    private let route: WorkstationReadRoute
    init(station: Station) {
        self.station = station
        route = station.workstationReadRoute
        store = station.library.trash
    }
    private var slot: LibraryStore<String, [TrashRow]>.Slot { store.slot("list", owner: route.cacheKey) }
    private var items: [TrashRow] { slot.value ?? [] }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: StationSpace.xs) {
                Label(StationL10n.text("最近删除"), systemImage: "trash")
                    .stationText(.bodyStrong)
                Spacer()
                Text(StationL10n.text("保留 30 天"))
                    .stationText(.caption)
                    .foregroundStyle(.secondary)
                if slot.refreshing { ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在更新")) }
                LibraryButton(title: "刷新", symbol: "arrow.clockwise", iconOnly: true) { reload(force: true) }.disabled(!route.available || busy)
            }
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, StationSpace.xs)
            .frame(minHeight: 44)
            StationRows.groupDivider
            if !route.available { LibraryConnection(station: station, detail: "连接后可恢复手机上删除的项目。") }
            else if slot.waiting { LibraryMessage(symbol: "trash", title: "正在读取回收站", loading: true) }
            else if !slot.blockingFailure.isEmpty { LibraryReadError(station: station, message: slot.blockingFailure) { reload(force: true) } }
            else if items.isEmpty { LibraryMessage(symbol: "trash", title: "回收站是空的", detail: "删除的文件可以在这里恢复到原位置。") }
            else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack(spacing: StationSpace.sm) {
                                Image(systemName: "doc")
                                    .foregroundStyle(.secondary)
                                    .frame(width: StationMetrics.rowIconWidth)
                                VStack(alignment: .leading, spacing: StationSpace.xxs) {
                                    Text(item.name)
                                        .stationText(.body)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(item.original)
                                        .stationText(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: StationSpace.xs)
                                if item.expired {
                                    Text(StationL10n.text("已过保留期"))
                                        .stationText(.label)
                                        .foregroundStyle(StationPalette.caution)
                                }
                                Text(TransferBytes.text(item.bytes))
                                    .stationText(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Button(StationL10n.text("恢复")) { act(item, permanent: false) }.controlSize(.small)
                                LibraryButton(title: "彻底删除", symbol: "trash.slash", iconOnly: true) { purge = item }.controlSize(.small)
                            }
                            .disabled(busy)
                            .padding(.horizontal, StationSpace.sm)
                            .padding(.vertical, StationSpace.xs)
                            .frame(minHeight: StationMetrics.rowMinHeight)
                            .contentShape(Rectangle())
                            .background { HoverWash(radius: 0) }
                            if item.id != items.last?.id {
                                StationRows.groupDivider.padding(.leading, StationMetrics.rowInsetLeading)
                            }
                        }
                    }
                }
                if !slot.refreshFailure.isEmpty {
                    Text(StationL10n.text(slot.refreshFailure))
                        .stationText(.caption)
                        .foregroundStyle(StationPalette.caution)
                        .padding(StationSpace.sm)
                }
                if !notice.isEmpty {
                    Text(notice)
                        .stationText(.caption)
                        .foregroundStyle(StationPalette.caution)
                        .padding(StationSpace.sm)
                }
            }
        }.librarySurface()
        .task { reload(force: false) }
        .alert(StationL10n.text("彻底删除？"), isPresented: Binding(get: { purge != nil }, set: { if !$0 { purge = nil } }), presenting: purge) { row in
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("彻底删除"), role: .destructive) { act(row, permanent: true) }
        } message: { Text(StationL10n.format("“{0}”将无法恢复。", $0.name)) }
    }
    private func reload(force: Bool) {
        guard route.available else { return }
        let owner = route.cacheKey
        let session = route
        let reader = station
        let fetch: @MainActor () async throws -> [TrashRow] = {
            let result = try await reader.libraryCall(session, "trash_list")
            guard let rows = result["items"] as? [[String: Any]] else { throw ClipboardRPC.Failure(message: "手机返回的数据不完整") }
            try Task.checkCancellation()
            return rows.compactMap(TrashRow.init).sorted { $0.trashedAt > $1.trashedAt }
        }
        if force { store.reload("list", owner: owner, session: session, fetch: fetch) }
        else { store.ensure("list", owner: owner, session: session, fetch: fetch) }
    }
    private func act(_ row: TrashRow, permanent: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await station.libraryCall(route, permanent ? "trash_purge" : "trash_restore",
                                                   permanent ? ["id": row.id, "confirm": true] : ["id": row.id])
                store.edit("list", owner: route.cacheKey) { rows in rows.removeAll { $0.id == row.id } }
                station.library.phoneFilesChanged(route.cacheKey)
                reload(force: true)
                notice = ""
            } catch { notice = StationL10n.text(error.localizedDescription) }
        }
    }
}
