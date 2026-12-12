import SwiftUI

struct SettingsView: View {
    @ObservedObject var station: Station

    var body: some View {
        StationDialogOverlay(station: station, settings: true) {
            HStack(spacing: 0) {
                DeskRail(title: "设置", mark: "gearshape",
                         pages: [.connection, .features, .settingsGeneral, .about],
                         current: station.settingsPage.settingsSection, choose: { page in
                    if page == .features { station.showAllFeatures() } else { station.showSettings(page) }
                }) { EmptyView() }
                settingsCanvas
            }
            .frame(minWidth: 760, minHeight: 520)
            .background(StationPalette.background)
            .ignoresSafeArea(edges: .top)
        }
    }

    private var settingsCanvas: some View {
        VStack(alignment: .leading, spacing: 0) {
            if station.settingsPage.isSettingsNested {
                settingsContent.padding(.top, 20)
            } else {
                DeskPageHeading(title: station.settingsPage == .features ? station.featureGroup?.title ?? station.settingsPage.title : station.settingsPage.title) { EmptyView() }
                settingsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var settingsContent: some View {
        switch station.settingsPage {
        case .connection:
            ConnectionPage(station: station)
        case .stationPair:
            StationPairPage(station: station)
        case .remoteRelay:
            RemoteRelayPage(station: station, mcp: station.mcp)
        case .features:
            FeaturesPage(station: station)
        case .remotePermissions:
            RemotePermissionsPage(station: station)
        case .settingsGeneral:
            MorePage(station: station)
        case .about:
            AboutPage(station: station)
        case .overview, .screen, .files, .photos, .apps, .cleanup, .relay, .peripherals, .ai, .commands, .activity, .discover, .editCommand:
            EmptyView()
        }
    }
}
