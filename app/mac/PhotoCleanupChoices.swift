import SwiftUI

struct PhotoCleanupChoices: View {
    let groups: [PhotoCleanupGroup]
    let inspect: (PhotoCleanupGroup, PhotoTile) -> Void
    let move: (Set<PhotoTile>) -> Void
    @StationViewState private var checked: Set<PhotoTile> = []
    @StationViewState private var confirming = false

    var body: some View {
        VStack(spacing: 10) {
            ScrollView { choices }
            Divider()
            HStack {
                Text(StationL10n.format("已选 {0} 项", String(checked.count))).font(.callout).foregroundStyle(.secondary)
                Spacer()
                LibraryButton(title: "移入回收站…", symbol: "trash") { confirming = true }.disabled(checked.isEmpty)
            }
        }
        .alert(StationL10n.text("移入回收站？"), isPresented: $confirming) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("移入回收站"), role: .destructive) { move(checked) }
        } message: { Text(StationL10n.format("所选的 {0} 张照片可从「最近删除」恢复。", String(checked.count))) }
    }

    private var choices: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(groups) { group in
                let allowed = Set(group.selectable)
                HStack(alignment: .top, spacing: 10) {
                    Toggle(StationL10n.text(group.kind.title), isOn: Binding(get: { allowed.isSubset(of: checked) }, set: {
                        if $0 { checked.formUnion(allowed) } else { checked.subtract(allowed) }
                    }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel(StationL10n.text(group.kind.title))
                    .accessibilityValue(StationL10n.format("{0} 张", String(group.tiles.count)))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(StationL10n.text(group.kind.title)).font(.headline)
                            Text(StationL10n.format("{0} 张", String(group.tiles.count))).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text(verbatim: group.reason).font(.callout).foregroundStyle(.secondary)
                        DisclosureGroup(StationL10n.text("查看照片")) {
                            ForEach(group.tiles) { tile in
                                HStack {
                                    if allowed.contains(tile) {
                                        Toggle(tile.name, isOn: Binding(get: { checked.contains(tile) }, set: {
                                            if $0 { checked.insert(tile) } else { checked.remove(tile) }
                                        })).toggleStyle(.checkbox)
                                    } else {
                                        Label(tile.name, systemImage: "checkmark.circle")
                                        Text(StationL10n.text("保留")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(StationL10n.text("预览")) { inspect(group, tile) }.controlSize(.small)
                                        .accessibilityLabel(StationL10n.format("预览 {0}", tile.name))
                                }.lineLimit(1).truncationMode(.middle).padding(.vertical, 2)
                            }
                        }.font(.callout)
                    }
                }
                Divider()
            }
        }.padding(.vertical, 4)
    }
}
