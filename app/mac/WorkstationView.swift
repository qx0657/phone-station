import SwiftUI

struct WorkstationView: View {
    @ObservedObject var station: Station

    private let pages: [StationPage] = [
        .overview, .screen, .files, .relay, .peripherals, .ai, .commands, .activity, .discover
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
                        .padding(.top, station.page.isWorkspaceNested ? StationSpace.lg : 0)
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
            FilesWorkspace(station: station)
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
                Text(StationL10n.text(title))
                    .stationText(.sectionTitle)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: mark)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(StationPalette.deviceInk)
                    .frame(width: 32, height: 32)
                    .background(StationPalette.deviceSurface, in: RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, StationSpace.md)
            .padding(.top, 44)
            .padding(.bottom, StationSpace.lg)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(pages, id: \.self) { page in
                        DeskDestination(title: page.title, mark: page.mark, selected: page == current) { choose(page) }
                            .padding(.top, [.screen, .relay, .ai, .activity, .discover].contains(page) ? StationSpace.xs : 0)
                    }
                }
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, 2)
            }
            .frame(maxHeight: .infinity)

            footer()
                .padding(.horizontal, StationSpace.sm)
                .padding(.vertical, StationSpace.sm)
        }
        .frame(width: min(StationMetrics.sidebarMaxWidth, max(StationMetrics.sidebarMinWidth, StationMetrics.sidebarMinWidth * textFactor)))
        .background(StationPalette.rail)
        .overlay(alignment: .trailing) { StationRows.verticalDivider.accessibilityHidden(true) }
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
            HStack(spacing: StationSpace.xs) {
                Image(systemName: mark)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .frame(width: StationMetrics.rowIconWidth)
                    .accessibilityHidden(true)
                Text(StationL10n.text(title))
                    .stationText(.body, weight: selected ? .semibold : .regular)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.primary.opacity(selected ? 1 : 0.78))
            .padding(.horizontal, StationSpace.sm)
            .padding(.vertical, 6)
            .frame(minHeight: StationMetrics.sidebarItemHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFadeStyle())
        .focused($focused)
        .background {
            RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
                .fill(Color.primary.opacity(selected ? 0.085 : 0))
            HoverWash(radius: StationRadius.sm)
        }
        .overlay {
            RoundedRectangle(cornerRadius: StationRadius.sm, style: .continuous)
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
        HStack(alignment: .firstTextBaseline, spacing: StationSpace.md) {
            Text(StationL10n.text(title))
                .stationText(.pageTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            accessory()
        }
        .padding(.horizontal, StationSpace.pageHorizontal)
        .padding(.top, 32)
        .padding(.bottom, StationSpace.lg)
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
        HStack(spacing: StationSpace.xxs) {
            if compact { Image(systemName: "iphone").accessibilityHidden(true) }
            Text(StationL10n.text(station.workstationDeviceName))
                .stationText(compact ? .label : .deviceTitle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(compact ? Color.secondary : StationPalette.deviceInk)
    }
}
