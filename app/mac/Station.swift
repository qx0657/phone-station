import AppKit
import Combine
import Foundation

/// 各页各自的状态在对应的 session 里。这里只负责把它们接上，并在页面之间跳转。
@MainActor
final class Station: ObservableObject {
    let feedback: StationFeedback
    let appearance = StationAppearance.shared
    let link: LinkSession
    let screen: ScreenSession
    let torch: TorchSession
    let microphone = MicrophoneSession()
    let camera = CameraSession()
    let files: RecentFilesSession
    let transfers = TransferQueue()
    let phoneFiles = PhoneFilesModel()
    let phoneVolume = PhoneVolumeController()
    let library = LibraryCache()
    let installs: InstallCoordinator
    let activity = ActivityListModel()
    let commands: CommandSession
    let login: LoginSession
    let mcp: McpSession
    let mt: MtAccessSession
    let setup: SetupSession
    let clipboard: ClipboardSession
    let notifications: NotificationSession
    let remoteEvents = RemoteEventSession()
    let localEvents = LocalEventSession()
    let health: DeviceHealthSession
    let remoteControls: RemoteControlsSession
    let pairing = WirelessPairingSession()
    let operations: OperationLedger
    private var operationFingerprint: String?
    private var workspaceNavigation = StationNavigation(home: .overview)
    private var settingsNavigation = StationNavigation(home: .settingsGeneral)
    private var suppressWorkspaceNavigation = false
    private var suppressSettingsNavigation = false
    @Published var panelVisible = false {
        didSet { surfaceVisibilityChanged(opened: panelVisible) }
    }
    /// The menu-bar panel is only the control center. The main window and Settings are separate.
    @Published var workspaceOpen = false {
        didSet { surfaceVisibilityChanged(opened: workspaceOpen) }
    }
    @Published var settingsOpen = false {
        didSet { surfaceVisibilityChanged(opened: settingsOpen) }
    }
    @Published var alwaysShowInDock = UserDefaults.standard.object(forKey: "alwaysShowInDock") as? Bool ?? false {
        didSet { UserDefaults.standard.set(alwaysShowInDock, forKey: "alwaysShowInDock") }
    }
    var surfaceVisible: Bool { panelVisible || settingsOpen || workspaceOpen }
    @Published var dialog: StationDialogKind?
    @Published var relayTab: RelayTab = .clipboard
    @Published var page: StationPage = .overview {
        didSet {
            bindPage()
            if !suppressWorkspaceNavigation { workspaceNavigation.changed(from: oldValue, to: page) }
            if oldValue != page { dialog = nil }
            if oldValue != page && feedback.activity == nil { feedback.notice = nil }
        }
    }
    @Published var settingsPage: StationPage = .settingsGeneral {
        didSet {
            bindPage()
            if !suppressSettingsNavigation { settingsNavigation.changed(from: oldValue, to: settingsPage) }
            if oldValue != settingsPage { dialog = nil }
            if oldValue != settingsPage && feedback.activity == nil { feedback.notice = nil }
        }
    }
    var backDestination: StationPage { workspaceBackDestination }
    var workspaceBackDestination: StationPage {
        workspaceNavigation.destination(fallback: page.workspaceBackFallback)
    }
    var settingsBackDestination: StationPage {
        settingsNavigation.destination(fallback: settingsPage.settingsBackFallback)
    }
    var workspaceCanGoBack: Bool { page.isWorkspaceNested && workspaceBackDestination != page }
    var settingsCanGoBack: Bool { settingsPage.isSettingsNested && settingsBackDestination != settingsPage }
    var backPageTitle: String { workspaceBackTitle }
    var workspaceBackTitle: String { title(for: workspaceBackDestination) }
    var settingsBackTitle: String { title(for: settingsBackDestination) }
    var pageTitle: String { title(for: page) }
    private func title(for target: StationPage) -> String {
        if target == .features, let featureGroup { return StationL10n.text(featureGroup.title) }
        if target == .editCommand { return StationL10n.text(commands.commandDraft.id == nil ? "新建命令" : "编辑命令") }
        return StationL10n.text(target.title)
    }
    var windowTitle: String { settingsWindowTitle }
    var workspaceWindowTitle: String { StationL10n.text("手机工位") }
    var settingsWindowTitle: String { title(for: settingsPage) + " · " + StationL10n.text("手机工位") }
    func goBack() { goBackWorkspace() }
    func goBackWorkspace() {
        let dest = workspaceBackDestination
        guard dest != page else { return }
        page = dest
    }
    func goBackSettings() {
        let dest = settingsBackDestination
        guard dest != settingsPage else { return }
        settingsPage = dest
    }
    /// Escape cancels a dialog first. Otherwise it steps back only on a nested page.
    /// Sidebar and settings roots stay put; their history is not a back stack.
    @discardableResult
    func performEscape(settings: Bool) -> Bool {
        if dialog != nil {
            dialog = nil
            return true
        }
        if settings {
            guard settingsCanGoBack else { return false }
            goBackSettings()
            return true
        }
        guard workspaceCanGoBack else { return false }
        goBackWorkspace()
        return true
    }
    func showWorkspace(_ next: StationPage) {
        workspaceOpen = true
        if page != next { page = next }
    }
    func showAI() {
        showWorkspace(.ai)
    }

