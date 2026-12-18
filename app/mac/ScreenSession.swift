import AppKit
import Foundation

enum ScreenPresentation: Equatable {
    case idle
    case embedded
    case detached
    case externalScrcpy
}

enum ScreenStartTarget: Equatable {
    case embedded
    case detached
}

enum ScreenNavigationKey: Equatable {
    case back
    case home
    case overview

    var androidCode: UInt32 {
        switch self {
        case .back: return 4
        case .home: return 3
        case .overview: return 187
        }
    }
}

enum ScreenTransport: Equatable {
    case remote
    case localNative
    case scrcpy
}

struct ScreenLaunchPlan: Equatable {
    var transport: ScreenTransport
    var presentation: ScreenPresentation
    var channel: String
    var nativeInput: Bool
}

enum ScreenCloseEffect: Equatable {
    case keep
    case detach
    case stop
}

enum ScreenChannel {
    static let remote = "远程投屏"
    static let localNative = "本机原生投屏"
    static let scrcpy = "scrcpy 本地投屏"
}

@MainActor
final class ScreenSession: ObservableObject {
    @Published private(set) var isMirroring = false
    @Published private(set) var isRecording = false {
        didSet {
            if isRecording, !oldValue { recordingStarted = Date() }
            if !isRecording { recordingStarted = nil }
        }
    }
    @Published private(set) var recordingStarted: Date?
    @Published private(set) var isStoppingRecording = false
    @Published private(set) var presentation: ScreenPresentation = .idle
    @Published private(set) var isConnecting = false
    @Published private(set) var videoAspectRatio: CGFloat?
    @Published private(set) var activeChannelLabel: String?
    @Published private(set) var supportsNativeInput = false
    @Published private(set) var remoteReadOnly = false

    var remoteRoute: () -> (String, String)? = { nil }
    var remoteAllowsInput: () -> Bool = { true }
    var localNativeAvailable: () -> Bool = { false }
    var startLocalNative: () -> (@Sendable () async throws -> (UInt16, @Sendable () -> Void))? = { nil }
    private let remoteScreen = RemoteScreenSession()
    private(set) var usingRemote = false
    var allow: () -> Bool = { false }
    var allowStart: () -> Bool = { false }
    var onFinishedCapture: () -> Void = {}

    private let feedback: StationFeedback
    private var mirrorProcess: Process?
    private var recordProcess: Process?
    private var mirrorLog: URL?
    private var recordLog: URL?
    private var recordFile: URL?
    private var quitAfterRecording = false
    private var onQuitReady: (() -> Void)?
    private var pendingPresentation: ScreenPresentation = .detached

    init(feedback: StationFeedback) {
        self.feedback = feedback
        remoteScreen.onReady = { [weak self] in
            guard let self else { return }
            self.isConnecting = false
            self.supportsNativeInput = self.remoteScreen.isNativeInputSupported
            if self.presentation == .idle { self.presentation = self.pendingPresentation }
            let local = self.activeChannelLabel == ScreenChannel.localNative
            self.feedback.notice = local ? "本机投屏已连接。" : "远程投屏已连接。"
        }
        remoteScreen.onWindowShown = { [weak self] in
            guard let self, self.isMirroring, !self.remoteScreen.hasEnded else { return }
            self.presentation = .detached
        }
        remoteScreen.onVideoSizeChanged = { [weak self] ratio in
            guard ratio > 0, ratio.isFinite else { return }
            self?.videoAspectRatio = ratio
        }
        remoteScreen.onRecordingEnded = { [weak self] message, file in
            guard let self else { return }
            self.isRecording = false
            self.isStoppingRecording = false
            self.feedback.notice = file.map { "录屏已保存：\($0.lastPathComponent)" } ?? message
            self.onFinishedCapture()
            if self.quitAfterRecording {
                self.quitAfterRecording = false
                self.onQuitReady?()
                self.onQuitReady = nil
            }
        }
        remoteScreen.onEnded = { [weak self] message, _ in
            guard let self else { return }
            self.isMirroring = false
            self.usingRemote = false
            self.isConnecting = false
            self.presentation = .idle
            self.activeChannelLabel = nil
            self.supportsNativeInput = false
            self.remoteReadOnly = false
            self.videoAspectRatio = nil
            if !self.isRecording && self.feedback.notice?.hasPrefix("录屏已保存") != true {
                self.feedback.notice = message
            }
        }
    }

