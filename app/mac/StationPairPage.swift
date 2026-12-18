import SwiftUI

struct StationPairPage: View {
    @ObservedObject var station: Station
    @StationViewState private var manual = ""
    @StationViewState private var notice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StationBackHeader(station: station, title: StationL10n.text("工位配对"), settings: true)
            StationPageScroll(maxHeight: 420) {
                VStack(alignment: .leading, spacing: StationSpace.md) {
                    Text(StationL10n.text("在这里检查邀请码的格式。收到配对请求后，请到手机的「连接设置 → 工位配对」中确认。"))
                        .stationText(.body).foregroundStyle(StationPalette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField(StationL10n.text("12 位邀请码"), text: $manual)
                        .stationText(.body)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(StationL10n.text("12 位邀请码"))
                        .onChange(of: manual) { _, _ in notice = "" }
                    Button(StationL10n.text("检查格式")) {
                        notice = StationInvite.explain(manual)
                    }
                    .stationText(.body)
                    .buttonStyle(.bordered)
                    .disabled(manual.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !notice.isEmpty {
                        Text(StationL10n.text(notice))
                            .stationText(.body)
                            .foregroundStyle(notice.contains("格式正确") ? StationPalette.connected : StationPalette.recording)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .stationPageContent()
            }
        }
    }
}
