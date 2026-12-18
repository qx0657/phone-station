import AppKit
import ApplicationServices
import Combine
import OSLog
import ServiceManagement
import SwiftUI

@main
@MainActor
final class PhoneStationApp: NSObject, NSApplicationDelegate {
    // NSApplication does not retain its delegate. Keep this instance alive for the app's lifetime.
    private static let retainedDelegate = PhoneStationApp()
    /// Visible status items on this Mac use preferred positions around 350–570.
    /// Hidden Bar's separator is 608 and its collapsed control is near 5624. This app had
    /// saved 5656, which leaves the window off the menu bar while `isVisible` stays true.
    /// Control Center reads the value when the process creates its first status item.
    private static let preferredPositionKey = "NSStatusItem Preferred Position Item-0"
    private static let visiblePreferredPosition = 400.0
    private let logger = Logger(subsystem: "com.qx0657.phonestation", category: "lifecycle")
    private let station = Station()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let quickCommands = QuickCommandPopover()
    private var workspaceWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var workspaceSubscription: AnyCancellable?
    private var settingsSubscription: AnyCancellable?
    private var menuBarPhase: WorkstationConnection.Phase?
    private var menuBarShowsBusy: Bool?
    private var menuBarShowsAttention: Bool?
    private var appearanceSubscription: AnyCancellable?
    private var settingsTitleSubscription: AnyCancellable?
    /// Clicks in other apps never reach an `LSUIElement` popover, so `.transient` stays open.
    private var outsideClickMonitor: Any?
    private var localDismissMonitor: Any?
    private var escapeMonitor: Any?

    static func main() {
        if CommandLine.arguments.dropFirst().contains("--register-station") {
            let result = StationService.register()
            fputs(result + "\n", stdout)
            exit(result == "enabled" || result == "registered" || result == "approval" ? 0 : 1)
        }
        if CommandLine.arguments.dropFirst().contains("--unregister-station") {
            do {
                try SMAppService.agent(plistName: StationService.plistName).unregister()
                fputs("unregistered\n", stdout)
                exit(0)
            } catch {
                fputs("error\n", stderr)
                exit(1)
            }
        }
        let app = NSApplication.shared
        app.delegate = retainedDelegate
        app.setActivationPolicy(.accessory)
        exposeToAccessibility()
        app.run()
    }

