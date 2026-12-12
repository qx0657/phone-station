import SwiftUI

struct WorkstationView: View {
    @ObservedObject var station: Station

    private let pages: [StationPage] = [
        .overview, .screen, .files, .photos, .apps, .cleanup, .relay, .peripherals, .ai, .commands, .activity, .discover
    ]

    var body: some View {
        StationDialogOverlay(station: station, settings: false) {
            HStack(spacing: 0) {
                DeskRail(title: "手机工位", mark: "laptopcomputer.and.iphone",
                         pages: pages, current: station.page.sidebarSection,
                         choose: station.showWorkspace) {
                    DeskDestination(title: "设置", mark: "gearshape") {
                        station.showSettings(.settingsGeneral)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if station.page != .overview && !station.page.isWorkspaceNested {
                        DeskPageHeading(title: station.page.title) {
                            DeskDeviceMenu(station: station, compact: true)
                        }
                    }
                    pageContent
                        .padding(.top, station.page.isWorkspaceNested ? 20 : 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 900, minHeight: 560)
            .background(StationPalette.background)
            .ignoresSafeArea(edges: .top)
        }
        .task { station.refresh() }
    }

    @ViewBuilder private var pageContent: some View {
        switch station.page {
        case .overview:
            OverviewPage(station: station)
        case .screen:
            ScreenWorkspace(station: station)
        case .files:
            FilesWorkspace(station: station).id(station.workstationReadRoute)
        case .photos:
            PhotosPage(station: station).id(station.workstationReadRoute)
        case .apps:
            AppsPage(station: station).id(station.workstationReadRoute)
        case .cleanup:
            CleanupPage(station: station).id(station.workstationReadRoute)
        case .relay:
            RelayPage(station: station)
        case .peripherals:
            PeripheralsPage(station: station)
        case .ai:
            McpPage(station: station)
        case .commands:
            CommandsPage(station: station)
        case .activity:
            ActivityPage(station: station)
        case .discover:
            DiscoverPage(station: station)
        case .editCommand:
            CommandEditor(commands: station.commands)
                .id(station.commands.commandDraftToken)
        case .connection, .stationPair, .remoteRelay, .features, .remotePermissions, .settingsGeneral, .about:
            EmptyView()
        }
    }
}

/// Both windows keep navigation in the same place, including at large text sizes.
struct DeskRail<Footer: View>: View {
    let title: String
    let mark: String
    let pages: [StationPage]
    let current: StationPage
    let choose: (StationPage) -> Void
    @ViewBuilder var footer: () -> Footer
    @Environment(\.stationTextFactor) private var textFactor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(StationL10n.text(title)).stationFont(size: 16, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: mark)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(StationPalette.deviceInk)
                    .frame(width: 31, height: 31)
                    .background(StationPalette.deviceSurface, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.top, 47)
            .padding(.bottom, 22)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(pages, id: \.self) { page in
                        DeskDestination(title: page.title, mark: page.mark, selected: page == current) { choose(page) }
                            .padding(.top, [.screen, .relay, .ai, .activity, .discover].contains(page) ? 7 : 0)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
            }
            .frame(maxHeight: .infinity)

            footer()
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
        }
        .frame(width: min(258, max(208, 208 * textFactor)))
        .background(StationPalette.rail)
        .overlay(alignment: .trailing) { Divider().accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
    }
}

struct DeskDestination: View {
    let title: String
    let mark: String
    var selected: Bool = false
    let choose: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: mark)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationFont(size: 14, weight: selected ? .semibold : .regular)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.primary.opacity(selected ? 1 : 0.78))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 33)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .focused($focused)
        .background {
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(selected ? 0.085 : 0))
            HoverWash(radius: 7)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(focused ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DeskPageHeading<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(StationL10n.text(title))
                .stationFont(size: 26, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            accessory()
        }
        .padding(.horizontal, 28)
        .padding(.top, 32)
        .padding(.bottom, 20)
    }
}

/// Keep the device menu reachable on every root page. A single-device heading is static.
struct DeskDeviceMenu: View {
    @ObservedObject var station: Station
    var compact = false

    var body: some View {
        if station.link.phones.count > 1 {
            Menu {
                ForEach(station.link.phones, id: \.serial) { seat in
                    Button(StationL10n.text(seat.transport) + " · " + seat.identity) {
                        station.link.selectPhone(seat.serial)
                    }
                }
            } label: { name }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)
        } else if compact {
            Button { station.showSettings(.connection) } label: { name }
                .buttonStyle(.plain)
                .help(StationL10n.text("连接设置与配对"))
        } else {
            name.accessibilityAddTraits(.isHeader)
        }
    }

    private var name: some View {
        HStack(spacing: 6) {
            if compact { Image(systemName: "iphone").accessibilityHidden(true) }
            Text(StationL10n.text(station.workstationDeviceName))
                .stationFont(size: compact ? 12 : 31, weight: compact ? .medium : .semibold)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(compact ? Color.secondary : StationPalette.deviceInk)
    }
}