    /// 设置窗口已经开着时 `settingsOpen` 不再变化。App 用这个回调把它提到最前。
    var onPresentSettings: (() -> Void)?
    func showSettings(_ next: StationPage) {
        if !settingsOpen {
            settingsNavigation.reset()
            suppressSettingsNavigation = true
            settingsPage = next.settingsRoot
            suppressSettingsNavigation = false
            settingsOpen = true
            if settingsPage != next { settingsPage = next }
        } else if settingsPage != next {
            settingsPage = next
        }
        onPresentSettings?()
    }
    @Published private(set) var featureGroup: PhoneFeatureGroup?
    func openFeatures(_ group: PhoneFeatureGroup? = nil) {
        featureGroup = group
        showSettings(.features)
    }
    func showAllFeatures() {
        featureGroup = nil
        showSettings(.features)
    }
    @Published private(set) var permissionScopes: [String] = []
    private(set) var permissionReturnPage: StationPage = .features
    func openRemotePermissions(_ scopes: [String] = []) {
        if settingsPage != .remotePermissions { permissionReturnPage = settingsPage }
        permissionScopes = scopes.filter { RemoteAccessState.scopes.contains($0) }
        showSettings(.remotePermissions)
        remoteControls.refresh()
    }
    func openIssue(_ issue: DeviceIssue) {
        switch issue.destination {
        case "permissions": setup.openPermissions(serial: link.serial)
        case "clipboard":
            relayTab = .clipboard
            showWorkspace(.relay)
        case "notifications":
            relayTab = .notifications
            showWorkspace(.relay)
        case "remoteRelay": showSettings(.remoteRelay)
        case "remotePermissions": openRemotePermissions(["personal"])
        case "mcp": showSettings(.connection)
        default: showAI()
        }
    }
    func remoteBlocker(_ features: [RemoteFeature]) -> RemotePermissionBlocker? {
        guard mcp.channel == "remote" else { return nil }
        return remoteControls.accessState.blocker(for: features)
    }

    private var pageWatch = Set<AnyCancellable>()
    private var lastLinkSerial: String?