    /// 菜单栏应用没有 Dock 图标。不打开这项时，辅助功能看不到面板和设置窗口。
    static func exposeToAccessibility() {
        let element = AXUIElementCreateApplication(getpid())
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.exposeToAccessibility()
        station.appearance.applyTheme()
        repairPreferredPositionIfNeeded()
        installMainMenu()
        if station.alwaysShowInDock { NSApp.setActivationPolicy(.regular) }
        installStatusItem()
        installEscapeMonitor()
        settingsTitleSubscription = station.$settingsPage
            .combineLatest(station.$featureGroup)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, let window = self.settingsWindow else { return }
                    let title = self.station.settingsWindowTitle
                    if window.title != title { window.title = title }
                }
            }
        appearanceSubscription = station.appearance.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.menuBarPhase = nil
                self.applyMenuBar()
                self.settingsWindow?.title = self.station.settingsWindowTitle
                self.workspaceWindow?.title = self.station.workspaceWindowTitle
                NotificationBannerCenter.shared.refreshAppearance()
                self.station.screen.refreshMirrorChrome()
            }
        }
        if station.workspaceOpen { syncWorkspace(true) }
        schedulePlacementLog()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let path = urls.compactMap(FileShare.folderFromShortcut).first else { return }
        station.phoneFiles.open(path)
        station.showWorkspace(.files)
        if statusItem != nil { syncWorkspace(true) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        station.phoneVolume.prepareToQuit { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        station.camera.stop()
        station.microphone.stop(synchronous: true)
        station.link.stopWatch()
        station.mcp.stopWatch()
        station.stopLocalEvents()
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else {
            fputs("无法创建菜单栏图标。\n", stderr)
            NSApplication.shared.terminate(nil)
            return
        }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePopover)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let openSettings = NSAccessibilityCustomAction(name: StationL10n.text("设置")) { [weak self] in
            guard let self else { return false }
            self.station.showSettings(.settingsGeneral)
            return true
        }
        button.setAccessibilityCustomActions([openSettings])
        statusItem = item
        station.link.onMenuIcon = { [weak self] _ in
            self?.applyMenuBar()
        }
        applyMenuBar()

        let panel = NSPopover()
        panel.behavior = .transient
        panel.animates = false
        panel.delegate = self
        let host = NSHostingController(rootView: ControlCenter(station: station, quickCommands: quickCommands))
        host.sizingOptions = .preferredContentSize
        panel.contentSize = NSSize(width: StationMetrics.controlCenterWidth, height: 420)
        panel.contentViewController = host
        popover = panel
        workspaceSubscription = station.$workspaceOpen.dropFirst().sink { [weak self] open in
            DispatchQueue.main.async { self?.syncWorkspace(open) }
        }
        settingsSubscription = station.$settingsOpen.dropFirst().sink { [weak self] open in
            DispatchQueue.main.async { self?.syncSettings(open) }
        }
        station.onPresentSettings = { [weak self] in
            // 这次点击落在主窗口上。等点击结束再前置，避免主窗口把 key window 拿回去。
            DispatchQueue.main.async { self?.raiseSettingsWindow() }
        }
        NotificationBannerCenter.shared.onOpen = { [weak self] in
            self?.station.relayTab = .notifications
            self?.station.showWorkspace(.relay)
        }
        station.link.startWatch()
        station.microphone.start()
        station.mcp.startWatch()
        station.startLocalEvents()
        watchMenuBarSources()
    }

    private var iconWatch = Set<AnyCancellable>()

    private func watchMenuBarSources() {
        let refresh: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                self?.applyMenuBar()
            }
        }
        station.mcp.objectWillChange.sink { _ in refresh() }.store(in: &iconWatch)
        station.screen.objectWillChange.sink { _ in refresh() }.store(in: &iconWatch)
        station.microphone.objectWillChange.sink { _ in refresh() }.store(in: &iconWatch)
        station.remoteControls.objectWillChange.sink { _ in refresh() }.store(in: &iconWatch)
        station.health.objectWillChange.sink { _ in refresh() }.store(in: &iconWatch)
    }

    private func applyMenuBar() {
        guard let button = statusItem?.button else { return }
        let connection = station.workstationConnection
        let showConnected = connection.phase == .online
        let busy = station.screen.isRecording || station.microphone.status == .receiving || station.remoteControls.findingPhone
        let attention = showConnected && !station.health.issues.isEmpty
        let description = Self.menuBarDescription(phase: connection.phase, busy: busy, attention: attention)
        if menuBarPhase != connection.phase || menuBarShowsBusy != busy || menuBarShowsAttention != attention {
            menuBarPhase = connection.phase
            menuBarShowsBusy = busy
            menuBarShowsAttention = attention
            button.image = menuBarImage(phase: connection.phase, busy: busy, attention: attention, description: description)
            logger.notice("Menu bar connection: \(connection.title, privacy: .public)")
        }
        let name = StationL10n.text(station.workstationDeviceName)
        let tip = StationL10n.format("手机工位：{0}", connection.summary) + "\n" + name
        if button.toolTip != tip {
            button.toolTip = tip
        }
        if button.accessibilityLabel() != description {
            button.setAccessibilityLabel(description)
        }
    }

    private static func menuBarDescription(phase: WorkstationConnection.Phase, busy: Bool, attention: Bool) -> String {
        switch phase {
        case .paused: return StationL10n.text("手机已暂停")
        case .checking: return StationL10n.text("确认连接中")
        case .offline: return StationL10n.text("手机未连接")
        case .online: break
        }
        if attention { return StationL10n.text("手机需要处理") }
        if busy { return StationL10n.text("手机正在使用") }
        return StationL10n.text("手机已连接")
    }

    /// Do not assign `size` on this image. A 12×12 box clips the symbol and the slot looks empty.
    /// Both symbols share a point size so the status item does not jump when the link changes.
    private func menuBarImage(phase: WorkstationConnection.Phase, busy: Bool, attention: Bool, description: String) -> NSImage {
        let symbolName: String
        switch phase {
        case .offline, .paused: symbolName = "iphone.slash"
        case .checking: symbolName = "iphone"
        case .online: symbolName = attention ? "iphone.badge.exclamationmark" : busy ? "iphone.radiowaves.left.and.right" : "iphone"
        }
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: description)?
            .withSymbolConfiguration(config) {
            symbol.isTemplate = true
            return symbol
        }
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            NSColor.black.setStroke()
            let body = NSBezierPath(roundedRect: NSRect(x: 4.5, y: 1, width: 9, height: 16),
                                    xRadius: 2.2, yRadius: 2.2)
            body.lineWidth = 1.6
            body.stroke()
            if phase == .offline || phase == .paused {
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 3, y: 16))
                slash.line(to: NSPoint(x: 15, y: 2))
                slash.lineWidth = 1.6
                slash.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private func repairPreferredPositionIfNeeded() {
        let defaults = UserDefaults.standard
        let value = (defaults.object(forKey: Self.preferredPositionKey) as? NSNumber)?.doubleValue
        let usable = value.map { $0.isFinite && $0 >= 80 && $0 <= 600 } ?? false
        if !usable {
            defaults.set(Self.visiblePreferredPosition, forKey: Self.preferredPositionKey)
        }
    }

    private func schedulePlacementLog() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            let frame = self.statusItem?.button?.window?.frame ?? .zero
            let onBar = NSScreen.screens.contains { screen in
                let band = NSRect(x: screen.frame.minX, y: screen.frame.maxY - 36,
                                  width: screen.frame.width, height: 36)
                return band.contains(NSPoint(x: frame.midX, y: frame.midY))
            }
            self.logger.notice(
                "Menu bar status item settled, on bar: \(onBar, privacy: .public), window: \(NSStringFromRect(frame), privacy: .public)")
        }
    }

    @objc private func togglePopover() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showPhoneMenu()
            return
        }
        guard let popover else { return }
        if popover.isShown {
            popover.close()
        } else {
            showMainPanel(offerPairing: true)
        }
    }

    private func showPhoneMenu() {
        guard let button = statusItem?.button else { return }
        quickCommands.dismiss()
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            return entry
        }
        menu.addItem(item(StationL10n.text("打开手机工位"), #selector(openWorkspaceFromMenu)))
        menu.addItem(item(StationL10n.text("投屏"), #selector(toggleMirrorFromMenu)))
        menu.addItem(item(StationL10n.text("截图"), #selector(screenshotFromMenu)))
        menu.addItem(item(StationL10n.text("录屏"), #selector(toggleRecordFromMenu)))
        menu.addItem(item(StationL10n.text("找手机"), #selector(toggleFindPhoneFromMenu)))
        let phones = station.link.phones
        if phones.count > 1 {
            let phonesMenu = NSMenu()
            for seat in phones {
                let title = StationL10n.text(seat.transport) + " · " + seat.identity
                let entry = NSMenuItem(title: title, action: #selector(choosePhone(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = seat.serial
                let current = station.link.serial
                entry.state = current == seat.serial || seat.aliases.contains(current ?? "") ? .on : .off
                phonesMenu.addItem(entry)
            }
            let parent = NSMenuItem(title: StationL10n.text("切换手机"), action: nil, keyEquivalent: "")
            parent.submenu = phonesMenu
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        appendSavedCommands(to: menu)
        if station.commands.canOpenShell {
            menu.addItem(menuItem(StationL10n.text(station.commands.shellTitle), #selector(openShellFromMenu), ""))
        }
        menu.addItem(.separator())
        menu.addItem(item(StationL10n.text("设置"), #selector(openSettingsFromMenu)))
        menu.addItem(item(StationL10n.text("退出"), #selector(quitFromMenu)))
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    private func appendSavedCommands(to menu: NSMenu) {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let items = StatusBarCommandMenu.submenu(
            commands: station.commands.commands,
            enabled: { station.commands.disabledReason(for: $0) == nil })
        for item in items {
            switch item {
            case .empty:
                let entry = NSMenuItem(title: StationL10n.text("还没有保存的命令。"), action: nil, keyEquivalent: "")
                entry.isEnabled = false
                submenu.addItem(entry)
            case .command(let id, let title, let enabled):
                let entry = NSMenuItem(title: title, action: #selector(runSavedCommand(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = id.uuidString
                entry.isEnabled = enabled
                if let command = station.commands.commands.first(where: { $0.id == id }) {
                    let reason = station.commands.disabledReason(for: command)
                    entry.toolTip = reason.map { StationL10n.text($0) } ?? command.arguments
                }
                submenu.addItem(entry)
            }
        }
        let parent = NSMenuItem(title: StationL10n.text("快捷命令"), action: nil, keyEquivalent: "")
        parent.submenu = submenu
        parent.isEnabled = true
        menu.addItem(parent)
    }

    @objc private func runSavedCommand(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = UUID(uuidString: raw),
              let command = station.commands.commands.first(where: { $0.id == id }) else { return }
        station.commands.run(command)
    }

    @objc private func openShellFromMenu() { station.commands.openDeviceShell() }

    @objc private func choosePhone(_ sender: NSMenuItem) {
        guard let serial = sender.representedObject as? String else { return }
        station.link.selectPhone(serial)
    }

    private func togglePopoverFromMenu() {
        showMainPanel(offerPairing: true)
    }

    private func showMainPanel(offerPairing: Bool) {
        if offerPairing && station.link.needsWirelessPairing {
            station.showSettings(.connection)
            return
        }
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func syncWorkspace(_ open: Bool) {
        if open {
            _ = ensureWorkspaceWindow()
            NSApp.setActivationPolicy(.regular)
            raiseWorkspaceWindow()
        } else {
            workspaceWindow?.orderOut(nil)
        }
        applyPresence()
    }

    /// 打开或再次激活时，已在屏幕上的主窗口也要到最前并成为 key window。
    private func raiseWorkspaceWindow() {
        guard let window = workspaceWindow else { return }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func syncSettings(_ open: Bool) {
        if open {
            raiseSettingsWindow()
        } else {
            settingsWindow?.orderOut(nil)
        }
        applyPresence()
    }

    /// 打开或再次点设置入口时，已经在屏幕上的设置窗口也要到最前并成为 key window。
    private func raiseSettingsWindow() {
        guard station.settingsOpen else { return }
        let window = ensureSettingsWindow()
        window.title = station.settingsWindowTitle
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func ensureWorkspaceWindow() -> NSWindow {
        if let workspaceWindow { return workspaceWindow }
        let host = NSHostingController(rootView: WorkstationView(station: station))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.minSize = NSSize(width: 900, height: 560)
        window.setContentSize(NSSize(width: 1120, height: 740))
        window.title = station.workspaceWindowTitle
        window.isReleasedWhenClosed = false
        window.delegate = self
        applyDeskWindow(window)
        workspaceWindow = window
        return window
    }

    private func ensureSettingsWindow() -> NSWindow {
        if let settingsWindow { return settingsWindow }
        let host = NSHostingController(rootView: SettingsView(station: station))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.minSize = NSSize(width: 760, height: 520)
        window.setContentSize(NSSize(width: 920, height: 660))
        window.title = station.settingsWindowTitle
        window.isReleasedWhenClosed = false
        window.delegate = self
        applyDeskWindow(window)
        settingsWindow = window
        return window
    }

    /// No drawn title. The close buttons sit on the same surface as the content.
    private func applyDeskWindow(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.backgroundColor = StationPalette.windowBackground
    }

    private func applyPresence() {
        let regular = station.alwaysShowInDock || station.workspaceOpen || station.settingsOpen
        let policy: NSApplication.ActivationPolicy = regular ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(menuItem(StationL10n.text("关于手机工位"), #selector(openAboutFromMenu), ""))
        appMenu.addItem(.separator())
        appMenu.addItem(menuItem(StationL10n.text("设置…"), #selector(openSettingsFromMenu), ","))
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: StationL10n.text("退出手机工位"), action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        let editItem = NSMenuItem()
        main.addItem(editItem)
        editItem.submenu = StationEditMenu.make()
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: StationL10n.text("窗口"))
        windowItem.submenu = windowMenu
        windowMenu.addItem(menuItem(StationL10n.text("手机工位"), #selector(openWorkspaceFromMenu), "1"))
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    private func menuItem(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openWorkspaceFromMenu() {
        station.showWorkspace(station.page == .editCommand ? .commands : station.page)
        raiseWorkspaceWindow()
    }
    @objc private func openSettingsFromMenu() { station.showSettings(station.settingsOpen ? station.settingsPage : .settingsGeneral) }
    @objc private func openAboutFromMenu() { station.showSettings(.about) }
    @objc private func quitFromMenu() { station.quit() }
    @objc private func toggleMirrorFromMenu() {
        station.screen.isMirroring ? station.screen.stopMirror() : station.screen.startMirror()
    }
    @objc private func screenshotFromMenu() { station.screenshot() }
    @objc private func toggleRecordFromMenu() {
        station.screen.isRecording ? station.screen.stopRecording() : station.screen.startRecording()
    }
    @objc private func toggleFindPhoneFromMenu() {
        station.remoteControls.setFindPhone(!station.remoteControls.findingPhone)
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.closeFromOutsideClick(at: point)
            }
        }
        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.closeFromOutsideClick(at: point)
            }
            return event
        }
    }

    /// Hardware Escape reaches this monitor even when a list or field has focus.
    /// SwiftUI `onExitCommand` stays as the same policy for events this monitor does not swallow.
    private func installEscapeMonitor() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, !event.isARepeat else { return event }
            if !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                return event
            }
            let swallow = MainActor.assumeIsolated { self?.handleEscape() ?? false }
            return swallow ? nil : event
        }
    }

    private func handleEscape() -> Bool {
        let key = NSApp.keyWindow
        if key != nil && (key === workspaceWindow || key === settingsWindow) {
            return station.performEscape(settings: key === settingsWindow)
        }
        guard popover?.isShown == true else { return false }
        if quickCommands.dismiss() { return true }
        if station.dialog != nil {
            station.dialog = nil
            return true
        }
        logger.notice("Menu bar panel closed from Escape")
        popover?.close()
        return true
    }

    private func removeDismissMonitors() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localDismissMonitor {
            NSEvent.removeMonitor(localDismissMonitor)
            self.localDismissMonitor = nil
        }
    }

    /// The status item handles its own toggle. Closing here as well would reopen on the same click.
    private func closeFromOutsideClick(at point: NSPoint) {
        guard popover?.isShown == true, !clickHitsStatusItem(point), !quickCommands.contains(point) else { return }
        if clickHitsPopover(point) {
            if !quickCommands.anchorContains(point) { quickCommands.dismiss() }
            return
        }
        logger.notice("Menu bar panel closed from an outside click")
        // AppKit's close() also dismisses the popover anchored to Quick commands.
        popover?.close()
    }

    private func clickHitsStatusItem(_ point: NSPoint) -> Bool {
        guard let button = statusItem?.button, let window = button.window else { return false }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        return rect.contains(point)
    }

    private func clickHitsPopover(_ point: NSPoint) -> Bool {
        guard let window = popover?.contentViewController?.view.window else { return false }
        return window.frame.contains(point)
    }
}

extension PhoneStationApp: NSPopoverDelegate {
    func popoverDidShow(_ notification: Notification) {
        Self.exposeToAccessibility()
        if let view = popover?.contentViewController?.view {
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.group)
            view.setAccessibilityLabel(StationL10n.text("手机工位"))
            view.window?.setAccessibilityElement(true)
            view.window?.setAccessibilityRole(.window)
            view.window?.setAccessibilityLabel(StationL10n.text("手机工位"))
            statusItem?.button?.setAccessibilityChildren([view])
        }
        station.panelVisible = true
        station.remoteControls.monitoring = true
        station.refresh()
        station.remoteControls.refresh()
        installDismissMonitors()
    }

    func popoverDidClose(_ notification: Notification) {
        quickCommands.dismiss()
        statusItem?.button?.setAccessibilityChildren(nil)
        let keepSettings = station.settingsOpen
        station.panelVisible = false
        removeDismissMonitors()
        if keepSettings { return }
        station.pairing.stop()
        station.dialog = nil
        station.remoteControls.monitoring = false
        station.files.dismissPreview()
    }
}

extension PhoneStationApp: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === workspaceWindow {
            station.screen.handleWorkspaceWindowClosed()
            station.workspaceOpen = false
        }
        if window === settingsWindow {
            station.settingsOpen = false
            station.pairing.stop()
        }
        DispatchQueue.main.async { self.applyPresence() }
    }

    /// 点 Dock 或再次打开时，已可见的主窗口留在当前页，只提到最前。没有可见窗口时才打开主窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag {
            if station.workspaceOpen { raiseWorkspaceWindow() }
            return true
        }
        station.showWorkspace(station.page)
        raiseWorkspaceWindow()
        return true
    }
}
