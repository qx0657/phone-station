import SwiftUI

struct SmartGroupInput: Identifiable {
    let id = UUID()
    let provider: AIProvider
    let apps: [AIAppInfo]
}

struct SmartGroupSheet: View {
    let input: SmartGroupInput
    @ObservedObject var store: AIProviderStore
    @ObservedObject var groups: AppGroups
    let save: ([AIAppGroup], Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @StationViewState private var request: UUID?
    @StationViewState private var processed = 0
    @StationViewState private var suggestions: [AIAppGroup]?
    @StationViewState private var checked: Set<String> = []
    @StationViewState private var error = ""

    init(input: SmartGroupInput, store: AIProviderStore, groups: AppGroups,
         suggestions: [AIAppGroup]? = nil, save: @escaping ([AIAppGroup], Set<String>) -> Void) {
        self.input = input
        self.store = store
        self.groups = groups
        self.save = save
        _request = State(initialValue: nil)
        _processed = State(initialValue: 0)
        _suggestions = State(initialValue: suggestions)
        _checked = State(initialValue: [])
        _error = State(initialValue: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(StationL10n.text("智能分组")).stationFont(size: 18, weight: .semibold).accessibilityAddTraits(.isHeader)
            if let suggestions {
                if suggestions.isEmpty {
                    Text(StationL10n.text("没有可应用的分组建议。")).foregroundStyle(.secondary)
                } else {
                    Text(StationL10n.text("勾选要保存到这台 Mac 的分组。同名分组会保留原有成员。"))
                        .font(.callout).foregroundStyle(.secondary)
                    SmartGroupPreview(suggestions: suggestions, apps: input.apps, existing: Set(groups.names), checked: $checked)
                }
            } else {
                Text(StationL10n.format("将 {0} 个应用的名称、包名和系统应用标记发送至 {1}。生成后可以逐组预览。",
                                        String(input.apps.count), input.provider.recipient))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if request != nil {
                ProgressView(value: Double(processed), total: Double(max(1, input.apps.count)))
                Text(StationL10n.format("已检查 {0} / {1} 个应用", String(processed), String(input.apps.count)))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            if !error.isEmpty { Text(error).foregroundStyle(StationPalette.caution).textSelection(.enabled) }
            HStack {
                Spacer()
                Button(StationL10n.text("取消")) { request = nil; dismiss() }.keyboardShortcut(.cancelAction)
                if let suggestions, !suggestions.isEmpty {
                    Button(StationL10n.format("保存所选分组（{0}）", String(checked.count))) {
                        save(suggestions, checked); dismiss()
                    }.keyboardShortcut(.defaultAction).disabled(checked.isEmpty)
                } else {
                    Button(StationL10n.text("生成建议")) { request = UUID() }
                        .keyboardShortcut(.defaultAction).disabled(request != nil || input.apps.isEmpty)
                }
            }
        }
        .padding(20).frame(width: 520)
        .task(id: request) {
            guard let id = request else { return }
            error = ""; processed = 0
            do {
                let client = try store.client(for: input.provider)
                let result = try await SmartGrouping.suggest(input.apps, client: client) { processed = $0 }
                try Task.checkCancellation()
                suggestions = result
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            if id == request { request = nil }
        }
    }
}

struct SmartGroupPreview: View {
    let suggestions: [AIAppGroup]
    let apps: [AIAppInfo]
    let existing: Set<String>
    @Binding var checked: Set<String>

    var body: some View {
        let labels = Dictionary(apps.map { ($0.package, $0.label) }, uniquingKeysWith: { first, _ in first })
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(suggestions) { group in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle(group.name, isOn: Binding(get: { checked.contains(group.id) }, set: {
                            if $0 { checked.insert(group.id) } else { checked.remove(group.id) }
                        }))
                        .labelsHidden().toggleStyle(.checkbox)
                        .accessibilityLabel(group.name)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(verbatim: group.name).font(.headline)
                                Text(StationL10n.format("{0} 个应用", String(group.packages.count)))
                                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                Spacer()
                                Text(StationL10n.text(existing.contains(group.name) ? "添加到已有分组" : "新建分组"))
                                    .font(.caption).foregroundStyle(StationPalette.secondaryInk)
                            }
                            Text(group.packages.map { labels[$0] ?? $0 }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                .help(group.packages.joined(separator: "\n"))
                        }
                    }
                    .padding(.vertical, 10)
                    Divider()
                }
            }
        }.frame(maxHeight: 290)
    }
}