    init(operationFolder: URL? = nil) {
        let feedback = StationFeedback()
        self.feedback = feedback
        let ledgerFolder = operationFolder ?? OperationLedger.supportFolder()
        operations = OperationLedger(folder: ledgerFolder)
        installs = InstallCoordinator(folder: ledgerFolder.appendingPathComponent("installs", isDirectory: true))
        link = LinkSession(feedback: feedback)
        screen = ScreenSession(feedback: feedback)
        torch = TorchSession(feedback: feedback)
        files = RecentFilesSession()
        commands = CommandSession(feedback: feedback)
        login = LoginSession()
        mcp = McpSession(feedback: feedback)
        mt = MtAccessSession()
        setup = SetupSession(feedback: feedback)
        clipboard = ClipboardSession()
        notifications = NotificationSession()
        health = DeviceHealthSession()
        remoteControls = RemoteControlsSession(feedback: feedback)
        wire()
        bindPage()
        phoneVolume.attach(self)
        transfers.onFinished = { [weak self] item in
            guard let self else { return }
            if item.purpose == .install {
                guard self.installs.enabled else { return }
                let owner = item.key.owner
                if item.state == .done, let path = FileShare.phoneDownload(item.name) {
                    self.installs.transferEnded(item.id, owner: owner, result: .success(path))
                } else {
                    let fault = OperationFault(layer: .transport, code: .unknown, rawCode: nil, phase: .dispatched,
                                               message: item.detail.isEmpty ? "传送失败" : item.detail)
                    self.installs.transferEnded(item.id, owner: owner, result: .failure(fault))
                }
                return
            }
            self.placeUploaded(item)
        }
        transfers.onStarted = { [weak self] item in
            guard item.purpose == .install else { return }
            self?.installs.noteUploading(item.id)
        }
        transfers.onRetry = { [weak self] item in
            guard item.purpose == .install else { return }
            self?.installs.noteRetry(item.id)
        }
        installs.installer = { [weak self] request in
            guard let self, self.operations.currentOwner == request.key.owner else { return .unverified(.targetChanged) }
            do {
                let data = try await self.libraryCallData(self.workstationReadRoute, "app_install", ["path": request.phonePath], timeout: 90)
                return InstallVerdict.judge(data)
            } catch {
                return InstallVerdict.afterInterrupt()
            }
        }
        transfers.routeFor = { [weak self] owner in
            guard let self, self.operations.currentOwner == owner else { return nil }
            return TransferRoute(owner: owner, endpoint: self.mcp.endpoint, token: self.mcp.token)
        }
    }

    /// Install a package that is already on the phone. This does not upload it again.
    func installPhonePackage(path: String) {
        guard path.lowercased().hasSuffix(".apk") else { return }
        let route = workstationReadRoute
        let name = (path as NSString).lastPathComponent
        guard route.available else {
            feedback.notice = StationL10n.text("请先确认目标手机")
            return
        }
        feedback.notice = StationL10n.format("正在安装 {0}", name)
        Task { @MainActor in
            do {
                let data = try await libraryCallData(route, "app_install", ["path": path], timeout: 90)
                switch InstallVerdict.judge(data) {
                case .succeeded:
                    feedback.notice = StationL10n.text("已安装。")
                case .failed(_, let detail):
                    feedback.notice = StationL10n.text(detail.isEmpty ? "安装失败" : detail)
                case .unverified:
                    feedback.notice = StationL10n.text("待核实")
                }
            } catch {
                feedback.notice = StationL10n.text(error.localizedDescription)
            }
        }
    }

    func startLocalEvents() { localEvents.start() }
    func stopLocalEvents() { localEvents.stop() }
    func openMicrophoneSettingsOnPhone() { setup.openFeatures(serial: microphone.phoneForSettings) }

    // @Published publishes before storage changes. Rebind from didSet so the
    // visibility and page checks below use the new values.
    private func surfaceVisibilityChanged(opened: Bool) {
        bindPage()
        link.notePanel(surfaceVisible)
        microphone.notePanel(panelVisible)
        if opened { refreshAdbFeaturesIfNeeded() }
    }

    /// 没有打开的表面时不转发子会话。菜单栏、主窗口和设置窗口各自只转发自己读到的会话。
    private func bindPage() {
        let watchCommands = panelVisible || (workspaceOpen && (page == .commands || page == .editCommand))
        let startedWatching = watchCommands && !commands.monitoring
        commands.monitoring = watchCommands
        pageWatch.removeAll()
        guard surfaceVisible else { return }
        observe(feedback)
        observe(appearance)
        observe(link)
        observe(mcp)
        if panelVisible {
            observe(health); observe(clipboard); observe(notifications); observe(screen); observe(remoteControls); observe(files); observe(microphone); observe(camera); observe(commands)
        }
        if workspaceOpen {
            switch page {
            case .overview:
                observe(health); observe(clipboard); observe(notifications); observe(screen); observe(remoteControls); observe(files); observe(microphone); observe(camera)
            case .screen:
                observe(screen); observe(files); observe(remoteControls); observe(microphone)
            case .files:
                observe(files); observe(transfers); observe(phoneVolume)
                if installs.enabled { observe(installs) }
            case .relay:
                observe(clipboard); observe(notifications); observe(remoteControls); observe(setup)
            case .peripherals:
                observe(microphone); observe(camera); observe(remoteControls); observe(setup)
            case .ai:
                observe(remoteControls); observe(setup); observe(mt)
            case .commands, .editCommand:
                observe(commands); observe(remoteControls)
            case .activity:
                break
            case .discover:
                observe(torch); observe(remoteControls); observe(setup)
            case .connection, .stationPair, .remoteRelay, .features, .remotePermissions, .settingsGeneral, .about:
                break
            }
        }
        if settingsOpen {
            switch settingsPage {
            case .connection:
                observe(pairing); observe(setup)
            case .stationPair:
                break
            case .remoteRelay:
                observe(remoteControls)
            case .features, .remotePermissions:
                observe(remoteControls); observe(setup)
            case .settingsGeneral:
                observe(login); observe(remoteControls); observe(setup)
            case .about:
                observe(login)
            case .overview, .screen, .files, .relay, .peripherals, .ai, .commands, .activity, .discover, .editCommand:
                break
            }
        }
        if startedWatching { commands.refreshRemote() }
    }

