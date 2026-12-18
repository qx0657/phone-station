import AppKit
import SwiftUI

extension Station {
    /// Bind both the queued request and its reply to the route the user saw.
    func libraryCallData(_ route: WorkstationReadRoute, _ name: String, _ arguments: [String: Any] = [:],
                         timeout: TimeInterval = 45) async throws -> Data {
        let generation = operations.generation
        guard route.available, route == workstationReadRoute, operations.generation == generation else { throw CancellationError() }
        do {
            let data = try await ClipboardRPC.call(endpoint: route.endpoint, token: route.token, name: name,
                                                    arguments: arguments, timeout: timeout) { @MainActor in
                guard route == self.workstationReadRoute, self.operations.generation == generation else { throw CancellationError() }
            }
            try Task.checkCancellation()
            guard route == workstationReadRoute, operations.generation == generation else { throw CancellationError() }
            return data
        } catch {
            try Task.checkCancellation()
            guard route == workstationReadRoute, operations.generation == generation else { throw CancellationError() }
            throw error
        }
    }

    func libraryCall(_ route: WorkstationReadRoute, _ name: String, _ arguments: [String: Any] = [:],
                     timeout: TimeInterval = 45) async throws -> [String: Any] {
        let data = try await libraryCallData(route, name, arguments, timeout: timeout)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClipboardRPC.Failure(message: "手机返回的数据不完整")
        }
        return object
    }

    func libraryStat(_ route: WorkstationReadRoute, path: String, timeout: TimeInterval = 45) async throws -> (version: String, size: Int64, modified: Int64) {
        let reply = try await libraryCall(route, "files_stat", ["path": path], timeout: timeout)
        guard reply["path"] as? String == path, let version = reply["targetVersion"] as? String, !version.isEmpty,
              let size = reply["size"] as? NSNumber, let time = reply["mtime"] as? NSNumber else {
            throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。")
        }
        return (version, size.int64Value, time.int64Value)
    }

    /// Copy one original onto the Mac. Production never calls trash_put from this path.
    func deliverFile(path: String, version: String, size: Int64, route: WorkstationReadRoute,
                     to destination: URL, move: Bool, collision: NameCollision = .unique) async -> DeliveryOutcome {
        guard route.available, let owner = operations.currentOwner else { return .notSaved(.targetChanged) }
        let ticket = OperationTicket(key: OperationKey(owner: owner, taskID: UUID()),
                                     deadline: ContinuousClock().now.advanced(by: .seconds(60)))
        let source = OriginalSource(path: path, version: version, size: size)
        let courier = FileCourier(
            contract: .production,
            downloader: ShareOriginalDownload(endpoint: route.endpoint, token: route.token),
            collision: collision,
            currentOwner: { [weak self] in self?.operations.currentOwner },
            stat: { [weak self] source, _ in
                guard let self else {
                    throw OperationFault(layer: .local, code: .cancelled, rawCode: nil, phase: .replied, message: "已取消")
                }
                let fresh = try await self.libraryStat(route, path: source.path)
                guard let live = self.operations.currentOwner else {
                    throw OperationFault(layer: .local, code: .targetChanged, rawCode: nil, phase: .replied, message: "文件已变化，请刷新后再试。")
                }
                return DeliveryStat(path: source.path, version: fresh.version, size: fresh.size, deviceID: live.deviceID)
            },
            trash: { _, _ in .lost }
        )
        return await courier.receive(source, ticket: ticket, destination: destination, move: move)
    }
}

struct LibrarySearch: View {
    let prompt: String
    @Binding var text: String
    var searchFocused: FocusState<Bool>.Binding?
    var body: some View {
        HStack(spacing: StationSpace.xxs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(StationL10n.text(prompt), text: $text)
                .textFieldStyle(.plain)
                .stationText(.body)
                .modifier(SearchFieldFocus(searchFocused: searchFocused))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(StationL10n.text("清除搜索"))
            }
        }
        .padding(.horizontal, StationSpace.xs)
        .padding(.vertical, StationSpace.xxs)
        .frame(minHeight: StationMetrics.searchFieldHeight)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StationRadius.xs, style: .continuous)
                .strokeBorder(.primary.opacity(0.12))
        }
    }
}

private struct SearchFieldFocus: ViewModifier {
    var searchFocused: FocusState<Bool>.Binding?
    @ViewBuilder func body(content: Content) -> some View {
        if let searchFocused { content.focused(searchFocused) } else { content }
    }
}

struct LibraryButton: View {
    let title: String
    let symbol: String
    var iconOnly = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            if iconOnly { Image(systemName: symbol).frame(minWidth: 16) }
            else { Label(StationL10n.text(title), systemImage: symbol) }
        }
        .help(StationL10n.text(title))
        .accessibilityLabel(StationL10n.text(title))
    }
}

struct LibraryMessage: View {
    let symbol: String
    let title: String
    var detail = ""
    var loading = false
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: StationSpace.sm) {
            if loading { ProgressView().controlSize(.regular) }
            else { Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(.secondary) }
            Text(StationL10n.text(title))
                .stationText(.sectionTitle)
            if !detail.isEmpty {
                Text(StationL10n.text(detail))
                    .stationText(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle { Button(StationL10n.text(actionTitle), action: action).buttonStyle(.bordered) }
        }
        .multilineTextAlignment(.center)
        .padding(StationSpace.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LibraryConnection: View {
    @ObservedObject var station: Station
    let detail: String
    var body: some View {
        LibraryMessage(symbol: "iphone", title: station.isPhonePaused ? "手机工位已暂停" : "等待手机连接",
                       detail: detail, actionTitle: "连接设置") { station.showSettings(.connection) }
    }
}

struct LibraryReadError: View {
    @ObservedObject var station: Station
    let message: String
    var actionTitle = "重新读取"
    var retry: () -> Void
    var body: some View {
        VStack(spacing: StationSpace.xs) {
            LibraryMessage(symbol: "exclamationmark.circle", title: "暂时无法读取", detail: message,
                           actionTitle: actionTitle, action: retry).fixedSize(horizontal: false, vertical: true)
            if actionTitle != "查看连接与权限" {
                Button(StationL10n.text("查看连接与权限")) { station.showSettings(.connection) }
                    .buttonStyle(.link)
                    .stationText(.body)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    func librarySurface() -> some View {
        background(StationPalette.tile, in: RoundedRectangle(cornerRadius: StationRadius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: StationRadius.md, style: .continuous)
                    .strokeBorder(.primary.opacity(0.10))
                    .allowsHitTesting(false)
            }
    }

    func libraryPageInsets() -> some View {
        padding(.horizontal, StationSpace.pageHorizontal)
            .padding(.bottom, StationSpace.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
