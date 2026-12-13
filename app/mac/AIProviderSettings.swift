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
        .onChange(of: address) { _, _ in replacement = ""; notice = "" }
        .onChange(of: model) { _, _ in notice = "" }
        .onChange(of: replacement) { _, next in if !next.isEmpty { notice = "" } }
        .onAppear { store.refreshKeyStatus() }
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
                field("显示名") { TextField(StationL10n.text("我的本机模型"), text: $name) }
                field("Base URL") { TextField("https://…/v1", text: $address).font(.system(.body, design: .monospaced)) }
                field("模型名称") { TextField(StationL10n.text("服务提供的模型 ID"), text: $model) }
                field("API 密钥") {
                    SecureField(StationL10n.text(keyApplies ? "输入新密钥以替换" : "无密钥的服务可留空"), text: $replacement)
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
            }.textFieldStyle(.roundedBorder)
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
}