    private func observe<Object: ObservableObject>(_ object: Object) {
        object.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &pageWatch)
    }

    var phoneFeatures: PhoneFeatureState? {
        if mcp.requestAvailable, let readiness = remoteControls.reading?.features { return readiness }
        return link.phoneFeatures
    }
    var isPhonePaused: Bool {
        if link.phonePaused { return true }
        return phoneFeatures?.master == false
    }
    func featureAllows(_ key: String) -> Bool { phoneFeatures?.allows(key) ?? true }
    private var controlPreferences: PhoneConnectionPreferences? {
        guard let reading = remoteControls.reading, reading.localMcp != nil || reading.remoteEnabled != nil else { return nil }
        return PhoneConnectionPreferences(localMcp: reading.localMcp, remote: reading.remoteEnabled)
    }
    var connectionPreferences: PhoneConnectionPreferences? {
        (mcp.requestAvailable ? controlPreferences : nil) ?? link.connectionPreferences
    }
    var mcpPresentation: McpServicePresentation {
        let preferences = connectionPreferences
        let local = mcp.localOnline && preferences?.localMcp != false
        let remote = mcp.remoteOnline && preferences?.remote != false
        return McpServicePresentation(paused: isPhonePaused, gatewayReady: mcp.gatewayReady,
            listening: mcp.listening && (local || remote || mcp.directOnline), localOnline: local, localExpected: preferences?.localMcp == true,
            remoteOnline: remote, remoteConfigured: preferences?.remote == false ? false : mcp.remoteConfigured,
            remoteChecking: preferences?.remote != false && mcp.remoteChecking,
            closed: preferences?.localMcp == false && preferences?.remote == false && !mcp.directOnline,
            directOnline: mcp.directOnline)
    }
    var canOperate: Bool { link.serial != nil && feedback.activity == nil && !isPhonePaused }
    var canStartScreen: Bool { !isPhonePaused && featureAllows("screen") && (canOperate || remoteControls.canScreen) && (!screen.isMirroring || screen.usingRemote) && !screen.isRecording }
    var canScreenshot: Bool { !isPhonePaused && featureAllows("capture") && (canOperate || remoteControls.canCapture) }
    var canStayAwake: Bool { featureAllows("awake") && (canOperate || remoteControls.canStayAwake) }
    var canTorch: Bool { featureAllows("torch") && (canOperate || remoteControls.canTorch) }

    func screenshot() { link.serial != nil ? screen.screenshot() : remoteControls.screenshot() }

    func applyScreenGate(_ gate: ScreenControlCopy.Gate) {
        switch gate.destination {
        case .authorize: openRemotePermissions(gate.scopes)
        case .connection: showSettings(.connection)
        case .features: openFeatures(.screen)
        case .note: break
        }
    }

    func remoteScreenGate() -> ScreenControlCopy.Gate? {
        guard link.serial == nil, !canStartScreen, !screen.isMirroring else { return nil }
        return ScreenControlCopy.gate(remoteControls.screenStatusReason, scopes: RemoteFeature.screen.scopes)
    }

    func remoteCaptureGate() -> ScreenControlCopy.Gate? {
        guard link.serial == nil, !canScreenshot else { return nil }
        return ScreenControlCopy.gate(remoteControls.captureStatusReason, scopes: RemoteFeature.capture.scopes)
    }

    var stayAwakeOn: Bool { link.serial != nil ? link.stayAwake : remoteControls.stayAwake }
    var torchOn: Bool { link.serial != nil || torch.isBeating ? torch.torchOn : remoteControls.torchOn }

    @discardableResult
    func acceptDroppedFile(_ url: URL, purpose: TransferPurpose = .place) -> UUID? {
        let name = url.lastPathComponent
        guard let dest = FileShare.phoneDownload(name) else { return nil }
        guard mcp.requestAvailable, let owner = operations.currentOwner else {
            feedback.notice = StationL10n.format("将保存到 {0}。文件还没有送上链路。", dest)
            return nil
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let size = values?.fileSize, Int64(size) <= FileShare.maxShareBytes else {
            feedback.notice = StationL10n.text("这份文件太大或不是普通文件，还没有送上链路。")
            return nil
        }
        guard FileShare.shareText(name) else {
            feedback.notice = StationL10n.text("当前传送通道仅支持可打印的 ASCII 文件名，且不能含双引号或反斜线。")
            return nil
        }
        let id = transfers.enqueue(name: name, file: url, total: Int64(size), owner: owner, purpose: purpose)
        feedback.notice = StationL10n.format("已加入传送队列，将保存到 {0}。", dest)
        return id
    }

    /// Register the install before the transfer can start. The switch-off path only delivers the file.
    @discardableResult
    func enqueueInstall(_ url: URL) -> UUID? {
        guard url.pathExtension.lowercased() == "apk" else { return nil }
        guard installs.enabled else {
            let id = acceptDroppedFile(url, purpose: .install)
            feedback.notice = StationL10n.text("尚未安装")
            return id
        }
        let display = url.lastPathComponent
        guard mcp.requestAvailable, let owner = operations.currentOwner else {
            feedback.notice = StationL10n.text("请先确认目标手机")
            return nil
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let size = values?.fileSize, Int64(size) <= FileShare.maxShareBytes else {
            feedback.notice = StationL10n.text("这份文件太大或不是普通文件，还没有送上链路。")
            return nil
        }
        let transferID = UUID()
        let stored = InstallCoordinator.uploadName(transferID)
        guard let phonePath = FileShare.phoneDownload(stored) else { return nil }
        let request = InstallRequest(key: OperationKey(owner: owner, taskID: UUID()), transferID: transferID, phonePath: phonePath)
        do {
            try installs.register(request)
        } catch {
            feedback.notice = StationL10n.text((error as? OperationFault)?.message ?? "尚未安装")
            return nil
        }
        installs.label(transferID, display)
        let id = transfers.enqueue(name: stored, file: url, total: Int64(size), owner: owner, purpose: .install,
                                   displayName: display, transferID: transferID)
        feedback.notice = StationL10n.format("已加入传送队列，将保存到 {0}。", phonePath)
        return id
    }

    /// A drag into the current folder uploads under an ASCII name, then moves to the real path.
    func placeUploaded(_ item: TransferQueue.Item) {
        guard item.state == .done, let destination = item.destination, item.name.hasPrefix("ps"),
              let inbox = FileShare.phoneDownload(item.name) else { return }
        Task { @MainActor in
            let route = workstationReadRoute
            guard route.available else { return }
            do {
                if (try? await libraryStat(route, path: destination)) != nil {
                    await discardInbox(inbox, route: route)
                    feedback.notice = StationL10n.format("“{0}”已在这个文件夹里，没有覆盖。", item.displayName)
                    return
                }
                let stat = try await libraryStat(route, path: inbox, timeout: FolderOpen.mutationTimeout)
                _ = try await libraryCall(route, "files_manage", [
                    "action": "move", "path": inbox, "to": destination, "targetVersion": stat.version
                ], timeout: FolderOpen.mutationTimeout)
                library.phoneFilesChanged(route.cacheKey)
                phoneFiles.noteChange()
            } catch {
                await discardInbox(inbox, route: route)
                feedback.notice = StationL10n.text("没有送进这个文件夹，临时文件已移入回收站。")
            }
        }
    }

    /// Finder asks for the dropped file. The copy is checked against a fresh stat, not the list's size.
    func exportDragged(_ item: PhoneDragItem) async throws -> URL {
        let route = workstationReadRoute
        guard route.available, !item.directory else { throw FileTransfer.Failure.refused }
        let stat = try await libraryStat(route, path: item.path)
        guard stat.size >= 0, stat.size <= FileShare.maxShareBytes else { throw FileTransfer.Failure.refused }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("phonestation-drag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(item.name)
        let outcome = await deliverFile(path: item.path, version: stat.version, size: stat.size, route: route,
                                         to: file, move: false, collision: .conflict)
        if case .saved(let url, _) = outcome { return url }
        try? FileManager.default.removeItem(at: dir)
        if case .notSaved(let code) = outcome { throw DeliveryFailure(code: code) }
        throw FileTransfer.Failure.incomplete
    }

    private func discardInbox(_ path: String, route: WorkstationReadRoute) async {
        guard (path as NSString).lastPathComponent.hasPrefix("ps") else { return }
        guard let stat = try? await libraryStat(route, path: path, timeout: FolderOpen.mutationTimeout) else { return }
        _ = try? await libraryCall(route, "trash_put", ["path": path, "targetVersion": stat.version], timeout: FolderOpen.mutationTimeout)
        library.phoneFilesChanged(route.cacheKey)
    }
    func setStayAwake(_ on: Bool) { link.serial != nil ? link.setStayAwake(on) : remoteControls.setStayAwake(on) }
    func setTorch(_ on: Bool) { link.serial != nil || torch.isBeating ? torch.setTorch(on) : remoteControls.setTorch(on) }

    var feedbackText: String? {
        if let activity = feedback.activity, !activity.isEmpty { return activity }
        if let notice = feedback.notice, !notice.isEmpty { return notice }
        if link.isUnverified, !link.deviceDetail.isEmpty { return link.deviceDetail }
        return nil
    }

    func refresh() {
        login.refresh()
        if !login.opensAtLogin && !login.needsApproval {
            login.note = nil
        }
        files.refresh()
        health.refresh()
        remoteControls.refresh()
        Task { await link.probe(readingControls: true) }
    }

    func quit() {
        if screen.isRecording {
            screen.stopForQuit { [weak self] in self?.finishQuit() }
            return
        }
        finishQuit()
    }

    private func finishQuit() {
        screen.stopMirror()
        camera.stop()
        if torch.isBeating {
            torch.stopForQuit()
            return
        }
        NSApplication.shared.terminate(nil)
    }

    func requestTargetConfirmation() {
        showSettings(.connection)
    }

    func applyOperationSignal(deviceID: String?, connected: Bool, paused: Bool, endpoint: String, channel: String) {
        let fingerprint = [deviceID ?? "", connected ? "1" : "0", paused ? "1" : "0", endpoint, channel].joined(separator: "\u{1}")
        if fingerprint == operationFingerprint { return }
        operationFingerprint = fingerprint
        let identified = deviceID?.isEmpty == false
        operations.rotate(to: identified ? deviceID : nil, allowMutations: connected && !paused && identified)
    }

    private func refreshOperationOwner() {
        let deviceID = OperationIdentity.deviceID(serial: link.serial, seats: link.phones)
        let route = workstationReadRoute
        applyOperationSignal(deviceID: deviceID, connected: route.available && deviceID != nil,
                             paused: isPhonePaused, endpoint: route.endpoint, channel: route.channel)
    }

    private func wire() {
        operations.onRotated = { [weak self] in
            self?.objectWillChange.send()
            self?.transfers.noteOwnerChanged()
        }
        camera.allowed = { [weak self] in
            guard let self else { return false }
            return self.link.serial != nil && !self.isPhonePaused
        }
        remoteEvents.route = { [weak self] in
            guard let self, self.mcp.channel == "remote", self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        remoteEvents.clients = { [weak self] in (self?.clipboard.eventClient ?? "", self?.notifications.eventClient ?? "") }
        remoteEvents.onSubscription = { [weak self] clip, notes in
            self?.clipboard.subscribed(clip); self?.notifications.subscribed(notes)
        }
        remoteEvents.onEvent = { [weak self] topic in
            if topic == "clipboard" { self?.clipboard.invalidate() }
            if topic == "notifications" { self?.notifications.invalidate() }
        }
        localEvents.route = { [weak self] in
            guard let self, self.mcp.channel != "remote", self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        localEvents.remote = { [weak self] in self?.mcp.channel == "remote" }
        localEvents.clientID = { [weak self] in self?.clipboard.waitClientID ?? "" }
        localEvents.onClipboard = { [weak self] in self?.clipboard.invalidate() }
        localEvents.onNotifications = { [weak self] in self?.notifications.invalidate() }
        localEvents.onActive = { [weak self] active in
            guard let self, self.mcp.channel != "remote" else { return }
            self.clipboard.subscribed(active)
            self.notifications.subscribed(active)
        }
        ClipboardRPC.onUnauthorized = { [weak self] in self?.mcp.noteUnauthorized() }
        remoteControls.accessMonitoring = { [weak self] in
            guard let self else { return false }
            return self.mcp.requestAvailable
        }
        remoteControls.route = { [weak self] in
            guard let self, self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        remoteControls.onFinishedCapture = { [weak self] in self?.files.refresh() }
        health.route = { [weak self] in
            guard let self, self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        health.states = { [weak self] in
            guard let self, let (endpoint, token) = self.health.route() else { throw CancellationError() }
            return try await ClipboardRPC.call(endpoint: endpoint, token: token, name: "station_event_states", arguments: [:])
        }
        clipboard.route = { [weak self] in
            guard let self, self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        notifications.route = { [weak self] in
            guard let self, self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        clipboard.access = { [weak self] in self?.remoteControls.accessState ?? RemoteAccessState() }
        notifications.access = { [weak self] in self?.remoteControls.accessState ?? RemoteAccessState() }
        setup.prefersLocalInstall = { [weak self] in self?.link.serial != nil }
        setup.installBlocker = { [weak self] in
            guard let self, self.link.serial == nil else { return nil }
            return self.remoteBlocker([.install])
        }
        setup.queryInstallBlocker = { [weak self] in self?.remoteBlocker([.shell]) }
        clipboard.remote = { [weak self] in self?.mcp.channel == "remote" }
        notifications.remote = { [weak self] in self?.mcp.channel == "remote" }
        health.remote = { [weak self] in self?.mcp.channel == "remote" }
        link.allow = { [weak self] in self?.canStayAwake ?? false }
        screen.allow = { [weak self] in self?.canScreenshot ?? false }
        screen.remoteRoute = { [weak self] in
            guard let self, self.link.serial == nil, self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        screen.remoteAllowsInput = { [weak self] in
            guard let self, self.link.serial == nil else { return true }
            return ScreenControlCopy.allowsRemoteInput(self.remoteControls.screenPath)
        }
        screen.localNativeAvailable = { [weak self] in
            NativeScreen.canRunLocal(serial: self?.link.serial)
        }
        screen.startLocalNative = { [weak self] in
            guard let serial = self?.link.serial, !serial.isEmpty else { return nil }
            return { try await NativeScreen.start(serial: serial) }
        }
        screen.allowStart = { [weak self] in self?.canStartScreen ?? false }
        torch.allow = { [weak self] in self?.canTorch ?? false }
        commands.allow = { [weak self] in (self?.canOperate ?? false) && (self?.featureAllows("shell") ?? false) }
        commands.serial = { [weak self] in self?.link.serial }
        commands.remoteRoute = { [weak self] in
            guard let self, self.link.serial == nil, self.mcp.channel == "remote", self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        commands.recoveryRoute = { [weak self] in
            guard let self, self.mcp.requestAvailable else { return nil }
            return (self.mcp.endpoint, self.mcp.token)
        }
        commands.openPage = { [weak self] page in self?.page = page }
        screen.onFinishedCapture = { [weak self] in self?.files.refresh() }
        link.onRefreshTorch = { [weak self] in self?.torch.refreshStatus() }
        pairing.onPaired = { [weak self] in self?.link.noteWirelessPaired() }
        link.onPairingNeeded = { [weak self] in
            guard let self else { return }
            if !self.surfaceVisible || self.page == .overview {
                self.showSettings(.connection)
            }
            if self.settingsOpen && self.settingsPage == .connection {
                self.pairing.startIfIdle()
            } else if self.surfaceVisible {
                self.feedback.notice = "这台电脑尚未配对。打开设置里的连接，用手机扫描二维码。"
            }
        }
        link.onSerial = { [weak self] serial in
            guard let self else { return }
            self.refreshOperationOwner()
            let recovered = serial != nil && self.lastLinkSerial == nil
            self.lastLinkSerial = serial
            self.microphone.notePhones(self.link.phones, preferred: PhoneRoster.remembered(defaults: .standard))
            if recovered { self.microphone.noteLinkRecovered() }
            self.torch.noteSerial(serial)
            self.camera.noteSerial(serial)
            self.commands.noteSerial(serial)
            self.mcp.noteSerial(serial)
            self.refreshMtPhone()
            self.publishEventIdentity()
            if serial != nil { self.refreshAdbFeaturesIfNeeded() }
        }
        remoteControls.onUpdated = { [weak self] in
            guard let self else { return }
            self.link.notePhoneFeatures(self.remoteControls.reading?.features)
            self.refreshOperationOwner()
            self.publishEventIdentity()
            self.syncLocalMcp()
            self.objectWillChange.send()
        }
        mcp.onDirectOnline = { [weak self] online in
            self?.link.noteDirectOnline(online)
        }
        mcp.onRemoteConnection = { [weak self] connected in
            guard let self else { return }
            let changed = self.link.remoteConnected != connected
            self.link.noteRemoteConnection(connected)
            self.refreshOperationOwner()
            // RTT/status updates must not start another controls read each time.
            if !self.mcp.requestAvailable || changed {
                self.remoteControls.refresh()
            }
            if !self.mcp.requestAvailable || (changed && self.commands.monitoring) {
                self.commands.refreshRemote()
            }
        }
        mcp.allowRemotePair = { [weak self] in self?.canOperate ?? false }
        mcp.wantsLocal = { [weak self] in
            guard let self else { return false }
            let local = (self.mcp.requestAvailable ? self.controlPreferences?.localMcp : nil) ?? self.link.connectionPreferences?.localMcp
            return local != false
        }
        mcp.onRemoteChecking = { [weak self] checking in
            self?.link.noteRemoteChecking(checking)
        }
        mcp.onLocalOnline = { [weak self] online in
            self?.link.noteGatewayLocal(online)
        }
        mcp.onPhonePaused = { [weak self] paused in
            guard let self else { return }
            let wasPaused = self.link.phonePaused
            self.link.notePhonePaused(paused)
            self.refreshOperationOwner()
            if wasPaused && !paused { self.microphone.noteLinkRecovered() }
        }
        mcp.onRoute = { [weak self] in
            self?.refreshOperationOwner()
            self?.localEvents.consider()
        }
        torch.onQuit = {
            NSApplication.shared.terminate(nil)
        }
        setup.onFinished = { [weak self] in
            Task { await self?.link.probe(readingControls: true) }
        }
        refreshOperationOwner()
        refreshMtPhone()
    }

    func refreshMtPhone() {
        mt.notePhone(serial: link.serial, remembered: PhoneRoster.remembered(defaults: .standard))
        var serials: [String] = []
        if let serial = link.serial {
            if let seat = link.phones.first(where: { $0.serial == serial || $0.aliases.contains(serial) }) {
                serials.append(contentsOf: seat.aliases)
            }
            serials.append(serial)
        }
        mt.noteLanHost(MtLanHost.first(in: serials))
    }

    private func publishEventIdentity() {
        localEvents.noteIdentity(serial: link.serial, appVersion: remoteControls.reading?.appVersion)
    }

    private func syncLocalMcp() {
        let enabled = (mcp.requestAvailable ? controlPreferences?.localMcp : nil) ?? link.connectionPreferences?.localMcp
        link.noteLocalMcp(enabled)
        mcp.noteLocalMcp(enabled)
    }

    /// MCP 读不到开关、adb 仍在线时，连上和打开面板各读一次，不恢复每秒轮询。
    private func refreshAdbFeaturesIfNeeded() {
        guard FeatureReadPolicy.shouldRead(serialOnline: link.serial != nil, mcpAvailable: mcp.requestAvailable,
                                            mcpHasFeatures: remoteControls.reading?.features != nil) else { return }
        Task { await link.readProjectedFeatures() }
    }
}

enum FeatureReadPolicy {
    static func shouldRead(serialOnline: Bool, mcpAvailable: Bool, mcpHasFeatures: Bool) -> Bool {
        serialOnline && !(mcpAvailable && mcpHasFeatures)
    }
}
