import SwiftUI
import UniformTypeIdentifiers

struct ScreenActionRow: View {
    @ObservedObject var station: Station
    var includesFiles = false
    @Environment(\.stationTextFactor) private var factor

    var body: some View {
        let columns = factor > 1.75 ? 1 : factor > 1.25 ? 2 : includesFiles ? 4 : 3
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(active ? StationPalette.connected : Color.primary)
                Text(StationL10n.text(title))
                    .font(.system(size: 11))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(StationL10n.text(title))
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
