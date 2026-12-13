import SwiftUI
import UniformTypeIdentifiers

struct AppGroupSection: Identifiable {
    enum Kind: Hashable {
        case grid, named(String), ungrouped
        var name: String? { if case .named(let name) = self { return name }; return nil }
    }

    let id: Kind
    let apps: [PhoneApp]

    // The input has already been searched and sorted. Keep that order within every section.
    static func sections(for apps: [PhoneApp], names: [String], members: [String: [String]],
                         showEmptyTargets: Bool, editing: String?) -> [Self] {
        guard !names.isEmpty else { return [Self(id: .grid, apps: apps)] }
        var grouped = Set<String>()
        var sections: [Self] = []
        for name in names {
            let packages = Set(members[name] ?? [])
            grouped.formUnion(packages)
            let matches = apps.filter { packages.contains($0.id) }
            if editing == name && matches.isEmpty {
                sections.insert(Self(id: .named(name), apps: matches), at: 0)
            } else if !matches.isEmpty || showEmptyTargets {
                sections.append(Self(id: .named(name), apps: matches))
            }
        }
        let remaining = apps.filter { !grouped.contains($0.id) }
        if !remaining.isEmpty || showEmptyTargets { sections.append(Self(id: .ungrouped, apps: remaining)) }
        return sections
    }

    static func title(_ name: String) -> String {
        AppCategory(rawValue: name) == nil ? name : StationL10n.text(name)
    }
}

// A single local drag carries the selection. File URLs continue to reach the APK drop handler.
struct AppGroupDrag: Codable {
    static let type = UTType(exportedAs: "com.qx0657.phonestation.app-group-members", conformingTo: .data)
    let page: UUID
    let packages: Set<String>

    var provider: NSItemProvider {
        let provider = NSItemProvider()
        let data = try? JSONEncoder().encode(self)
        provider.registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { reply in
            reply(data, nil)
            return nil
        }
        return provider
    }
}

struct AppGroupMotion: ViewModifier {
    let active: Bool
    let id: String
    let space: Namespace.ID

    @ViewBuilder func body(content: Content) -> some View {
        if active {
            content.matchedGeometryEffect(id: id, in: space, properties: .position).transition(.opacity)
        } else {
            content
        }
    }
}

struct OptionalAppDrag: ViewModifier {
    let enabled: Bool
    let provider: () -> NSItemProvider

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.onDrag(provider) } else { content }
    }
}

struct AppGroupDropZone: ViewModifier {
    let enabled: Bool
    let move: @MainActor (AppGroupDrag) -> Void
    @StationViewState private var targeted = false

    func body(content: Content) -> some View {
        if enabled {
            content.contentShape(Rectangle())
                .background(targeted ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .onDrop(of: [AppGroupDrag.type], isTargeted: $targeted) { providers in
                    guard let provider = providers.first else { return false }
                    _ = provider.loadDataRepresentation(forTypeIdentifier: AppGroupDrag.type.identifier) { data, _ in
                        guard let data, let drag = try? JSONDecoder().decode(AppGroupDrag.self, from: data) else { return }
                        Task { @MainActor in move(drag) }
                    }
                    return true
                }
        } else { content }
    }
}

struct InlineAppGroupName: View {
    @Binding var name: String
    let creating: Bool
    let valid: Bool
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            TextField(StationL10n.text("分组名称"), text: $name)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                .focused($focused)
                .onSubmit { if valid { save() } }
                .onExitCommand(perform: cancel)
            Button(StationL10n.text(creating ? "创建" : "保存"), action: save).disabled(!valid)
            Button(StationL10n.text("取消"), action: cancel)
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .onAppear { focused = true }
    }
}
