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
}

struct LibrarySearch: View {
    let prompt: String
    @Binding var text: String
    var searchFocused: FocusState<Bool>.Binding?
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(StationL10n.text(prompt), text: $text)
                .textFieldStyle(.plain).font(.system(size: 13))
                .modifier(SearchFieldFocus(searchFocused: searchFocused))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(StationL10n.text("清除搜索"))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3.5)
        .frame(minHeight: 24)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)) }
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
        .help(StationL10n.text(title)).accessibilityLabel(StationL10n.text(title))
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
        VStack(spacing: 10) {
            if loading { ProgressView().controlSize(.regular) }
            else { Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(.secondary) }
            Text(StationL10n.text(title)).stationFont(size: 16, weight: .semibold)
            if !detail.isEmpty {
                Text(StationL10n.text(detail)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle { Button(StationL10n.text(actionTitle), action: action).buttonStyle(.bordered) }
        }
        .multilineTextAlignment(.center).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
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
        VStack(spacing: 8) {
            LibraryMessage(symbol: "exclamationmark.circle", title: "暂时无法读取", detail: message,
                           actionTitle: actionTitle, action: retry).fixedSize(horizontal: false, vertical: true)
            if actionTitle != PhotoRead.permissionAction {
                Button(StationL10n.text(PhotoRead.permissionAction)) { station.showSettings(.connection) }.buttonStyle(.link)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    func librarySurface() -> some View {
        background(StationPalette.tile, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.10)).allowsHitTesting(false) }
    }

    func libraryPageInsets() -> some View {
        padding(.horizontal, 28).padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
