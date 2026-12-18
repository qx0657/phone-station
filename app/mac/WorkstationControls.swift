import SwiftUI
import UniformTypeIdentifiers

struct ScreenActionRow: View {
    @ObservedObject var station: Station
    var includesFiles = false
    @Environment(\.stationTextFactor) private var factor

    var body: some View {
        let columns = factor > 1.75 ? 1 : factor > 1.25 ? 2 : includesFiles ? 4 : 3
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: StationSpace.xxs), count: columns), spacing: StationSpace.xxs) {
            ActionTile(title: station.screen.isMirroring ? "关闭投屏" : "打开投屏",
                       symbol: "display", active: station.screen.isMirroring, tint: .primary,
                       enabled: station.screen.isMirroring || station.canStartScreen) {
                station.screen.isMirroring ? station.screen.stopMirror() : station.screen.startMirror()
            }
            ActionTile(title: "截取画面", symbol: "camera", active: false, tint: .primary,
                       enabled: station.canScreenshot) { station.screenshot() }
            ActionTile(title: station.screen.isRecording
                       ? (station.screen.isStoppingRecording ? "保存中…" : "停止录屏")
                       : "开始录屏",
                       symbol: station.screen.isRecording ? "stop.circle.fill" : "record.circle",
                       active: station.screen.isRecording, tint: StationPalette.recording,
                       enabled: station.screen.isRecording ? !station.screen.isStoppingRecording : station.canStartScreen) {
                station.screen.isRecording ? station.screen.stopRecording() : station.screen.startRecording()
            }
            if includesFiles {
                ActionTile(title: "文件传送", symbol: "folder", active: false, tint: .primary, enabled: true) {
                    station.showWorkspace(.files)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(StationL10n.text("常用操作"))
    }
}

struct ControlTile: View {
    let title: String
    let symbol: String
    var active: Bool = false
    var enabled: Bool = true
    var help: String? = nil
    var helpArgument: String? = nil
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: StationSpace.xxs) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(active ? StationPalette.connected : Color.primary)
                Text(StationL10n.text(title))
                    .stationText(.micro)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: StationMetrics.controlTileHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .focused($focused)
        .background {
            HoverWash(radius: StationRadius.sm, enabled: enabled, alpha: StationChrome.controlHoverAlpha, tracksOutsideKeyWindow: true)
        }
        .overlay {
            RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                .strokeBorder(focused ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(StationL10n.text(title))
        .modifier(OptionalTileHelp(text: help, argument: helpArgument))
    }
}

private struct OptionalTileHelp: ViewModifier {
    var text: String?
    var argument: String?

    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            let shown = argument.map { StationL10n.format(text, $0) } ?? StationL10n.text(text)
            content.help(shown)
        } else {
            content
        }
    }
}

extension View {
    func stationFileDrop(_ station: Station) -> some View {
        onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in station.acceptDroppedFile(url) }
            }
            return true
        }
    }
}