    static func launchPlan(target: ScreenStartTarget, hasRemote: Bool, hasNativeFrame: Bool, remoteInput: Bool = true) -> ScreenLaunchPlan {
        if hasRemote {
            return ScreenLaunchPlan(
                transport: .remote,
                presentation: target == .embedded ? .embedded : .detached,
                channel: ScreenChannel.remote,
                nativeInput: remoteInput)
        }
        if ScreenRoute.choose(hasFrame: hasNativeFrame) == "native" {
            return ScreenLaunchPlan(
                transport: .localNative,
                presentation: target == .embedded ? .embedded : .detached,
                channel: ScreenChannel.localNative,
                nativeInput: true)
        }
        return ScreenLaunchPlan(
            transport: .scrcpy,
            presentation: .externalScrcpy,
            channel: ScreenChannel.scrcpy,
            nativeInput: false)
    }

    static func workspaceCloseEffect(presentation: ScreenPresentation, isRecording: Bool) -> ScreenCloseEffect {
        switch presentation {
        case .embedded where isRecording: return .detach
        case .embedded: return .stop
        case .idle, .detached, .externalScrcpy: return .keep
        }
    }

    func screenshot() {
        guard allow() else { return }
        feedback.activity = "正在截取画面…"
        feedback.notice = nil
        Task.detached(priority: .userInitiated) {
            let result = StationRunner.scriptResult("screenshot.sh", timeout: 35)
            await MainActor.run {
                self.feedback.activity = nil
                self.onFinishedCapture()
                self.feedback.notice = result.succeeded ? "截图已保存，并在预览中打开。" :
                    (result.timedOut ? "截图超时，请检查手机连接。" : StationText.reason(result.output, fallback: "截图失败。"))
            }
        }
    }

    /// Menu bar, status menu, and Overview keep the default detached window.
    /// The Screen page passes `.embedded`.
    func startMirror(target: ScreenStartTarget = .detached) {
        guard !isMirroring, allowStart() else { return }
        feedback.notice = nil
        let plan = Self.launchPlan(target: target, hasRemote: remoteRoute() != nil, hasNativeFrame: localNativeAvailable(), remoteInput: remoteAllowsInput())
        switch plan.transport {
        case .remote, .localNative:
            beginLiveMirror(plan, recording: nil, joiningRecording: false)
        case .scrcpy:
            launchExternalMirror(plan)
        }
    }

    func stopMirror() {
        isConnecting = false
        if usingRemote {
            let local = activeChannelLabel == ScreenChannel.localNative
            remoteScreen.stop(reason: local ? "本机投屏已关闭。" : "远程投屏已关闭。")
            return
        }
        mirrorProcess?.interrupt()
    }

    func startRecording(target: ScreenStartTarget = .detached) {
        guard allowStart() else { return }
        guard let destination = makeRecordingDestination() else { return }
        if usingRemote {
            isRecording = true
            isStoppingRecording = false
            feedback.notice = "等待关键帧开始录屏…"
            remoteScreen.startRecording(destination)
            return
        }
        let plan = Self.launchPlan(target: target, hasRemote: remoteRoute() != nil, hasNativeFrame: localNativeAvailable(), remoteInput: remoteAllowsInput())
        switch plan.transport {
        case .remote, .localNative:
            beginLiveMirror(plan, recording: destination, joiningRecording: true)
        case .scrcpy:
            launchExternalRecording(destination)
        }
    }

    func stopRecording() {
        guard isRecording && !isStoppingRecording else { return }
        isStoppingRecording = true
        feedback.notice = "正在结束录屏并保存文件…"
        if usingRemote {
            remoteScreen.stopRecording()
            return
        }
        recordProcess?.interrupt()
    }

    func detachMirror() {
        guard presentation == .embedded else { return }
        remoteScreen.detachToWindow()
        presentation = .detached
    }

    func attachMirror() {
        guard presentation == .detached else { return }
        remoteScreen.releaseWindowKeepingStream()
        presentation = .embedded
    }

    func focusMirrorWindow() {
        switch presentation {
        case .detached:
            remoteScreen.focusWindow()
        case .externalScrcpy:
            if let mirrorProcess { focusScrcpy(mirrorProcess) }
        case .idle, .embedded:
            break
        }
    }

    func sendNavigationKey(_ key: ScreenNavigationKey) {
        guard supportsNativeInput else { return }
        remoteScreen.sendNavigationKey(key.androidCode)
    }

    func refreshMirrorChrome() {
        remoteScreen.refreshWindowTitle()
    }

    func handleWorkspaceWindowClosed() {
        // A page start stays `.idle` until the first frame. Closing the workspace
        // during that handshake still follows the target the user actually started.
        let effective = (presentation == .idle && isConnecting) ? pendingPresentation : presentation
        switch Self.workspaceCloseEffect(presentation: effective, isRecording: isRecording) {
        case .keep:
            break
        case .detach:
            if presentation != .embedded { presentation = .embedded }
            detachMirror()
        case .stop:
            stopMirror()
        }
    }

