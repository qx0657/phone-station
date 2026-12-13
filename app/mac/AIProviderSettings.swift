import AppKit
import SwiftUI

struct AIProviderSettings: View {
    @ObservedObject var store: AIProviderStore
    @StationViewState private var name: String
    @StationViewState private var address: String
    @StationViewState private var model: String
    @StationViewState private var replacement = ""
    @StationViewState private var notice = ""
    @StationViewState private var failed = false
    @StationViewState private var testID: UUID?
    @StationViewState private var confirmForget = false
    @StationViewState private var models: [String] = []
    @StationViewState private var listing = false
    @StationViewState private var listError = ""
    @StationViewState private var listPull = ListPull(id: 0, debounced: false)

    init(store: AIProviderStore) {
        self.store = store
        _name = State(initialValue: store.saved?.name ?? "")
        _address = State(initialValue: store.saved?.baseURL.absoluteString ?? "")
        _model = State(initialValue: store.saved?.model ?? "")
    }

    private var draft: AIProvider? { AIProvider(address: address, model: model, name: name) }
    private var keyApplies: Bool { store.hasKey && draft?.endpoint == store.saved?.endpoint }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                intro.frame(minWidth: 260, maxWidth: .infinity, alignment: .topLeading).padding(.trailing, 32)
                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1).accessibilityHidden(true)
                form.frame(minWidth: 380, maxWidth: .infinity, alignment: .topLeading).padding(.leading, 32)
            }
            VStack(alignment: .leading, spacing: 28) {
                intro
                form
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .disabled(testID != nil)
        .onChange(of: address) { _, _ in
            replacement = ""
            notice = ""
            models = []
            listError = ""
            scheduleList(debounced: true)
        }
        .onChange(of: model) { _, _ in notice = "" }
        .onChange(of: replacement) { _, next in
            if !next.isEmpty { notice = "" }
            scheduleList(debounced: true)
        }
        .onAppear { store.refreshKeyStatus() }
        .task(id: listPull) { await loadModels() }
        .task(id: testID) {
            guard let id = testID else { return }
            do {
                let provider = try validated()
                try await store.client(for: provider, replacement: replacement).testConnection()
                try Task.checkCancellation()
                notice = StationL10n.format("连接成功，{0} 已回复。", provider.model)
            } catch {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
                failed = true
            }
            if testID == id { testID = nil }
        }
        .alert(StationL10n.text("清除模型配置？"), isPresented: $confirmForget) {
            Button(StationL10n.text("取消"), role: .cancel) {}
            Button(StationL10n.text("清除配置"), role: .destructive) {
                perform {
                    try store.forget()
                    name = ""; address = ""; model = ""; replacement = ""
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(StationL10n.text("你的模型服务")).stationFont(size: 18, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            Text(StationL10n.text("请求只发到你填写的服务地址。手机工位不经手内容，密钥保存在这台 Mac 的钥匙串。"))
                .font(.callout).foregroundStyle(StationPalette.secondaryInk).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(AIPreset.allCases, id: \.self) { preset in
                    let chosen = matches(preset)
                    Button { apply(preset) } label: {
                        HStack(spacing: 8) {
                            Text(StationL10n.text(preset.rawValue)).frame(maxWidth: .infinity, alignment: .leading)
                            if chosen { Image(systemName: "checkmark").font(.caption.weight(.semibold)) }
                        }
                        .padding(.horizontal, 2)
                    }
                    .buttonStyle(.bordered)
                    .help(presetHint(preset))
                    .accessibilityLabel(StationL10n.text(preset.rawValue))
                    .accessibilityValue(chosen ? StationL10n.text("已填入") : "")
                }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                field("显示名") { StationEntry(text: $name, placeholder: StationL10n.text("我的本机模型")) }
                field("Base URL") { StationEntry(text: $address, placeholder: "https://…/v1", monospaced: true) }
                GridRow {
                    Text(StationL10n.text("模型名称")).font(.callout.weight(.medium))
                    modelField
                }
                field("API 密钥") {
                    StationEntry(text: $replacement, placeholder: StationL10n.text(keyApplies ? "输入新密钥以替换" : "无密钥的服务可留空"), conceals: true)
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    HStack(spacing: 12) {
                        Text(StationL10n.text(keyApplies ? "密钥已保存" : "此地址未保存密钥"))
                            .font(.callout).foregroundStyle(StationPalette.secondaryInk)
                        if keyApplies {
                            Button(StationL10n.text("清除密钥")) {
                                perform { try store.clearKey(); replacement = ""; notice = StationL10n.text("密钥已清除。") }
                            }.buttonStyle(.link)
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 10) {
                Button(StationL10n.text("保存配置")) {
                    perform {
                        let provider = try validated()
                        try store.save(provider, replacement: replacement)
                        name = provider.name
                        replacement = ""
                        notice = StationL10n.text(store.active == nil ? "配置已保存，填写密钥后即可使用。" : "配置已保存。")
                    }
                }.buttonStyle(.borderedProminent)
                Button(StationL10n.text(testID == nil ? "测试连接" : "正在测试…")) {
                    notice = ""; failed = false; testID = UUID()
                }
                if testID != nil { ProgressView().controlSize(.small).accessibilityLabel(StationL10n.text("正在测试…")) }
                Spacer()
                if store.saved != nil {
                    Button(StationL10n.text("清除配置")) { confirmForget = true }
                        .buttonStyle(.borderless).foregroundStyle(StationPalette.secondaryInk)
                }
            }
            if !store.keyError.isEmpty || !notice.isEmpty {
                Text(store.keyError.isEmpty ? notice : store.keyError)
                    .font(.callout)
                    .foregroundStyle(failed || !store.keyError.isEmpty ? StationPalette.caution : StationPalette.secondaryInk)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var modelField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                if models.isEmpty {
                    StationEntry(text: $model, placeholder: StationL10n.text("服务提供的模型 ID"))
                        .accessibilityLabel(StationL10n.text("模型名称"))
                } else {
                    ModelMenu(model: $model, models: models)
                        .accessibilityLabel(StationL10n.text("模型名称"))
                }
                Button(StationL10n.text("刷新")) { scheduleList(debounced: false) }
                    .disabled(listing || AIProvider.normalizedBaseURL(from: address) == nil)
            }
            if listing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(StationL10n.text("正在获取")).font(.callout).foregroundStyle(StationPalette.secondaryInk)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(StationL10n.text("正在获取"))
            }
            if !listError.isEmpty {
                Text(listError)
                    .font(.callout)
                    .foregroundStyle(StationPalette.caution)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func matches(_ preset: AIPreset) -> Bool {
        let fields = preset.fields
        return address.trimmingCharacters(in: .whitespacesAndNewlines) == fields.address
            && model.trimmingCharacters(in: .whitespacesAndNewlines) == fields.model
    }

    private func presetHint(_ preset: AIPreset) -> String {
        let fields = preset.fields
        if fields.address.isEmpty { return StationL10n.text("自己填写地址和模型") }
        return fields.address + " · " + fields.model
    }

    private func apply(_ preset: AIPreset) {
        let fields = preset.fields
        address = fields.address
        model = fields.model
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(StationL10n.text(label)).font(.callout.weight(.medium))
            content().accessibilityLabel(StationL10n.text(label))
        }
    }

    private func validated() throws -> AIProvider {
        guard let draft else { throw AIError("请填写 HTTPS 服务地址和模型名称。本机模型可使用回环 HTTP 地址。") }
        return draft
    }

    private func perform(_ action: () throws -> Void) {
        failed = false; notice = ""
        do { try action() } catch { failed = true; notice = error.localizedDescription }
    }

    private func scheduleList(debounced: Bool) {
        listPull = ListPull(id: listPull.id &+ 1, debounced: debounced)
    }

    private func loadModels() async {
        let pull = listPull
        if pull.debounced {
            // Wait so typing an address does not request /models on every character.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, pull == listPull else { return }
        }
        guard AIProvider.normalizedBaseURL(from: address) != nil else {
            guard pull == listPull else { return }
            models = []
            listing = false
            listError = ""
            return
        }
        guard pull == listPull else { return }
        listing = true
        listError = ""
        let typed = replacement
        let currentAddress = address
        do {
            guard let client = try store.listingClient(address: currentAddress, replacement: typed) else {
                guard pull == listPull else { return }
                models = []
                listing = false
                return
            }
            let ids = try await client.listModels()
            guard pull == listPull else { return }
            models = ids
            listing = false
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard pull == listPull else { return }
            models = []
            listing = false
            listError = error.localizedDescription
        }
    }
}

private struct ListPull: Equatable {
    var id: Int
    var debounced: Bool
}

private struct ModelMenu: View {
    @Binding var model: String
    let models: [String]
    @StationViewState private var open = false
    @StationViewState private var filter = ""

    private var choices: [String] {
        var rows = models
        let current = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty, !rows.contains(current) { rows.insert(current, at: 0) }
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Text(model.isEmpty ? StationL10n.text("选择模型") : model)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !model.isEmpty, !models.contains(model) {
                    Text(StationL10n.text("不在这次列表中"))
                        .font(.caption)
                        .foregroundStyle(StationPalette.secondaryInk)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(StationPalette.secondaryInk)
            }
        }
        .buttonStyle(.bordered)
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 8) {
                StationEntry(text: $filter, placeholder: StationL10n.text("按名称过滤"), focusOnAppear: true)
                if choices.isEmpty {
                    Text(StationL10n.text("没有匹配的模型"))
                        .font(.callout)
                        .foregroundStyle(StationPalette.secondaryInk)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(choices, id: \.self) { id in
                                Button {
                                    model = id
                                    open = false
                                    filter = ""
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(id).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                        if id == model, !models.contains(id) {
                                            Text(StationL10n.text("不在这次列表中"))
                                                .font(.caption)
                                                .foregroundStyle(StationPalette.secondaryInk)
                                        }
                                        if id == model { Image(systemName: "checkmark").font(.caption.weight(.semibold)) }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 240)
                }
            }
            .padding(12)
            .frame(width: 360)
        }
        .onChange(of: models) { _, _ in filter = "" }
    }
}

private struct StationEntry: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var monospaced = false
    var conceals = false
    var focusOnAppear = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> StationEntryField {
        let field = StationEntryField()
        field.delegate = context.coordinator
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.conceals = conceals
        field.font = monospaced
            ? .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            : .systemFont(ofSize: NSFont.systemFontSize)
        if let cell = field.cell as? NSTextFieldCell {
            cell.isScrollable = true
            cell.wraps = false
        }
        field.placeholderString = placeholder
        field.realText = { [coordinator = context.coordinator] in coordinator.parent.text }
        field.stringValue = conceals ? String(repeating: "•", count: text.count) : text
        return field
    }

    func updateNSView(_ field: StationEntryField, context: Context) {
        context.coordinator.parent = self
        field.conceals = conceals
        field.placeholderString = placeholder
        field.isEnabled = context.environment.isEnabled
        field.realText = { [coordinator = context.coordinator] in coordinator.parent.text }
        if focusOnAppear, !context.coordinator.didFocus, field.window != nil {
            context.coordinator.didFocus = true
            field.window?.makeFirstResponder(field)
        }
        if let editor = field.currentEditor() as? NSTextView {
            guard editor.string != text, !context.coordinator.pushing else { return }
            context.coordinator.pushing = true
            editor.string = text
            context.coordinator.pushing = false
        } else {
            let shown = conceals ? String(repeating: "•", count: text.count) : text
            if field.stringValue != shown { field.stringValue = shown }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: StationEntry
        var pushing = false
        var didFocus = false
        init(_ parent: StationEntry) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard !pushing, let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            if editor.string != parent.text { parent.text = editor.string }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard parent.conceals, let field = notification.object as? NSTextField else { return }
            pushing = true
            field.stringValue = String(repeating: "•", count: parent.text.count)
            pushing = false
        }
    }
}

private final class StationEntryField: NSTextField {
    var conceals = false
    var realText: () -> String = { "" }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }

    override func becomeFirstResponder() -> Bool {
        if conceals { stringValue = realText() }
        return super.becomeFirstResponder()
    }
}