    func attachEmbeddedHost(_ host: NSView) {
        remoteScreen.attachEmbeddedHost(host)
    }

    func detachEmbeddedHost(_ host: NSView) {
        remoteScreen.detachEmbeddedHost(host)
    }

    var remoteHasEnded: Bool { remoteScreen.hasEnded }

    /// Places a mirror that is still connecting, so workspace close can be checked before the first frame.
    func placeConnectingMirror(target: ScreenStartTarget, recording: Bool) {
        pendingPresentation = target == .embedded ? .embedded : .detached
        presentation = .idle
        isConnecting = true
        isMirroring = true
        isRecording = recording
        usingRemote = true
        activeChannelLabel = ScreenChannel.remote
        supportsNativeInput = false
    }

    /// Places a mirror that is already running, so close and migration policy can be checked without a device.
    func placeRunningMirror(presentation: ScreenPresentation, recording: Bool, remote: Bool) {
        self.presentation = presentation
        usingRemote = remote
        isMirroring = presentation != .idle
        isRecording = recording
        isStoppingRecording = false
        isConnecting = false
        supportsNativeInput = presentation == .embedded || presentation == .detached
        if remote {
            activeChannelLabel = ScreenChannel.remote
        } else if presentation == .externalScrcpy {
            activeChannelLabel = ScreenChannel.scrcpy
        } else if presentation == .embedded || presentation == .detached {
            activeChannelLabel = ScreenChannel.localNative
        } else {
            activeChannelLabel = nil
        }
    }

    func stopForQuit(_ done: @escaping () -> Void) {
        onQuitReady = done
        quitAfterRecording = true
        stopRecording()
    }

    private func beginLiveMirror(_ plan: ScreenLaunchPlan, recording: URL?, joiningRecording: Bool) {
        pendingPresentation = plan.presentation
        activeChannelLabel = plan.channel
        supportsNativeInput = plan.nativeInput
        remoteReadOnly = plan.transport == .remote && !plan.nativeInput
        remoteScreen.acceptsInput = plan.nativeInput
        videoAspectRatio = nil
        usingRemote = true
        isMirroring = true
        isConnecting = true
        if joiningRecording {
            isRecording = true
            isStoppingRecording = false
        }
        switch plan.transport {
        case .remote:
            guard let (endpoint, token) = remoteRoute() else { return }
            feedback.notice = joiningRecording ? "正在连接远程画面并录屏…" : "正在连接远程画面…"
            remoteScreen.start(endpoint: endpoint, token: token, recording: recording, detached: plan.presentation == .detached)
        case .localNative:
            guard let opener = startLocalNative() else {
                isMirroring = false
                isConnecting = false
                usingRemote = false
                feedback.notice = "本机原生投屏不可用。"
                return
            }
            feedback.notice = joiningRecording ? "正在连接本机画面并录屏…" : "正在连接本机画面…"
            remoteScreen.startLocalAsync(opener, recording: recording, detached: plan.presentation == .detached)
        case .scrcpy:
            break
        }
    }

    private func launchExternalMirror(_ plan: ScreenLaunchPlan) {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("phone-mirror-\(UUID().uuidString).log")
        do {
            let process = try StationRunner.startScript("mirror.sh", [], log: log) { [weak self] finished in
                Task { @MainActor in self?.mirrorEnded(finished) }
            }
            mirrorProcess = process
            mirrorLog = log
            isMirroring = true
            isConnecting = false
            presentation = .externalScrcpy
            activeChannelLabel = plan.channel
            supportsNativeInput = false
            usingRemote = false
            focusScrcpy(process)
        } catch {
            feedback.notice = "无法打开投屏：\(error.localizedDescription)"
            presentation = .idle
            activeChannelLabel = nil
            isMirroring = false
            isConnecting = false
            try? FileManager.default.removeItem(at: log)
        }
    }

    private func launchExternalRecording(_ destination: URL) {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("phone-record-\(UUID().uuidString).log")
        feedback.notice = nil
        do {
            let process = try StationRunner.startScript("record.sh", [destination.path], log: log) { [weak self] finished in
                Task { @MainActor in self?.recordEnded(finished) }
            }
            recordProcess = process
            recordLog = log
            recordFile = destination
            isRecording = true
            isStoppingRecording = false
        } catch {
            feedback.notice = "无法开始录屏：\(error.localizedDescription)"
            try? FileManager.default.removeItem(at: log)
        }
    }

    private func makeRecordingDestination() -> URL? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/scrcpy")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            feedback.notice = "无法创建录屏目录：\(error.localizedDescription)"
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(6)).mp4"
        return folder.appendingPathComponent(filename)
    }

    /// 菜单栏 App 拉起的 scrcpy 不会自己到前台。窗口出现后，把这次点击的激活让给它。
    private func focusScrcpy(_ process: Process) {
        let pid = process.processIdentifier
        Self.yieldActivation(to: pid)
        Task { @MainActor in
            for _ in 0..<120 {
                guard self.mirrorProcess === process, process.isRunning else { return }
                guard Self.processOwnsWindow(pid),
                      let app = NSRunningApplication(processIdentifier: pid) else {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                if app.isActive { return }
                Self.yieldActivation(to: pid)
                _ = Self.activateRunningApp(app)
                if app.isActive { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private static func yieldActivation(to pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        NSApp.yieldActivation(to: app)
    }

    @discardableResult
    private static func activateRunningApp(_ app: NSRunningApplication) -> Bool {
        app.activate(from: .current, options: [.activateAllWindows])
    }

    private static func processOwnsWindow(_ pid: pid_t) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for window in windows {
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid else { continue }
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            let bounds = window[kCGWindowBounds as String] as? NSDictionary
            let width = (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0
            if width >= 40, height >= 40 { return true }
        }
        return false
    }

    private func mirrorEnded(_ process: Process) {
        guard mirrorProcess === process else { return }
        mirrorProcess = nil
        isMirroring = false
        isConnecting = false
        presentation = .idle
        activeChannelLabel = nil
        supportsNativeInput = false
        remoteReadOnly = false
        let text = StationRunner.logText(mirrorLog)
        mirrorLog = nil
        feedback.notice = process.terminationStatus == 0
            ? "投屏窗口已关闭。"
            : StationText.reason(text, fallback: "投屏已结束；请检查 scrcpy 和手机连接。")
    }

    private func recordEnded(_ process: Process) {
        guard recordProcess === process else { return }
        let wasStopping = isStoppingRecording
        recordProcess = nil
        isRecording = false
        isStoppingRecording = false
        let text = StationRunner.logText(recordLog)
        recordLog = nil
        let file = recordFile
        recordFile = nil
        let size = file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
        if let file, size > 0 && (process.terminationStatus == 0 || wasStopping) {
            feedback.notice = "录屏已保存：\(file.lastPathComponent)"
        } else {
            feedback.notice = StationText.reason(text, fallback: "录屏未能正常保存；请检查 scrcpy 和手机连接。")
        }
        onFinishedCapture()
        if quitAfterRecording {
            quitAfterRecording = false
            onQuitReady?()
            onQuitReady = nil
        }
    }
}

enum ScreenControlCopy {
    struct Gate: Equatable {
        var reason: String
        var action: String?
        var scopes: [String]
        enum Destination: Equatable { case authorize, connection, features, note }
        var destination: Destination
    }

    static func allowsRemoteInput(_ path: String?) -> Bool {
        path != "projection"
    }

    static func readyDetail(_ path: String?) -> String {
        path == "projection" ? "远程中继已就绪。在手机上允许后只看画面" : "远程中继已就绪，点击在页内操控"
    }

    static func inputHint(_ path: String?) -> String {
        allowsRemoteInput(path) ? "支持鼠标与键盘操控" : "这次只看画面，不能点按或输入"
    }

    static func connectingDetail(readOnly: Bool) -> String {
        readOnly ? "请在手机上允许这次投屏。这次只看画面。" : "请在手机上确认这次投屏。增强模式还需 Shizuku。"
    }

    static func gate(_ reason: String?, scopes: [String] = []) -> Gate? {
        guard let reason, !reason.isEmpty else { return nil }
        if reason.contains("尚未验证") {
            return Gate(reason: reason, action: nil, scopes: scopes, destination: .note)
        }
        if reason.contains("总开关") || reason.contains("功能开关") || reason.contains("已关闭") || reason.contains("未开启") {
            return Gate(reason: reason, action: "手机能力与授权", scopes: scopes, destination: .features)
        }
        if reason.contains("中继") || reason.contains("请先连接") || reason.contains("MCP") {
            return Gate(reason: reason, action: "连接设置", scopes: scopes, destination: .connection)
        }
        if reason.contains("未授权") || reason.contains("远程访问") || reason.contains("请在手机允许") || reason.contains("投屏与操控") || reason.contains("文件读取") {
            return Gate(reason: reason, action: "去授权", scopes: scopes, destination: .authorize)
        }
        if reason.contains("所有文件") {
            return Gate(reason: reason, action: "手机能力与授权", scopes: scopes, destination: .features)
        }
        return Gate(reason: reason, action: nil, scopes: scopes, destination: .note)
    }
}
