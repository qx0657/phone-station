import Foundation
import Combine
import AppKit
import CryptoKit
import SwiftUI

private final class ProbeSequence: @unchecked Sendable {
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var count = 0
    func hasStarted() -> Bool { started.wait(timeout: .now()) == .success }
    func read(_ trusted: String?) -> LinkReading {
        lock.lock(); count += 1; let index = count; lock.unlock()
        if index == 1 {
            started.signal(); release.wait()
            return LinkReading(name: "PGT-AN20", detail: "", transport: "无线连接", link: .connected, serial: "old-phone")
        }
        return LinkReading(name: "手机未连接", detail: "", link: .offline)
    }
}

@main
struct ConnectionStatusTest {
    @MainActor
    static func main() async {
        legacyGalleryFreeze()
        await galleryReadBinding()
        await galleryGenerationSeam()
        workstationPresentationTest()
        operationBindingTest()
        activityReceiptsTest()
        activityProjectionTest()
        inboxSelectionTest()
        detailWindowShortcutTest()
        libraryWorkspaceTest()
        phoneStorageToolbarTest()
        await photoCleanupTest()
        aiSurfaceTest()
        var workspaceNavigation = StationNavigation(home: .overview)
        workspaceNavigation.changed(from: .overview, to: .screen)
        workspaceNavigation.changed(from: .screen, to: .commands)
        precondition(workspaceNavigation.destination(fallback: .overview) == .screen, "workspace back follows the entry path")
        workspaceNavigation.changed(from: .commands, to: .editCommand)
        precondition(workspaceNavigation.destination(fallback: .overview) == .commands, "edit command returns to commands")
        workspaceNavigation.changed(from: .editCommand, to: .commands)
        precondition(workspaceNavigation.destination(fallback: .overview) == .screen, "back unwinds without creating a cycle")
        workspaceNavigation.changed(from: .commands, to: .overview)
        precondition(workspaceNavigation.destination(fallback: .screen) == .screen, "overview clears workspace history")
        var settingsNavigation = StationNavigation(home: .settingsGeneral)
        settingsNavigation.changed(from: .settingsGeneral, to: .connection)
        settingsNavigation.changed(from: .connection, to: .remoteRelay)
        precondition(settingsNavigation.destination(fallback: .connection) == .connection, "remote setup returns to connection")
        settingsNavigation.changed(from: .remoteRelay, to: .connection)
        settingsNavigation.changed(from: .connection, to: .features)
        settingsNavigation.changed(from: .features, to: .remotePermissions)
        precondition(settingsNavigation.destination(fallback: .settingsGeneral) == .features, "permission flow returns to the capability page")
        settingsNavigation.changed(from: .remotePermissions, to: .features)
        precondition(settingsNavigation.destination(fallback: .settingsGeneral) == .connection, "return does not create settings cycles")
        let routed = Station()
        routed.page = .screen
        routed.page = .commands
        routed.commands.openPage(.editCommand)
        precondition(routed.page == .editCommand && routed.workspaceCanGoBack)
        precondition(routed.workspaceBackDestination == .commands)
        precondition(routed.pageTitle == StationL10n.text("新建命令"))
        routed.goBackWorkspace()
        precondition(routed.page == .commands && !routed.workspaceCanGoBack)
        routed.goBackWorkspace()
        precondition(routed.page == .screen)
        routed.showWorkspace(.overview)
        precondition(routed.page == .overview && routed.workspaceBackDestination == .overview)
        routed.showSettings(.connection)
        routed.showSettings(.remoteRelay)
        precondition(routed.settingsPage == .remoteRelay && routed.settingsCanGoBack)
        precondition(routed.settingsBackDestination == .connection)
        precondition(routed.settingsBackTitle == StationL10n.text("连接"))
        routed.goBackSettings()
        precondition(routed.settingsPage == .connection && routed.page == .overview)
        routed.openIssue(DeviceIssue(id: "mcp", title: "MCP 服务未运行", detail: "", destination: "mcp"))
        precondition(routed.settingsOpen && routed.settingsPage == .connection && routed.page != .ai,
                     "missing MCP opens connection settings")
        let aiSuite = "PhoneStation.AIRouteTest.\(UUID())"
        let aiDefaults = UserDefaults(suiteName: aiSuite)!
        defer { aiDefaults.removePersistentDomain(forName: aiSuite) }
        routed.aiProvider = AIProviderStore(defaults: aiDefaults)
        for source: StationPage in [.apps, .photos] {
            routed.showWorkspace(source)
            precondition(routed.configuredAI() == nil && routed.page == .ai && routed.aiSection == .model)
        }
        routed.showAI(.clients)
        precondition(routed.aiSection == .clients)
        precondition(routed.page == .ai && routed.settingsPage == .connection, "workspace navigation leaves the settings stack")
        routed.openFeatures(.screen)
        precondition(routed.windowTitle == StationL10n.text("屏幕与手机控制") + " · " + StationL10n.text("手机工位"))
        routed.openRemotePermissions()
        precondition(routed.settingsBackTitle == StationL10n.text("屏幕与手机控制"), "return labels use the actual capability group")
        routed.goBackSettings()
        precondition(routed.settingsPage == .features && routed.page == .ai)
        routed.page = .screen
        precondition(!routed.performEscape(settings: false) && routed.page == .screen, "escape on a sidebar root stays")
        routed.page = .commands
        routed.commands.openPage(.editCommand)
        precondition(routed.performEscape(settings: false) && routed.page == .commands, "escape leaves the command editor")
        routed.showSettings(.connection)
        routed.showSettings(.remoteRelay)
        precondition(routed.performEscape(settings: true) && routed.settingsPage == .connection, "escape leaves remote setup for the page that opened it")
        precondition(!routed.performEscape(settings: true) && routed.settingsPage == .connection, "escape on a settings root stays")
        var settingsPresentations = 0
        routed.onPresentSettings = { settingsPresentations += 1 }
        routed.showSettings(.connection)
        precondition(settingsPresentations == 1 && routed.settingsOpen && routed.settingsPage == .connection,
                     "connection settings already open still asks to present the window")
        routed.showSettings(.connection)
        precondition(settingsPresentations == 2 && routed.settingsPage == .connection,
                     "the same settings page still asks to present the window")
        routed.showSettings(.about)
        precondition(settingsPresentations == 3 && routed.settingsPage == .about,
                     "switching settings pages still asks to present the window")
        routed.showSettings(.connection)
        precondition(settingsPresentations == 4 && routed.settingsPage == .connection,
                     "returning to connection settings still asks to present the window")
        routed.onPresentSettings = nil
        routed.dialog = .language
        precondition(routed.performEscape(settings: true) && routed.dialog == nil && routed.settingsPage == .connection, "escape cancels a dialog before navigating")
        precondition(Set(PhoneFeatureGroup.allCases.flatMap(\.keys)) == Set(PhoneFeatureState.keys), "capability grouping keeps every feature")
        precondition(PhoneFeatureGroup.allCases.flatMap(\.keys).count == PhoneFeatureState.keys.count)
        let switches = PhoneFeatureState.adb((["0"] + Array(repeating: "1", count: PhoneFeatureState.keys.count)).joined(separator: "\n"))
        precondition(switches?.master == false && switches?.selected["alerts"] == true)
        precondition(switches?.allows("alerts") == false, "master blocks without overwriting child intent")
        precondition(PhoneFeatureState.adb("null\nnull") == nil, "legacy phone remains compatible")
        let projection = (["1"] + Array(repeating: "1", count: PhoneFeatureState.keys.count) + ["0", "1"]).joined(separator: "\n")
        precondition(PhoneFeatureState.adb(projection)?.allows("shell") == true)
        precondition(PhoneConnectionPreferences.adb(projection) == PhoneConnectionPreferences(localMcp: false, remote: true))
        precondition(PhoneConnectionPreferences.adb("null\nnull") == nil)
        precondition(PhoneConnectionPreferences.adb(projection.replacingOccurrences(of: "0\n1", with: "null\nnull")) == PhoneConnectionPreferences(localMcp: nil, remote: nil))
        func presentation(local: Bool, wanted: Bool, remote: Bool, configured: Bool?, checking: Bool = false, paused: Bool = false) -> McpServicePresentation {
            McpServicePresentation(paused: paused, gatewayReady: true, listening: local || remote,
                localOnline: local, localExpected: wanted, remoteOnline: remote, remoteConfigured: configured, remoteChecking: checking)
        }
        precondition(presentation(local: false, wanted: false, remote: true, configured: true).summary == "运行中 · 远程", "remote-only service is fully available")
        let directService = McpServicePresentation(paused: false, gatewayReady: true, listening: true,
            localOnline: false, localExpected: false, remoteOnline: true, remoteConfigured: true, remoteChecking: false, directOnline: true)
        precondition(directService.summary == "运行中 · 局域网" && directService.available, "an established LAN link is the path while adb is down")
        precondition(!presentation(local: true, wanted: true, remote: false, configured: false).needsAttention, "unused remote route is not a failure")
        precondition(presentation(local: true, wanted: true, remote: true, configured: true).summary == "运行中 · 本地与远程")
        precondition(presentation(local: true, wanted: true, remote: false, configured: true).needsAttention, "local success cannot mask a configured remote failure")
        precondition(presentation(local: false, wanted: true, remote: true, configured: true).needsAttention, "remote success cannot mask a wanted local failure")
        precondition(presentation(local: true, wanted: true, remote: false, configured: true, checking: true).summary.contains("远程确认中"))
        let pausedService = presentation(local: true, wanted: true, remote: true, configured: true, paused: true)
        precondition(pausedService.summary == "已暂停" && !pausedService.available && !pausedService.needsAttention, "pause overrides stale online facts")
        let closedService = McpServicePresentation(paused: false, gatewayReady: true, listening: true,
            localOnline: true, localExpected: false, remoteOnline: true, remoteConfigured: true, remoteChecking: true, closed: true)
        precondition(closedService.summary == "已关闭" && !closedService.available && !closedService.needsAttention, "closed choices override stale route facts")
        let independent = PhoneFeatureState(master: true, selected: ["alerts": false, "notifications": true])
        precondition(independent.allows("notifications") && !independent.allows("alerts"))
        var lines = ConnectionFrames()
        precondition(lines.append(Data("{\"ready\":".utf8)).isEmpty)
        precondition(lines.append(Data("true}\n{}\n".utf8)) == ["{\"ready\":true}", "{}"])
        let devices = AdbDevice.parse("List of devices attached\nadb-phone (3)._adb-tls-connect._tcp device model:PGT_AN20\nusb-device unauthorized\n")
        precondition(devices == [AdbDevice(serial: "adb-phone (3)._adb-tls-connect._tcp", state: "device"),
                                 AdbDevice(serial: "usb-device", state: "unauthorized")])
        let endpoint = "http://127.0.0.1:18765/mcp"
        let remote = McpStatus("\(endpoint)\nchannel=remote local=0ms remote=42ms relay=online\nAuthorization: Bearer test")
        precondition(remote.listening && remote.remoteConnected && remote.channel == "remote")
        precondition(remote.token == "test")
        let both = McpStatus("\(endpoint)\nchannel=local local=8ms remote=42ms relay=online")
        precondition(both.listening && both.remoteConnected && both.channel == "local")
        let local = McpStatus("\(endpoint)\nchannel=local local=8ms remote=0ms relay=offline")
        precondition(local.listening && !local.remoteConnected)
        let started = McpStatus("\(endpoint)\nAuthorization: Bearer test")
        precondition(started.listening && !started.remoteConnected && started.channel.isEmpty)
        let snapshot = McpStatus("{\"ready\":true,\"mode\":\"remote\",\"localOnline\":false,\"remoteOnline\":true,\"endpoint\":\"\(endpoint)\",\"token\":\"test\"}")
        let direct = McpStatus("{\"ready\":true,\"mode\":\"direct\",\"localOnline\":false,\"remoteOnline\":true,\"directOnline\":true,\"directListening\":true,\"lanEnabled\":true,\"endpoint\":\"\(endpoint)\",\"token\":\"test\"}")
        precondition(direct.channel == "direct" && direct.requestAvailable && direct.lanEnabled && direct.directOnline && !direct.localOnline!)
        lanCopyTest()
        precondition(snapshot.remoteConnected && snapshot.channel == "remote" && snapshot.localOnline == false)
        precondition(snapshot.endpoint == endpoint && snapshot.token == "test")
        let offline = McpStatus("{\"ready\":true,\"mode\":\"offline\",\"localOnline\":false,\"remoteOnline\":false}")
        precondition(!offline.listening && !offline.remoteConnected && offline.gatewayReady && !offline.phonePaused)
        let pausedSnap = McpStatus("{\"ready\":true,\"mode\":\"remote\",\"localOnline\":true,\"remoteOnline\":true,\"remoteChecking\":true,\"phonePaused\":true,\"endpoint\":\"\(endpoint)\",\"token\":\"test\"}")
        precondition(!pausedSnap.listening && !pausedSnap.requestAvailable && !pausedSnap.remoteConnected && !pausedSnap.remoteChecking && pausedSnap.localOnline == false && pausedSnap.gatewayReady && pausedSnap.phonePaused,
                     "phonePaused overrides stale online gateway fields immediately")
        precondition(!McpStatus("off").gatewayReady && !McpStatus("off").phonePaused)
        let stale = McpStatus("{\"ready\":true,\"mode\":\"remote\",\"localOnline\":false,\"remoteOnline\":true,\"remoteVerified\":false,\"remoteChecking\":true,\"remoteConfigured\":true}")
        precondition(!stale.listening && !stale.remoteConnected && stale.remoteChecking)
        let busy = McpStatus("{\"ready\":true,\"mode\":\"remote\",\"localOnline\":false,\"remoteOnline\":true,\"remoteVerified\":false,\"remoteChecking\":true,\"endpoint\":\"\(endpoint)\",\"token\":\"test\"}")
        precondition(!busy.listening && !busy.remoteConnected && busy.requestAvailable && busy.endpoint == endpoint,
                     "a busy relay retains its dispatch route without claiming a fresh connection")
        let expired = McpStatus("{\"ready\":true,\"mode\":\"remote\",\"localOnline\":false,\"remoteOnline\":true,\"remoteVerified\":false,\"remoteChecking\":false,\"endpoint\":\"\(endpoint)\",\"token\":\"test\"}")
        precondition(!expired.requestAvailable && expired.endpoint.isEmpty, "stale idle and unavailable routes are not dispatched")
        for output in ["off", "", "\(endpoint)\nchannel=offline relay=online"] {
            let unavailable = McpStatus(output)
            precondition(!unavailable.listening && !unavailable.remoteConnected)
        }

        let link = LinkSession(feedback: StationFeedback(), rememberedWirelessPeer: { false })
        var iconStates: [Bool] = []
        link.onMenuIcon = { iconStates.append($0) }
        precondition(!link.isConnected && link.isChecking)
        link.noteRemoteConnection(true)
        precondition(link.isConnected && !link.isChecking)
        precondition(link.statusLabel == "已连接" && link.statusTone == .ready)
        precondition(link.headline == "已配对手机" && link.connectionLine == "远程连接")
        precondition(link.serial == nil, "远程连接不能启用 adb 操作")
        link.noteRemoteConnection(true)
        precondition(iconStates == [true])
        link.noteRemoteConnection(false)
        precondition(!link.isConnected && link.isChecking && link.serial == nil)
        precondition(iconStates == [true, false])

        let adb = LinkSession(feedback: StationFeedback(), reader: { _ in
            LinkReading(name: "PGT-AN20", detail: "", transport: "无线连接", link: .connected, serial: "test-phone")
        })
        await adb.probe(readingControls: false)
        precondition(adb.serial == "test-phone" && adb.statusLabel == "已连接")
        adb.noteRemoteConnection(true)
        precondition(adb.connectionLine == "无线连接 · 远程连接")
        adb.noteRemoteConnection(false)
        precondition(adb.serial == "test-phone" && adb.isConnected, "远程失败不能禁用仍在线的 adb")
        adb.noteRemoteChecking(true)
        precondition(adb.statusLabel == "已连接", "一条通道待确认不覆盖另一条已确认连接")
        let sequence = ProbeSequence()
        let racing = LinkSession(feedback: StationFeedback(), reader: { sequence.read($0) },
                                 connectCommand: { _ in CommandResult(code: 1, output: "offline", timedOut: false) },
                                 rememberedWirelessPeer: { false })
        var enabledSerials: [String] = []
        racing.onSerial = { if let serial = $0 { enabledSerials.append(serial) } }
        let probe = Task { await racing.probe(readingControls: false) }
        while !sequence.hasStarted() {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        racing.devicesChanged("")
        await Task.yield()
        sequence.release.signal()
        await probe.value
        racing.stopWatch()
        precondition(racing.serial == nil && enabledSerials.isEmpty, "断线事件后的旧探测不能重新启用操作")
        await reconnectWithoutDeviceChangesTest()
        await wirelessHintTest()
        await pausedOfflineLinkTest()
        await livenessTest()
        surfaceObservationTest()
        await findPhoneStopPollingTest()
        await findPhoneTest()
        await remoteControlsTest()
        sidebarContentSelectionTest()
        await transferOwnershipTest()
        do { try await rpcDeadlineTest() } catch { preconditionFailure("deadline test failed: \(error)") }
        let cleanFolder = FileManager.default.temporaryDirectory.appendingPathComponent("clean-recovery-\(UUID().uuidString)", isDirectory: true)
        await CleanRecoveryFixture.run(folder: cleanFolder)
        try? FileManager.default.removeItem(at: cleanFolder)
        let installFolder = FileManager.default.temporaryDirectory.appendingPathComponent("install-recovery-\(UUID().uuidString)", isDirectory: true)
        await InstallRecoveryFixture.run(folder: installFolder)
        try? FileManager.default.removeItem(at: installFolder)
        print("ConnectionStatusTest ok")
    }

    @MainActor
    static func transferOwnershipTest() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-owner-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func makeFile(_ name: String) -> URL {
            let url = root.appendingPathComponent(name)
            try! Data("payload".utf8).write(to: url)
            return url
        }
        let ownerA = OperationOwner(deviceID: "phone-a", generation: UUID())
        let ownerB = OperationOwner(deviceID: "phone-b", generation: UUID())

        final class Log {
            var requests: [(host: String, token: String, name: String)] = []
            var cancels = 0
            var next = 1
            var begins = 0
            var ends = 0
        }

        func queue(current: OperationOwner, scope: Bool = true) -> (TransferQueue, Log) {
            let log = Log()
            let queue = TransferQueue()
            var owner = current
            queue.routeFor = { candidate in
                guard candidate == owner else { return nil }
                return TransferRoute(owner: candidate, endpoint: "http://\(candidate.deviceID).example", token: "tok-\(candidate.deviceID)")
            }
            queue.beginScope = { _ in
                log.begins += 1
                return scope
            }
            queue.endScope = { _ in log.ends += 1 }
            queue.uploader = { request, _ in
                log.requests.append((request.url?.host ?? "", request.value(forHTTPHeaderField: "Authorization") ?? "",
                                     request.value(forHTTPHeaderField: "Phone-Station-Name") ?? ""))
                log.next += 1
                return log.next
            }
            queue.cancelUpload = { _ in log.cancels += 1 }
            return (queue, log)
        }

        // The caller can record the transfer ID before the upload is scheduled.
        let (early, earlyLog) = queue(current: ownerA)
        let earlyFile = makeFile("early.txt")
        let earlyID = early.enqueue(name: "early.txt", file: earlyFile, total: 7, owner: ownerA, purpose: .place, destination: "/storage/emulated/0/Download/手机工位/early.txt")
        precondition(earlyLog.requests.isEmpty && early.items.first?.state == .queued, "id is registered before scheduling")
        var placed: [TransferQueue.Item] = []
        early.onFinished = { placed.append($0) }
        await early.flush()
        precondition(earlyLog.requests.count == 1 && earlyLog.requests[0].host == "phone-a.example")
        precondition(earlyLog.requests[0].token == "Bearer tok-phone-a" && earlyLog.requests[0].name == "early.txt")
        let earlyTask = early.items.first?.taskID
        early.receive(task: earlyTask ?? -1, status: 204, error: nil)
        precondition(placed.count == 1 && placed[0].state == .done && placed[0].id == earlyID)
        precondition(placed[0].destination == "/storage/emulated/0/Download/手机工位/early.txt")
        precondition(earlyLog.begins == 1 && earlyLog.ends == 1, "a held scope is released once")
        early.receive(task: earlyTask ?? -1, status: 204, error: nil)
        precondition(placed.count == 1 && earlyLog.ends == 1, "a late success does not finish twice")

        // Two phones interleaved: the other phone's file is not sent to the current endpoint.
        let (mixed, mixedLog) = queue(current: ownerA)
        var mixedCurrent = ownerA
        mixed.routeFor = { candidate in
            guard candidate == mixedCurrent else { return nil }
            return TransferRoute(owner: candidate, endpoint: "http://\(candidate.deviceID).example", token: "tok-\(candidate.deviceID)")
        }
        var mixedFinished: [TransferQueue.Item] = []
        mixed.onFinished = { mixedFinished.append($0) }
        let firstA = mixed.enqueue(name: "a.txt", file: makeFile("a.txt"), total: 7, owner: ownerA, purpose: .place)
        let firstB = mixed.enqueue(name: "b.txt", file: makeFile("b.txt"), total: 7, owner: ownerB, purpose: .place)
        await mixed.flush()
        precondition(mixedLog.requests.count == 1 && mixedLog.requests[0].host == "phone-a.example" && mixedLog.requests[0].name == "a.txt")
        precondition(mixed.items.first { $0.id == firstB }?.state == .queued)
        precondition(!mixedLog.requests.contains { $0.host == "phone-b.example" }, "wrong device receives nothing")
        let staleTask = mixed.items.first { $0.id == firstA }?.taskID ?? -1
        mixedCurrent = ownerB
        mixed.noteOwnerChanged()
        precondition(mixed.items.first { $0.id == firstA }?.state == .failed)
        precondition(mixed.items.first { $0.id == firstB }?.state == .sending)
        precondition(mixedLog.requests.count == 2 && mixedLog.requests[1].host == "phone-b.example" && mixedLog.requests[1].name == "b.txt")
        mixed.receive(task: staleTask, status: 204, error: nil)
        precondition(mixed.items.first { $0.id == firstA }?.state == .failed, "an old callback cannot complete after the switch")
        precondition(mixedFinished.contains { $0.id == firstA && $0.state == .failed })
        precondition(mixedLog.requests.filter { $0.host == "phone-a.example" }.count == 1, "the old phone is not used again")

        // A failed name does not block the next file, and a refused name makes no request.
        let (serial, serialLog) = queue(current: ownerA)
        var serialFinished: [TransferQueue.Item] = []
        serial.onFinished = { serialFinished.append($0) }
        _ = serial.enqueue(name: "a\"b.txt", file: makeFile("quote.txt"), total: 7, owner: ownerA, purpose: .place)
        _ = serial.enqueue(name: "next.txt", file: makeFile("next.txt"), total: 7, owner: ownerA, purpose: .place)
        await serial.flush()
        precondition(serialLog.requests.count == 1 && serialLog.requests[0].name == "next.txt")
        precondition(serialFinished.contains { $0.name == "a\"b.txt" && $0.state == .failed })
        precondition(serial.items.first { $0.name == "next.txt" }?.state == .sending)

        // Cancel, then a late callback, releases the scope once and does not place the file.
        let (cancelled, cancelLog) = queue(current: ownerA)
        var cancelFinished: [TransferQueue.Item] = []
        cancelled.onFinished = { cancelFinished.append($0) }
        let cancelID = cancelled.enqueue(name: "cancel.txt", file: makeFile("cancel.txt"), total: 7, owner: ownerA, purpose: .place)
        await cancelled.flush()
        let cancelTask = cancelled.items.first { $0.id == cancelID }?.taskID ?? -1
        cancelled.cancel(cancelID)
        precondition(cancelFinished.count == 1 && cancelFinished[0].state == .cancelled)
        precondition(cancelLog.begins == 1 && cancelLog.ends == 1 && cancelLog.cancels == 1)
        cancelled.receive(task: cancelTask, status: 204, error: nil)
        precondition(cancelFinished.count == 1 && cancelLog.ends == 1 && cancelled.items[0].state == .cancelled)

        // Retry keeps the same target, uses a new attempt, and ignores the old task.
        let (again, againLog) = queue(current: ownerA)
        var againCurrent = ownerA
        again.routeFor = { candidate in
            guard candidate == againCurrent else { return nil }
            return TransferRoute(owner: candidate, endpoint: "http://\(candidate.deviceID).example", token: "tok-\(candidate.deviceID)")
        }
        var againFinished: [TransferQueue.Item] = []
        again.onFinished = { againFinished.append($0) }
        let retryID = again.enqueue(name: "retry.txt", file: makeFile("retry.txt"), total: 7, owner: ownerA, purpose: .place, destination: "/storage/emulated/0/Download/手机工位/retry.txt")
        _ = again.enqueue(name: "after.txt", file: makeFile("after.txt"), total: 7, owner: ownerA, purpose: .place)
        await again.flush()
        let oldAttempt = again.items[0].attemptID
        let oldTask = again.items[0].taskID ?? -1
        let oldOwner = again.items[0].key.owner
        again.receive(task: oldTask, status: 500, error: nil)
        precondition(again.items[0].state == .failed && again.items[1].state == .sending, "the next file continues after a failure")
        again.receive(task: again.items[1].taskID ?? -1, status: 500, error: nil)
        again.retry(retryID)
        await again.flush()
        precondition(again.items[0].attemptID != oldAttempt)
        precondition(again.items[0].key.owner == oldOwner && again.items[0].destination == "/storage/emulated/0/Download/手机工位/retry.txt")
        precondition(againLog.requests.filter { $0.name == "retry.txt" }.count == 2)
        precondition(againLog.requests.allSatisfy { $0.host == "phone-a.example" })
        again.receive(task: oldTask, status: 204, error: nil)
        precondition(again.items[0].state == .sending, "the previous attempt cannot complete the retry")
        let newTask = again.items[0].taskID ?? -1
        again.receive(task: newTask, status: 500, error: nil)
        precondition(again.items[0].state == .failed && againLog.begins == againLog.ends)
        precondition(againFinished.allSatisfy { $0.state == .failed })
        let requestsBeforeRetarget = againLog.requests.count
        let attemptBeforeRetarget = again.items[0].attemptID
        againCurrent = ownerB
        again.retry(retryID)
        await again.flush()
        precondition(againLog.requests.count == requestsBeforeRetarget, "retry does not send the file to the new phone")
        precondition(again.items[0].key.owner == oldOwner && again.items[0].attemptID == attemptBeforeRetarget)

        // A scope that was not granted is not released.
        let (ungranted, ungrantedLog) = queue(current: ownerA, scope: false)
        var ungrantedFinished: [TransferQueue.Item] = []
        ungranted.onFinished = { ungrantedFinished.append($0) }
        _ = ungranted.enqueue(name: "plain.txt", file: makeFile("plain.txt"), total: 7, owner: ownerA, purpose: .place)
        await ungranted.flush()
        let plainTask = ungranted.items[0].taskID ?? -1
        ungranted.receive(task: plainTask, status: 204, error: nil)
        precondition(ungrantedFinished.count == 1 && ungrantedFinished[0].state == .done)
        precondition(ungrantedLog.begins == 1 && ungrantedLog.ends == 0)
    }

    static func lanCopyTest() {
        precondition(McpSession.lanFact(paused: false, enabled: false, directOnline: false, listening: false, note: "", adbOnline: false, usb: false).isEmpty,
                     "a closed LAN switch does not add a status line")
        precondition(McpSession.lanFact(paused: true, enabled: true, directOnline: true, listening: true, note: "", adbOnline: true, usb: false).isEmpty,
                     "pause hides a stale LAN fact")
        precondition(McpSession.lanFact(paused: false, enabled: true, directOnline: true, listening: true, note: "", adbOnline: true, usb: false)
            == "文件经直连发送。无线调试断开后，命令也走这里。")
        precondition(McpSession.lanFact(paused: false, enabled: true, directOnline: true, listening: true, note: "", adbOnline: true, usb: true)
            == "文件经直连发送。USB 断开后，命令也走这里。")
        precondition(McpSession.lanFact(paused: false, enabled: true, directOnline: true, listening: true, note: "", adbOnline: false, usb: false)
            == "手机已通过局域网连上，命令走这里。")
        precondition(McpSession.lanFact(paused: false, enabled: true, directOnline: false, listening: true, note: "", adbOnline: false, usb: false)
            == "正在等手机拨入。")
        precondition(McpSession.lanFact(paused: false, enabled: true, directOnline: false, listening: false, note: "no-private", adbOnline: false, usb: false)
            == "这台电脑没有可用的私有地址")
        precondition(McpSession.lanFact(paused: false, enabled: true, directOnline: false, listening: false, note: "", adbOnline: false, usb: false)
            == "局域网未就绪")
        precondition(McpSession.diagnosticRoute(channel: "local", listening: true, localOnline: true, directOnline: true, usb: false)
            == "命令走无线调试，文件走局域网")
        precondition(McpSession.diagnosticRoute(channel: "local", listening: true, localOnline: true, directOnline: true, usb: true)
            == "命令走 USB，文件走局域网")
        precondition(McpSession.diagnosticRoute(channel: "remote", listening: true, localOnline: true, directOnline: true, usb: false)
            == "远程中继", "a relay command path stays a relay even when the LAN is up")
        precondition(McpSession.diagnosticRoute(channel: "local", listening: true, localOnline: true, directOnline: false, usb: false) == "本地 adb")
        precondition(McpSession.diagnosticRoute(channel: "direct", listening: true, localOnline: false, directOnline: true, usb: false) == "局域网")
        precondition(McpSession.diagnosticRoute(channel: "", listening: false, localOnline: false, directOnline: false, usb: false) == "未连通")
    }

    static func workstationPresentationTest() {
        func connection(local: String? = nil, direct: Bool = false, remote: Bool = false,
                        checking: Bool = false, paused: Bool = false, expected: Bool = false) -> WorkstationConnection {
            WorkstationConnection(paused: paused, local: local, direct: direct, remote: remote,
                                  checking: false, remoteChecking: checking, remoteExpected: expected)
        }
        let lan = connection(direct: true)
        precondition(lan.phase == .online && lan.routes == ["局域网"])
        precondition(connection(local: "USB", direct: true, remote: true).routes == ["USB", "局域网", "远程"])
        precondition(connection(remote: true).phase == .online)
        precondition(connection(checking: true).phase == .checking)
        precondition(connection(local: "无线连接", checking: true).routes == ["无线连接", "远程确认中"])
        precondition(connection(direct: true, expected: true).routes == ["局域网", "远程未连接"])
        precondition(connection().phase == .offline && connection().routes.isEmpty)
        let paused = connection(local: "USB", direct: true, remote: true, paused: true)
        precondition(paused.phase == .paused && paused.routes.isEmpty)

        let root = FileShare.phoneHome
        let directory: [String: Any] = ["path": root, "entries": [
            ["name": "Pictures", "type": "directory"], ["name": "照片.png", "type": "file", "size": 28],
            ["name": "Android", "type": "directory"], ["name": "../escape", "type": "file"]
        ]]
        let items = try! PhoneEntry.listing(directory, at: root)
        precondition(items.map(\.name) == ["Pictures", "照片.png"] && items[0].directory && items[1].size == 28)
        precondition((try? PhoneEntry.listing(["path": root], at: root)) == nil)
        precondition((try? PhoneEntry.listing(directory, at: root + "/Pictures")) == nil)
    }

    static func activityReceiptsTest() {
        let items: [[String: Any]] = [
            ["id": "event", "action": "event.states", "result": "complete"],
            ["id": "exchange", "action": "clipboard.exchange", "result": "complete"],
            ["id": "notification", "action": "notification.poll", "result": "complete"],
            ["id": "lookup", "action": "activity.list", "result": "complete"],
            ["id": "open", "action": "screen.open", "result": "complete"],
            ["id": "file", "action": "file.list", "result": "complete", "sourceKind": "ai", "source": "Codex"],
            ["id": "edit", "action": "file.move", "result": "failed"],
            ["id": "clipboard", "action": "clipboard.set", "result": "complete · 正文不入库"],
            ["id": "future", "action": "feature.newaction", "result": "unknown"],
            ["id": "missing-action"]
        ]
        let rows = items.compactMap(ActivityRow.receipt)
        precondition(rows.map(\.id) == ["open", "file", "edit", "clipboard", "future"])
        precondition(rows[1].sourceKind == "ai" && rows[1].source == "Codex")
        precondition(rows[2].result == "failed" && rows[4].result == "unknown")
    }

    static func activityProjectionTest() {
        let items: [[String: Any]] = [
            ["id": "b", "action": "file.list", "result": "complete", "time": 5],
            ["id": "a", "action": "file.move", "result": "complete", "time": 5],
            ["id": "preview", "action": "storage.batch", "result": "preview", "time": 9],
            ["id": "status", "action": "storage.batch", "result": "status", "time": 8],
            ["id": "clean", "action": "storage.batch", "result": "partial", "time": 7],
            ["id": "pull", "action": "file.pull", "result": "complete", "time": 6]
        ]
        let shown = ActivityRow.present(items)
        precondition(shown.map(\.id) == ["clean", "pull", "a", "b"], "time descending, then id, without preview noise")
        precondition(shown.first { $0.id == "pull" }?.actionTitle == "传输", "a finished transfer stays a transfer")
        precondition(shown.first { $0.id == "clean" }?.actionTitle == "清理缓存")
        precondition(shown.first { $0.id == "clean" }?.resultText == StationL10n.text("部分完成"))
        precondition(ActivityRow.present(items, id: "missing").isEmpty, "a missing id does not select the first row")
        precondition(ActivityRow.present(items, id: "a").map(\.id) == ["a"])
    }

    static func inboxSelectionTest() {
        let folder = URL(fileURLWithPath: "/inbox", isDirectory: true)
        let stay = InboxRow(id: folder.appendingPathComponent("stay.txt"), displayName: "stay.txt", modified: nil, size: 1)
        let gone = InboxRow(id: folder.appendingPathComponent("gone.txt"), displayName: "gone.txt", modified: nil, size: 1)
        precondition(InboxKeys.keeping([stay.id, gone.id], rows: [stay]) == [stay.id], "old selection intersects the new rows")
        var board = InboxBoard()
        board.rows = [stay, gone]
        board.selected = [stay.id, gone.id]
        board.noteRefreshFailure()
        precondition(board.rows.map(\.id) == [stay.id, gone.id] && board.stale, "a failed refresh keeps the previous snapshot")
        board.apply(.inaccessible(.denied))
        precondition(board.rows.isEmpty && board.blocked?.rawValue == OperationCode.denied.rawValue)
        let editing = InboxKeys.command(InboxChord(key: .refresh, shift: false), rows: [stay], selected: [], anchor: nil, cursor: nil, editing: true)
        precondition(editing == nil, "text editing does not take the inbox shortcut")
    }

    /// Sidebar selection changes the content, and a second Escape stays on its root.
    @MainActor static func sidebarContentSelectionTest() {
        let station = Station()
        let sidebar: [StationPage] = [.overview, .screen, .files, .photos, .apps, .cleanup, .relay, .peripherals, .ai, .commands, .activity, .discover]
        var seen: [StationPage] = []
        for item in sidebar {
            station.showWorkspace(item)
            precondition(station.page == item && station.page.sidebarSection == item, "sidebar selection changes the workspace page")
            seen.append(station.page)
        }
        precondition(seen == sidebar, "each sidebar item selects a different page")
        station.showWorkspace(.commands)
        station.commands.openPage(.editCommand)
        precondition(station.page == .editCommand && station.page.sidebarSection == .commands)
        precondition(station.performEscape(settings: false) && station.page == .commands, "escape leaves the editor for commands")
        precondition(!station.performEscape(settings: false) && station.page == .commands, "a second escape stays on the commands page")
        let settings: [StationPage] = [.connection, .features, .settingsGeneral, .about]
        var seenSettings: [StationPage] = []
        for item in settings {
            station.showSettings(item)
            precondition(station.settingsPage == item && station.settingsPage.settingsSection == item, "settings selection changes the settings page")
            seenSettings.append(station.settingsPage)
        }
        precondition(seenSettings == settings, "each settings item selects a different page")
        station.showSettings(.connection)
        station.showSettings(.stationPair)
        precondition(station.performEscape(settings: true) && station.settingsPage == .connection, "escape leaves pairing for connection")
        precondition(!station.performEscape(settings: true) && station.settingsPage == .connection, "a second escape stays on connection")
        station.showSettings(.features)
        station.showSettings(.remotePermissions)
        precondition(station.performEscape(settings: true) && station.settingsPage == .features, "escape leaves remote permissions for capabilities")
        precondition(!station.performEscape(settings: true) && station.settingsPage == .features, "a second escape stays on capabilities")
    }

    @MainActor static func detailWindowShortcutTest() {
        _ = NSApplication.shared
        let window = StationDetailWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 100),
                                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var closes = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                               object: window, queue: nil) { _ in closes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        func key(_ modifiers: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "w", charactersIgnoringModifiers: "w",
                isARepeat: false, keyCode: 13)!
        }
        precondition(!window.performKeyEquivalent(with: key([.command, .option])))
        precondition(closes == 0, "other shortcuts do not close the detail window")
        precondition(window.performKeyEquivalent(with: key(.command)))
        precondition(closes == 1, "Command-W uses the native close lifecycle")
        let menu = StationEditMenu.make()
        func entry(_ key: String, _ modifiers: NSEvent.ModifierFlags) -> NSMenuItem? {
            menu.items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers }
        }
        precondition(entry("z", .command)?.action == Selector(("undo:")))
        precondition(entry("z", [.command, .shift])?.action == Selector(("redo:")))
        precondition(entry("x", .command)?.action == #selector(NSText.cut(_:)))
        precondition(entry("c", .command)?.action == #selector(NSText.copy(_:)))
        precondition(entry("v", .command)?.action == #selector(NSText.paste(_:)))
        precondition(entry("a", .command)?.action == #selector(NSText.selectAll(_:)))
        precondition(menu.items.allSatisfy { $0.target == nil })
        let reserved: Set<String> = ["w", "q", ",", "1"]
        precondition(menu.items.allSatisfy { !reserved.contains($0.keyEquivalent.lowercased()) })
    }

    @MainActor static func reconnectWithoutDeviceChangesTest() async {
        final class Attempts: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func connect() -> CommandResult {
                lock.lock(); value += 1; lock.unlock()
                return CommandResult(code: 1, output: "failed to connect: No route to host", timedOut: false)
            }
            var count: Int {
                lock.lock(); defer { lock.unlock() }; return value
            }
        }
        let attempts = Attempts()
        let link = LinkSession(feedback: StationFeedback(), reader: { _ in
            LinkReading(name: "offline", detail: "", link: .offline, reconnectable: true)
        }, connectCommand: { _ in attempts.connect() }, rememberedWirelessPeer: { true })
        link.reconnectDelayScale = 0.02
        await link.probe(readingControls: false)
        for _ in 0..<300 where attempts.count < 2 {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        precondition(attempts.count == 2, "unchanged empty device list still retries after backoff")
        precondition(!link.needsWirelessPairing, "network failure does not demand pairing")
        link.stopWatch()
    }

    @MainActor static func wirelessHintTest() async {
        let defaults = UserDefaults.standard
        let key = WirelessEndpoint.defaultsKey
        let previous = defaults.string(forKey: key)
        defer {
            if let previous { defaults.set(previous, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        WirelessEndpoint.remember("192.168.0.100:43495")
        final class Gate: @unchecked Sendable {
            private let lock = NSLock()
            private var entered = false
            private var release = false
            private var recorded: [String] = []
            private var count = 0
            func record(_ arguments: [String]) -> CommandResult {
                lock.lock()
                recorded = arguments
                count += 1
                entered = true
                lock.unlock()
                while true {
                    lock.lock()
                    let done = release
                    lock.unlock()
                    if done { break }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                return CommandResult(code: 1, output: "没有可连接的无线地址", timedOut: false)
            }
            func hasEntered() -> Bool {
                lock.lock(); defer { lock.unlock() }
                return entered
            }
            func waitUntilEntered() async {
                for _ in 0..<50 {
                    if hasEntered() { return }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
            }
            var arguments: [String] {
                lock.lock(); defer { lock.unlock() }
                return recorded
            }
            func finish() {
                lock.lock(); release = true; lock.unlock()
            }
            var calls: Int {
                lock.lock(); defer { lock.unlock() }
                return count
            }
        }
        let gate = Gate()
        let link = LinkSession(feedback: StationFeedback(), reader: { _ in
            LinkReading(name: "offline", detail: "", link: .offline, reconnectable: false)
        }, connectCommand: { gate.record($0) }, rememberedWirelessPeer: { true })
        link.noteRemoteConnection(true)
        await gate.waitUntilEntered()
        precondition(gate.arguments == ["--hint", "192.168.0.100:43495"], "remote resume tries the last wireless address")
        link.noteDirectOnline(true)
        try? await Task.sleep(nanoseconds: 40_000_000)
        precondition(gate.calls == 1, "a connect already running is not started again")
        gate.finish()
        link.stopWatch()
    }

    @MainActor static func pausedOfflineLinkTest() async {
        final class Box<T>: @unchecked Sendable {
            private let lock = NSLock()
            private var storage: T
            init(_ value: T) { storage = value }
            var value: T {
                get { lock.lock(); defer { lock.unlock() }; return storage }
                set { lock.lock(); storage = newValue; lock.unlock() }
            }
        }
        let online = Box(true)
        var icons: [Bool] = []
        var pairingPrompted = false
        let link = LinkSession(feedback: StationFeedback(), reader: { _ in
            online.value
                ? LinkReading(name: "PGT-AN20", detail: "", transport: "无线连接", link: .connected, serial: "wifi-phone")
                : LinkReading(name: "手机未连接", detail: "", link: .offline, reconnectable: true)
        }, connectCommand: { _ in
            CommandResult(code: 1, output: "failed to connect to 192.0.2.10:37000", timedOut: false)
        }, rememberedWirelessPeer: { false })
        link.onMenuIcon = { icons.append($0) }
        link.onPairingNeeded = { pairingPrompted = true }

        await link.probe(readingControls: false)
        precondition(link.serial == "wifi-phone" && link.isConnected && icons.last == true)
        link.notePhonePaused(true)
        precondition(link.phonePaused && link.statusLabel == "已暂停" && icons.last == false,
                     "pause immediately updates status and menu bar icon")
        // Wireless debugging turns off and adb disconnects; pause stays remembered and never triggers pairing.
        online.value = false
        await link.probe(readingControls: false)
        try? await Task.sleep(nanoseconds: 100_000_000)
        precondition(link.serial == nil && link.phonePaused && link.isPausedOffline)
        precondition(link.headline == "手机工位已暂停" && link.statusLabel == "已暂停" && link.adbStatusLabel == "已暂停")
        precondition(link.statusTone == .neutral && link.connectionLine == "在手机上恢复使用后会自动重新连接。")
        precondition(!link.needsWirelessPairing && !pairingPrompted, "pause never demands QR pairing")

        // Resuming via gateway clears paused state.
        link.notePhonePaused(false)
        precondition(!link.phonePaused && !link.isPausedOffline)
        link.stopWatch()

        // USB stays online while phone is paused; resuming clears pause via projected features.
        let usbPaused = (["0"] + Array(repeating: "1", count: PhoneFeatureState.keys.count) + ["0", "0"]).joined(separator: "\n")
        let usbResumed = (["1"] + Array(repeating: "1", count: PhoneFeatureState.keys.count) + ["0", "0"]).joined(separator: "\n")
        let shellOut = Box(usbPaused)
        let usb = LinkSession(feedback: StationFeedback(), reader: { _ in
            LinkReading(name: "PGT-AN20", detail: "", transport: "USB 连接", link: .connected, serial: "usb-serial")
        }, featureShell: { _ in shellOut.value })
        var usbIcons: [Bool] = []
        usb.onMenuIcon = { usbIcons.append($0) }
        await usb.probe(readingControls: false)
        await usb.readProjectedFeatures()
        precondition(usb.serial == "usb-serial" && usb.phonePaused && usb.statusLabel == "已暂停" && usbIcons.last == false)
        shellOut.value = usbResumed
        await usb.readProjectedFeatures()
        precondition(usb.serial == "usb-serial" && !usb.phonePaused && usb.statusLabel == "已连接" && usbIcons.last == true)
        usb.stopWatch()
    }

    @MainActor static func livenessTest() async {
        precondition([0, 1, 2, 3, 9].map { McpSession.routeRetrySeconds(step: $0) } == [5, 10, 20, 30, 30])
        precondition(McpSession.routeRetrySeconds(step: -1) == 5)
        precondition(McpSession.shouldRefreshAfterLocalMcp(previous: false, enabled: true, serial: "phone", localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: nil, enabled: true, serial: "phone", localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: true, enabled: true, serial: "phone", localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: false, enabled: false, serial: "phone", localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: false, enabled: nil, serial: "phone", localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: false, enabled: true, serial: nil, localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: false, enabled: true, serial: "", localOnline: false))
        precondition(!McpSession.shouldRefreshAfterLocalMcp(previous: false, enabled: true, serial: "phone", localOnline: true))
        let query = LinkSession.featureQuery()
        precondition(query.contains("settings get global phonestation_enabled"))
        precondition(query.contains("phonestation_feature_files_read"))
        precondition(query.contains("phonestation_mcp") && query.contains("phonestation_remote"))
        precondition(!query.contains("\n"), "feature switches share one shell")
        precondition(query.filter { $0 == ";" }.count == PhoneFeatureState.keys.count + 2)
        precondition(!FeatureReadPolicy.shouldRead(serialOnline: true, mcpAvailable: true, mcpHasFeatures: true))
        precondition(FeatureReadPolicy.shouldRead(serialOnline: true, mcpAvailable: true, mcpHasFeatures: false))
        precondition(FeatureReadPolicy.shouldRead(serialOnline: true, mcpAvailable: false, mcpHasFeatures: false))
        precondition(!FeatureReadPolicy.shouldRead(serialOnline: false, mcpAvailable: false, mcpHasFeatures: false))

        final class Log: @unchecked Sendable {
            let lock = NSLock()
            var shells: [String] = []
            var connects = 0
            var alive = false
            func shell(_ serial: String) -> Bool {
                lock.lock(); shells.append(serial); let alive = self.alive; lock.unlock(); return alive
            }
            func connect() -> CommandResult {
                lock.lock(); connects += 1; lock.unlock()
                return CommandResult(code: 1, output: "skipped", timedOut: false)
            }
        }
        let log = Log()
        let connected = LinkReading(name: "PGT-AN20", detail: "", transport: "无线连接", link: .connected, serial: "dead-phone")
        let link = LinkSession(feedback: StationFeedback(), reader: { _ in connected },
                               shellAlive: { log.shell($0) }, connectCommand: { _ in log.connect() })
        await link.probe(readingControls: false)
        precondition(link.serial == "dead-phone")
        link.noteGatewayLocal(false)
        link.noteGatewayLocal(false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        precondition(log.shells.isEmpty && log.connects == 0, "offline without a prior online sample does not probe")
        link.noteGatewayLocal(true)
        link.noteGatewayLocal(false)
        for _ in 0..<40 where log.shells.isEmpty { try? await Task.sleep(nanoseconds: 25_000_000) }
        precondition(log.shells == ["dead-phone"] && link.serial == nil, "a failed shell true drops the stale adb session")
        for _ in 0..<40 where log.connects == 0 { try? await Task.sleep(nanoseconds: 25_000_000) }
        precondition(log.connects == 1, "a dead session uses the existing reconnect")
        await link.probe(readingControls: false)
        precondition(link.serial == nil, "track-devices style rediscovery does not mark a dead session online")
        log.alive = true
        link.noteGatewayLocal(true)
        link.noteGatewayLocal(false)
        for _ in 0..<40 where link.serial != "dead-phone" { try? await Task.sleep(nanoseconds: 25_000_000) }
        precondition(link.serial == "dead-phone" && log.connects == 1, "a later successful probe restores the session")

        let idle = Log()
        idle.alive = true
        let quiet = LinkSession(feedback: StationFeedback(), reader: { _ in connected },
                                 shellAlive: { idle.shell($0) }, connectCommand: { _ in idle.connect() })
        quiet.idleLivenessNanoseconds = 40_000_000
        quiet.noteLocalMcp(false)
        await quiet.probe(readingControls: false)
        try? await Task.sleep(nanoseconds: 120_000_000)
        precondition(idle.shells.isEmpty, "a closed panel does not probe")
        quiet.notePanel(true)
        for _ in 0..<40 where idle.shells.isEmpty { try? await Task.sleep(nanoseconds: 20_000_000) }
        precondition(!idle.shells.isEmpty && idle.connects == 0, "an open panel probes while local MCP is off")
        let seen = idle.shells.count
        quiet.notePanel(false)
        try? await Task.sleep(nanoseconds: 120_000_000)
        precondition(idle.shells.count == seen, "closing the panel stops the probe")

        let gatewayLog = Log()
        let byGateway = LinkSession(feedback: StationFeedback(), reader: { _ in connected },
                                     shellAlive: { gatewayLog.shell($0) }, connectCommand: { _ in gatewayLog.connect() })
        await byGateway.probe(readingControls: false)
        byGateway.notePanel(false)
        byGateway.noteLocalMcp(true)
        byGateway.noteGatewayLocal(true)
        byGateway.noteGatewayLocal(false)
        for _ in 0..<40 where byGateway.serial != nil { try? await Task.sleep(nanoseconds: 25_000_000) }
        precondition(byGateway.serial == nil && gatewayLog.shells == ["dead-phone"])
        let shellsAtFailure = gatewayLog.shells.count
        byGateway.noteGatewayLocal(true)
        for _ in 0..<40 where byGateway.serial != "dead-phone" { try? await Task.sleep(nanoseconds: 25_000_000) }
        precondition(byGateway.serial == "dead-phone" && gatewayLog.shells.count == shellsAtFailure && gatewayLog.connects == 1,
                     "失败后由网关在线复原")

        let recheckLog = Log()
        let byRecheck = LinkSession(feedback: StationFeedback(), reader: { _ in connected },
                                     shellAlive: { recheckLog.shell($0) }, connectCommand: { _ in recheckLog.connect() })
        byRecheck.idleLivenessNanoseconds = 40_000_000
        await byRecheck.probe(readingControls: false)
        byRecheck.notePanel(false)
        byRecheck.noteLocalMcp(true)
        byRecheck.noteGatewayLocal(true)
        byRecheck.noteGatewayLocal(false)
        for _ in 0..<40 where byRecheck.serial != nil { try? await Task.sleep(nanoseconds: 25_000_000) }
        precondition(byRecheck.serial == nil)
        recheckLog.alive = true
        for _ in 0..<50 where byRecheck.serial != "dead-phone" { try? await Task.sleep(nanoseconds: 20_000_000) }
        precondition(byRecheck.serial == "dead-phone" && recheckLog.shells.count > 1 && recheckLog.connects == 1,
                     "失败后由复查复原")
        let rechecked = recheckLog.shells.count
        try? await Task.sleep(nanoseconds: 120_000_000)
        precondition(recheckLog.shells.count == rechecked, "复查复原后停止")

        let projection = (["1"] + Array(repeating: "0", count: PhoneFeatureState.keys.count) + ["0", "1"]).joined(separator: "\n")
        let features = LinkSession(feedback: StationFeedback(), reader: { _ in connected },
                                    featureShell: { _ in projection })
        await features.probe(readingControls: false)
        await features.readProjectedFeatures()
        precondition(features.phoneFeatures?.master == true && features.phoneFeatures?.allows("shell") == false)
        precondition(features.connectionPreferences == PhoneConnectionPreferences(localMcp: false, remote: true))
    }

    @MainActor static func surfaceObservationTest() {
        let station = Station()
        var signals = 0
        let observation = station.objectWillChange.sink { signals += 1 }
        func expectForwarding(_ source: ObservableObjectPublisher, _ expected: Int, _ why: String) {
            signals = 0
            source.send()
            precondition(signals == expected, why)
        }
        expectForwarding(station.remoteControls.objectWillChange, 0, "closed surfaces do not redraw")
        station.panelVisible = true
        expectForwarding(station.remoteControls.objectWillChange, 1, "opening the panel subscribes immediately using new visibility")
        expectForwarding(station.screen.objectWillChange, 1, "other control-center sessions redraw too")
        expectForwarding(station.commands.objectWillChange, 1, "control center forwards saved commands")
        station.panelVisible = false
        expectForwarding(station.commands.objectWillChange, 0, "closing the panel releases command updates")
        expectForwarding(station.remoteControls.objectWillChange, 0, "closing the panel releases its subscriptions")
        station.workspaceOpen = true
        expectForwarding(station.remoteControls.objectWillChange, 1, "overview forwards remote controls")
        station.page = .peripherals
        expectForwarding(station.torch.objectWillChange, 0, "peripherals no longer subscribes to torch")
        expectForwarding(station.microphone.objectWillChange, 1, "peripherals forwards microphone")
        station.page = .discover
        expectForwarding(station.torch.objectWillChange, 1, "discover forwards torch beat")
        station.page = .photos
        expectForwarding(station.remoteControls.objectWillChange, 0, "a page without that session drops it")
        expectForwarding(station.link.objectWillChange, 1, "link stays subscribed on every open workspace page")
        station.settingsOpen = true
        expectForwarding(station.remoteControls.objectWillChange, 1, "settings general forwards remote controls")
        expectForwarding(station.login.objectWillChange, 1, "settings general forwards login")
        station.settingsPage = .about
        expectForwarding(station.remoteControls.objectWillChange, 0, "about drops remote controls")
        expectForwarding(station.login.objectWillChange, 1, "about keeps login")
        station.panelVisible = true
        station.panelVisible = false
        expectForwarding(station.login.objectWillChange, 1, "closing the panel keeps the other windows")
        station.workspaceOpen = false
        expectForwarding(station.login.objectWillChange, 1, "closing the workspace keeps settings")
        station.settingsOpen = false
        expectForwarding(station.login.objectWillChange, 0, "closing the last surface releases subscriptions")
        observation.cancel()
    }

    @MainActor static func findPhoneStopPollingTest() async {
        let feedback = StationFeedback()
        var phoneRinging = false
        var reads = 0
        var writes = 0
        let controls = RemoteControlsSession(feedback: feedback, startTimer: false, rpc: { _, _, name, args in
            if name == "device_control" {
                precondition(args["action"] as? String == "find_phone")
                writes += 1
                phoneRinging = args["on"] as! Bool
                return try JSONSerialization.data(withJSONObject: ["ringing": phoneRinging])
            }
            reads += 1
            return try JSONSerialization.data(withJSONObject: ["model": "PGT-AN20", "verified": true,
                "stayAwake": false, "stayAwakeAvailable": true, "stayAwakeReason": "",
                "screenshotAvailable": true, "screenshotReason": "",
                "torch": ["on": false, "available": true, "reason": ""],
                "findPhone": ["available": true, "ringing": phoneRinging, "until": 0, "reason": ""]])
        })
        controls.route = { ("fake-status-endpoint", "fake-token") }
        controls.monitoring = true
        controls.refresh()
        for _ in 0..<100 where !controls.canFindPhone { try? await Task.sleep(nanoseconds: 1_000_000) }
        let idleReads = reads
        controls.pollIfNeeded(now: Date().addingTimeInterval(1.1))
        await Task.yield()
        precondition(reads == idleReads, "idle controls retain the longer polling interval")
        controls.setFindPhone(true)
        for _ in 0..<100 where feedback.activity != nil || reads == idleReads { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(controls.findingPhone && writes == 1)
        let ringingReads = reads
        phoneRinging = false // Notification Stop or the phone's automatic timeout.
        feedback.activity = "another operation"
        controls.pollIfNeeded(now: Date().addingTimeInterval(1.1))
        for _ in 0..<100 where controls.findingPhone { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(reads == ringingReads + 1 && !controls.findingPhone,
                     "phone-side stop reaches the Mac after one second, even while another action is busy")
        precondition(writes == 1, "observing phone-side stop must not send another switch command")
        feedback.activity = nil
        controls.monitoring = false
        controls.accessMonitoring = { false }
        let stoppedReads = reads
        controls.pollIfNeeded(now: Date().addingTimeInterval(60))
        await Task.yield()
        precondition(reads == stoppedReads, "inactive monitoring does not poll")
    }

    @MainActor static func findPhoneTest() async {
        let feedback = StationFeedback()
        var ringing = false
        var writes = 0
        var omitCapability = false
        var route: (String, String)? = ("test-endpoint", "test-token")
        let controls = RemoteControlsSession(feedback: feedback, startTimer: false, rpc: { _, _, name, args in
            if name == "device_control" {
                precondition(args["action"] as? String == "find_phone")
                writes += 1
                ringing = args["on"] as! Bool
                if ringing { throw ClipboardRPC.Failure(message: "response lost") }
                return try JSONSerialization.data(withJSONObject: ["ringing": false])
            }
            var status: [String: Any] = ["model": "PGT-AN20", "verified": true,
                "stayAwake": false, "stayAwakeAvailable": true, "stayAwakeReason": "",
                "screenshotAvailable": true, "screenshotReason": "",
                "torch": ["on": false, "available": true, "reason": ""]]
            if !omitCapability { status["findPhone"] = ["available": true, "ringing": ringing, "until": 0, "reason": ""] }
            return try JSONSerialization.data(withJSONObject: status)
        })
        controls.route = { route }
        controls.refresh()
        for _ in 0..<100 where !controls.canFindPhone { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(controls.canFindPhone && !controls.findingPhone)
        controls.setFindPhone(true)
        controls.setFindPhone(true)
        for _ in 0..<100 where feedback.activity != nil || !controls.findingPhone { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(writes == 1 && controls.findingPhone, "lost response is followed by status, never replayed")
        controls.setFindPhone(false)
        for _ in 0..<100 where feedback.activity != nil || controls.findingPhone { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(writes == 2 && !controls.findingPhone)
        omitCapability = true
        controls.refresh()
        for _ in 0..<100 where controls.canFindPhone { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(!controls.canFindPhone && controls.findPhoneReason?.contains("更新") == true, "old phone is disabled with update guidance")
        route = nil
        precondition(!controls.canFindPhone)
    }

    @MainActor static func remoteControlsTest() async {
        let suite = "capture-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let feedback = StationFeedback()
        let setup = SetupSession(feedback: feedback, defaults: defaults)
        setup.installBlocker = { RemoteAccessState(checked: true, permissions: [:]).blocker(for: [.install]) }
        setup.install()
        precondition(setup.installJobID == nil && feedback.activity == nil && feedback.notice?.contains("尚未开始安装") == true,
                     "denied installation does not allocate or overwrite a task ID")
        feedback.notice = nil
        var route: (String, String)? = ("test-endpoint", "test-token")
        var model = "PGT-AN20"
        var torchOn = false
        var writes = 0
        var reads = 0
        var permissions: [String: Bool]? = nil
        let controls = RemoteControlsSession(feedback: feedback, startTimer: false, defaults: defaults, rpc: { _, _, name, args in
            if name == "device_control" && args["action"] as? String == "torch" {
                writes += 1
                torchOn = args["on"] as! Bool // 操作已生效，但应答丢失。
                throw ClipboardRPC.Failure(message: "response lost")
            }
            precondition(name == "device_status")
            reads += 1
            return try JSONSerialization.data(withJSONObject: ["model": model, "verified": model == "PGT-AN20",
                "stayAwake": true, "stayAwakeAvailable": true, "stayAwakeReason": "",
                "screenshotAvailable": true, "screenshotReason": "", "remotePermissions": permissions as Any? ?? NSNull(),
                "torch": ["on": torchOn, "available": true, "reason": ""]])
        })
        controls.route = { route }
        controls.refresh()
        for _ in 0..<100 where controls.reading == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(controls.canCapture && controls.canStayAwake && controls.canTorch && controls.stayAwake)
        permissions = ["controls": true, "files.read": false]
        controls.refresh()
        for _ in 0..<100 where controls.reading?.remotePermissions == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(!controls.canCapture && controls.canStayAwake, "capture is blocked before creating a screenshot when download permission is missing")
        permissions = ["controls": true, "files.read": true]
        controls.refresh()
        for _ in 0..<100 where !controls.canCapture { try? await Task.sleep(nanoseconds: 1_000_000) }
        let readsBeforeTorch = reads
        controls.setTorch(true)
        precondition(!controls.canCapture, "忙时不得重复发起操作")
        for _ in 0..<100 where feedback.activity != nil || reads <= readsBeforeTorch { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(writes == 1 && controls.torchOn && feedback.notice?.contains("结果可能已生效") == true,
                     "丢失应答后只能读取实际状态，不能重放开关")
        route = nil
        precondition(!controls.canCapture && !controls.canTorch, "断线立即禁用控件")
        controls.refresh()
        route = ("another-endpoint", "another-token")
        model = "unsupported"
        controls.refresh()
        for _ in 0..<100 where controls.reading == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(!controls.canCapture && !controls.canStayAwake && !controls.canTorch,
                     "服务器字段不能为未验证型号启用操作")

        var captureCalls = 0
        var statusCalls = 0
        let recovery = RemoteControlsSession(feedback: feedback, startTimer: false, defaults: defaults, rpc: { _, _, name, args in
            if name == "screenshot" && args["action"] as? String == "start" { captureCalls += 1; throw ClipboardRPC.Failure(message: "lost") }
            if name == "task_status" { return Data("{\"state\":\"result_unknown\"}".utf8) }
            if name == "screenshot" && args["action"] as? String == "release" { return Data("{}".utf8) }
            if name == "screenshot" && args["action"] as? String == "status" {
                statusCalls += 1
                return try JSONSerialization.data(withJSONObject: ["available": false])
            }
            precondition(name == "device_status")
            return try JSONSerialization.data(withJSONObject: ["model": "PGT-AN20", "verified": true,
                "stayAwake": true, "stayAwakeAvailable": true, "stayAwakeReason": "",
                "screenshotAvailable": true, "screenshotReason": "",
                "torch": ["on": false, "available": true, "reason": ""]])
        })
        recovery.route = { ("capture-endpoint", "token") }
        recovery.refresh()
        for _ in 0..<100 where recovery.reading == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        recovery.screenshot()
        for _ in 0..<100 where feedback.activity != nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(captureCalls == 1 && recovery.pendingCapture != nil && !recovery.canCapture)
        let restored = RemoteControlsSession(feedback: feedback, startTimer: false, defaults: defaults)
        precondition(restored.pendingCapture?.id == recovery.pendingCapture?.id, "重启后保留原编号")
        recovery.recoverCapture()
        for _ in 0..<100 where feedback.activity != nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(captureCalls == 1 && statusCalls == 1 && recovery.pendingCapture != nil, "未知结果只查询，不重拍")
        recovery.discardCapture()
        for _ in 0..<100 where feedback.activity != nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(recovery.pendingCapture == nil)

        let cleanupID = UUID().uuidString.lowercased()
        let saved = RemoteControlsSession.PendingCapture(id: cleanupID, endpoint: "capture-endpoint", localFile: "/test/saved.png")
        defaults.set(try! JSONEncoder().encode(saved), forKey: "phoneStationPendingCapture")
        var releaseCalls = 0
        let cleanup = RemoteControlsSession(feedback: feedback, startTimer: false, defaults: defaults, rpc: { _, _, name, args in
            if name == "device_status" {
                return try JSONSerialization.data(withJSONObject: ["model": "PGT-AN20", "verified": true,
                    "stayAwake": true, "stayAwakeAvailable": true, "stayAwakeReason": "",
                    "screenshotAvailable": true, "screenshotReason": "", "remotePermissions": ["controls": true],
                    "torch": ["on": false, "available": true, "reason": ""]])
            }
            precondition(name == "screenshot" && args["action"] as? String == "release", "保存后只清理，不重新下载")
            releaseCalls += 1
            if releaseCalls == 1 { throw ClipboardRPC.Failure(message: "lost cleanup response") }
            return Data("{}".utf8)
        })
        cleanup.route = { ("capture-endpoint", "token") }
        cleanup.refresh()
        for _ in 0..<100 where cleanup.reading == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        cleanup.recoverCapture()
        for _ in 0..<100 where feedback.activity != nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(cleanup.pendingCapture != nil)
        cleanup.recoverCapture()
        for _ in 0..<100 where feedback.activity != nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        precondition(cleanup.pendingCapture == nil && releaseCalls == 2)

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32)!
        bitmap.setColor(.red, atX: 0, y: 0)
        let png = bitmap.representation(using: .png, properties: [:])!
        let id = UUID().uuidString.lowercased()
        let info = RemoteCapture.Info(requestId: id, path: "/storage/emulated/0/Download/手机工位/.captures/\(id).png",
            size: png.count, targetVersion: "one", sha256: SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined())
        try! RemoteCapture.validate(info, id: id)
        try! RemoteCapture.verify(png, info: info)
        let page = RemoteCapture.Page(offset: 0, length: png.count,
                                      hex: png.map { String(format: "%02x", $0) }.joined(), targetVersion: "one")
        precondition(try! RemoteCapture.decode(page, info: info, offset: 0) == png)
        var badPage = page; badPage.targetVersion = "changed"
        do { _ = try RemoteCapture.decode(badPage, info: info, offset: 0); preconditionFailure("changed file") } catch {}
        badPage = page; badPage.length = 0
        do { _ = try RemoteCapture.decode(badPage, info: info, offset: 0); preconditionFailure("empty page") } catch {}
        var badInfo = info; badInfo.path = "/storage/emulated/0/Download/another.png"
        do { try RemoteCapture.validate(badInfo, id: id); preconditionFailure("wrong path") } catch {}
        var broken = png; broken[broken.count - 1] ^= 1
        do { try RemoteCapture.verify(broken, info: info); preconditionFailure("corrupt PNG") } catch {}
        print("RemoteControls tests ok")
    }

    @MainActor
    private static func photoCleanupTest() async {
        func tile(_ name: String, _ size: Int) -> PhotoTile {
            PhotoTile(["path": "/storage/emulated/0/Pictures/" + name, "name": name, "modified": 1000, "bytes": size])!
        }
        let shot = tile("Screenshots/holiday.png", 1)
        let dup = [tile("a.jpg", 100), tile("b.jpg", 100)]
        let near = [tile("c.jpg", 2), tile("d.jpg", 3)]
        let blur = tile("e.jpg", 4)
        let remaining = (0..<25).map { tile("IMG-\($0).jpg", $0 + 10) }
        let all = [shot] + dup + near + [blur] + remaining
        var seenHashes = Set<PhotoTile>(), seenPixels = Set<PhotoTile>()
        let sharp = (0..<(16*16*3)).map { i in UInt8((i / 3 / 16 + i / 3 % 16) % 2 == 0 ? 30 : 200) }
        let result = try! await PhotoReviewResult.scan(all) { item in
            seenHashes.insert(item)
            return ["path": item.path, "size": 100, "mtime": 1000, "sha256": String(repeating: "b", count: 64), "targetVersion": "v1"]
        } pixels: { item in
            seenPixels.insert(item)
            if item == blur { return [UInt8](repeating: 80, count: 16*16*3) }
            if near.contains(item) { return sharp }
            let shade = remaining.firstIndex(of: item)! * 5
            return sharp.map { UInt8((Int($0) + shade + 8) % 256) }
        } progress: { _ in }
        precondition(seenHashes == Set(dup) && seenPixels.isDisjoint(with: dup + [shot]))
        precondition(result.groups.count == 4 && result.versions[dup[0].path] == "v1")
        precondition(result.unchecked.isEmpty && result.groups.allSatisfy { !$0.reason.isEmpty })
        precondition(Set(result.sample).isSubset(of: Set(remaining)) && result.sample.count == VisualReview.sampleLimit)
        let allSelected = Set(result.selected(Set(all), current: all))
        precondition(allSelected == Set([shot, dup[1], near[1], blur]), "always retain one photo per match")
        precondition(result.selected([], current: all).isEmpty)
        precondition(result.selected([shot, blur], current: [blur]) == [blur], "skip removed or changed files")
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                    colorSpaceName: .deviceRGB, bytesPerRow: 256, bitsPerPixel: 32)!
        let pngData = png.representation(using: .png, properties: [:])!
        let fitted = AIThumbnailFit.chatImage(pngData, mime: "image/png")
        precondition(fitted?.mime == "image/jpeg" && (fitted?.data.count ?? 0) <= 512 * 1024)
        precondition(AIThumbnailFit.chatImage(Data("fixture".utf8), mime: "image/gif") == nil)
        precondition(PhotoThumbCache.folder(endpoint: "one", device: nil) != PhotoThumbCache.folder(endpoint: "two", device: nil))
        precondition(PhotoThumbCache.folder(endpoint: "one", device: "a") != PhotoThumbCache.folder(endpoint: "one", device: "b"))
    }

    private final class SurfaceKeys: AIKeyStorage {
        private var endpoint: URL?
        private var value: String?
        func key(for endpoint: URL) throws -> String? { self.endpoint == endpoint ? value : nil }
        func replace(_ key: String, for endpoint: URL) throws { self.endpoint = endpoint; value = key }
        func clear() throws { value = nil; endpoint = nil }
    }

    @MainActor
    private static func aiSurfaceTest() {
        func assertDraws<V: View>(_ view: V, _ note: String) {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.nsImage, image.size.width > 40, image.size.height > 40 else {
                preconditionFailure("\(note) did not draw")
            }
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
                preconditionFailure("\(note) has no bitmap")
            }
            var ink = 0
            for y in stride(from: 0, to: rep.pixelsHigh, by: 6) {
                for x in stride(from: 0, to: rep.pixelsWide, by: 6) {
                    if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.15 { ink += 1 }
                }
            }
            precondition(ink > 30, "\(note) looks blank (\(ink) ink samples)")
        }

        let suite = "PhoneStation.AISurface.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AIProviderStore(defaults: defaults, keys: SurfaceKeys())
        let wide = AIProviderSettings(store: store).frame(width: 880, height: 640).padding(28)
        let narrow = AIProviderSettings(store: store).frame(width: 420, height: 820).padding(28)
        assertDraws(wide, "wide model settings")
        assertDraws(narrow, "narrow model settings")
        precondition(AIPreset.ollama.fields.address == "http://127.0.0.1:11434/v1")
        precondition(AIPreset.openAI.fields.model == "gpt-4o-mini")
        precondition(AIPreset.deepSeek.fields.address == "https://api.deepseek.com")
        precondition(AIPreset.custom.fields.address.isEmpty && AIPreset.custom.fields.model.isEmpty)
        let ollama = AIProvider(address: AIPreset.ollama.fields.address, model: AIPreset.ollama.fields.model, name: "本机")!
        try! store.save(ollama, replacement: "")
        precondition(store.active == ollama && !store.hasKey, "a keyless local service is ready without storing a secret")
        let openAI = AIProvider(address: AIPreset.openAI.fields.address, model: AIPreset.openAI.fields.model)!
        try! store.save(openAI, replacement: "")
        precondition(store.active == nil, "a hosted service stays unused until a key is saved")
        try! store.save(ollama, replacement: "")
        assertDraws(AIProviderSettings(store: store).frame(width: 880, height: 640), "saved model settings")

        let field = InlineAppGroupName(name: .constant("工作"), creating: true, valid: true, save: {}, cancel: {})
        assertDraws(field.frame(width: 430).padding(), "inline group name")
        func tile(_ name: String) -> PhotoTile {
            PhotoTile(["path": "/storage/emulated/0/Pictures/" + name, "name": name, "modified": 1000, "bytes": 10])!
        }
        let shots = PhotoCleanupGroup(kind: .screenshot, reason: "文件名或相册路径含有截图标记。",
                                      tiles: [tile("Screenshots/a.png"), tile("Screenshots/b.png")])
        var moved = 0
        let cleanup = PhotoCleanupChoices(groups: [shots], inspect: { _, _ in }, move: { _ in moved += 1 })
            .frame(width: 640, height: 360)
        assertDraws(cleanup, "cleanup preview")
        precondition(moved == 0, "showing cleanup suggestions does not delete photos")
        precondition(shots.selectable.count == 2 && shots.tiles.count == 2)
        print("AI surface tests ok")
    }

    @MainActor
    private static func libraryWorkspaceTest() {
        let notes = PhoneApp(["package": "example.notes", "label": "Notes", "system": false])!
        let maps = PhoneApp(["package": "example.maps", "label": "Maps", "system": false])!
        let other = PhoneApp(["package": "example.other", "label": "Other", "system": false])!
        let sorted = [maps, notes, other]
        let flat = AppGroupSection.sections(for: sorted, names: [], members: [:], showEmptyTargets: false, editing: nil)
        precondition(flat.map(\.id) == [.grid] && flat[0].apps.map(\.id) == sorted.map(\.id))
        let members = ["Work": [notes.id, maps.id], "Empty": []]
        func sections(_ filtered: [PhoneApp], dragging: Bool = false) -> [AppGroupSection] {
            AppGroupSection.sections(for: filtered, names: ["Work", "Empty"], members: members, showEmptyTargets: dragging, editing: nil)
        }
        precondition(sections(sorted).map(\.id) == [.named("Work"), .ungrouped])
        precondition(sections(sorted)[0].apps.map(\.id) == [maps.id, notes.id], "retain the selected sort within a group")
        precondition(sections([other]).map(\.id) == [.ungrouped], "search hides groups with no matches")
        precondition(sections([notes], dragging: true).map(\.id) == [.named("Work"), .named("Empty"), .ungrouped])

        // PhoneEntry & PhoneBrowser.child boundary tests
        precondition(PhoneBrowser.child("Documents", in: FileShare.phoneHome) == "/storage/emulated/0/Documents")
        precondition(PhoneBrowser.child("Android", in: FileShare.phoneHome) == nil)
        precondition(PhoneBrowser.child(".phonestation-trash", in: FileShare.phoneHome) == nil)
        precondition(PhoneBrowser.child("a/b", in: FileShare.phoneHome) == nil)
        precondition(PhoneBrowser.child("..", in: FileShare.phoneHome) == nil)
        let listed = try! PhoneEntry.listing([
            "path": FileShare.phoneHome,
            "entries": [
                ["name": "DCIM", "type": "directory", "size": 0, "mtime": 1000],
                ["name": "Android", "type": "directory", "size": 0, "mtime": 1000],
                ["name": ".phonestation-trash", "type": "directory", "size": 0, "mtime": 1000],
                ["name": "report.pdf", "type": "file", "size": 2048, "mtime": 2000],
                ["name": "../escape", "type": "file", "size": 10, "mtime": 2000],
            ],
        ], at: FileShare.phoneHome)
        precondition(listed.map(\.name) == ["DCIM", "report.pdf"])
        precondition(listed.allSatisfy { !$0.isParent })
        precondition(PhoneEntry.parentDirectory(in: FileShare.phoneHome) == nil)
        let up = PhoneEntry.parentDirectory(in: FileShare.phoneHome + "/DCIM")!
        precondition(up.name == "..." && up.isParent && up.id == ".." && up.path == FileShare.phoneHome && up.directory)
        let nested = PhoneEntry.parentDirectory(in: FileShare.phoneHome + "/DCIM/Camera")!
        precondition(nested.path == FileShare.phoneHome + "/DCIM" && nested.id == "..")
        precondition(PhoneEntry.parentDirectory(in: FileShare.phoneHome + "/Android/obb") == nil)

        // StorageReport parsing & private path filtering
        let report = try! StorageReport([
            "totalBytes": 1000,
            "freeBytes": 250,
            "truncated": true,
            "categories": [
                ["kind": "photos", "bytes": 300],
                ["kind": "apps", "bytes": 200],
                ["kind": "audio", "bytes": 0],
            ],
            "suggestions": [
                ["kind": "cache", "title": "缓存", "bytes": 50, "count": 1, "items": []],
                ["kind": "apk", "title": "旧安装包", "bytes": 100, "count": 1,
                 "items": [["path": "/storage/emulated/0/Download/old.apk", "bytes": 100]]],
                ["kind": "large", "title": "大文件", "bytes": 400, "count": 2,
                 "items": [
                    ["path": "/storage/emulated/0/Android/data/hidden.bin", "bytes": 200],
                    ["path": "/storage/emulated/0/Download/big.zip", "bytes": 200],
                 ]],
            ],
        ])
        precondition(report.total == 1000 && report.free == 250 && report.partial)
        precondition(report.categories.map(\.id) == ["photos", "apps"])
        precondition(report.suggestions.map(\.id) == ["large", "apk"], "cache filtered and sorted by bytes")
        precondition(report.suggestions[0].items.map { $0.paths[0] } == ["/storage/emulated/0/Download/big.zip"], "private path filtered")
        do {
            _ = try StorageReport(["totalBytes": 100, "freeBytes": 200, "categories": [], "suggestions": []])
            preconditionFailure("freeBytes > totalBytes rejected")
        } catch {}

        let batch = try! StorageReport([
            "totalBytes": 5000,
            "freeBytes": 1000,
            "categories": [],
            "suggestions": [
                ["kind": "large", "title": "大文件", "bytes": 4000, "count": 40,
                 "items": [
                    ["path": "/storage/emulated/0/Download/a.bin", "bytes": 30],
                    ["path": "/storage/emulated/0/Download/b.bin", "bytes": 10],
                 ]],
                ["kind": "duplicate", "title": "重复文件", "bytes": 20, "count": 3,
                 "items": [[
                    "bytes": 20,
                    "fileBytes": 10,
                    "paths": [
                        ["path": "/storage/emulated/0/Download/old.txt", "modified": 1000],
                        ["path": "/storage/emulated/0/Download/new.txt", "modified": 5000],
                        ["path": "/storage/emulated/0/Android/data/hidden.txt", "modified": 9000],
                    ],
                 ]]],
            ],
        ])
        let large = batch.suggestions.first { $0.id == "large" }!
        precondition(large.count == 40 && large.items.count == 2)
        precondition(large.listingSource == "共 {0} 项，列出 {1} 项")
        let selected = large.defaultSelection()
        precondition(selected.checked == Set(large.items.flatMap(\.paths)))
        precondition(large.reclaim(checked: selected.checked, keepers: selected.keepers) == 40)
        let one = large.plan(checked: [large.items[0].paths[0]], keepers: [:])
        precondition(one.count == 1 && one[0].name == "a.bin" && one[0].bytes == 30)
        let copies = batch.suggestions.first { $0.id == "duplicate" }!
        precondition(copies.listingSource == "共 {0} 组，列出 {1} 组")
        precondition(copies.items.count == 1 && copies.items[0].paths.count == 2)
        precondition(!copies.items[0].paths.contains { $0.contains("Android") })
        precondition(copies.items[0].newest.hasSuffix("new.txt"))
        precondition(copies.items[0].bytes == 10, "reclaim uses one file, not the waste total")
        let kept = copies.defaultSelection()
        precondition(kept.keepers.values.allSatisfy { $0.hasSuffix("new.txt") })
        let planned = copies.plan(checked: kept.checked, keepers: kept.keepers)
        precondition(planned.map(\.name) == ["old.txt"])
        precondition(copies.reclaim(checked: kept.checked, keepers: kept.keepers) == 10)
        var chosen = kept.keepers
        let older = copies.items[0].paths.first { $0.hasSuffix("old.txt") }!
        let newer = copies.items[0].newest
        for path in copies.items[0].paths { chosen[path] = older }
        var moved = kept.checked
        moved.remove(older)
        moved.insert(newer)
        let swapped = copies.plan(checked: moved, keepers: chosen)
        precondition(swapped.map(\.name) == ["new.txt"] && swapped.allSatisfy { !$0.path.hasSuffix("old.txt") })
        precondition(copies.reclaim(checked: moved, keepers: chosen) == 10)
        let legacy = try! StorageReport([
            "totalBytes": 100,
            "freeBytes": 40,
            "categories": [],
            "suggestions": [[
                "kind": "duplicate", "title": "重复文件", "bytes": 8, "count": 1,
                "items": [["bytes": 8, "paths": [
                    "/storage/emulated/0/Download/a.txt",
                    "/storage/emulated/0/Download/b.txt",
                ]]],
            ]],
        ])
        precondition(legacy.suggestions[0].listingSource == "列出 {0} 组")
        precondition(legacy.suggestions[0].items[0].bytes == 8)
        precondition(legacy.suggestions[0].items[0].newest.hasSuffix("b.txt"), "equal times keep the later path")
        precondition(legacy.removing(legacy.suggestions[0].items[0].paths[0]).suggestions.isEmpty)
        let trio = try! StorageReport([
            "totalBytes": 100,
            "freeBytes": 40,
            "categories": [],
            "suggestions": [[
                "kind": "duplicate", "title": "重复文件", "bytes": 8, "count": 1,
                "items": [["bytes": 8, "paths": [
                    "/storage/emulated/0/Download/a.txt",
                    "/storage/emulated/0/Download/b.txt",
                    "/storage/emulated/0/Download/c.txt",
                ]]],
            ]],
        ])
        precondition(trio.suggestions[0].items[0].bytes == 4)
        precondition(trio.suggestions[0].items[0].newest.hasSuffix("c.txt"))
        let left = trio.removing("/storage/emulated/0/Download/b.txt")
        precondition(left.suggestions[0].items[0].paths.map { ($0 as NSString).lastPathComponent } == ["a.txt", "c.txt"])
        precondition(left.suggestions[0].items[0].modified == [Int64(0), Int64(0)])
        precondition(left.suggestions[0].bytes == 4)
        precondition(StorageReport.unfinished(["a", "b", "c"], succeeded: [true, false, true]) == ["b"])
        precondition(StorageReport.unfinished(["a", "b"], succeeded: [false, false]) == ["a", "b"])
        precondition(StorageReport.cacheNeedsOwnAppOnly("需要增强模式"))
        precondition(StorageReport.cacheNeedsOwnAppOnly("清理失败：需要增强模式"))
        precondition(!StorageReport.cacheNeedsOwnAppOnly("没有这项权限"))

        // PhotoPreview decode checks
        let tinyBmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32)!
        let pngData = tinyBmp.representation(using: .png, properties: [:])!
        let okPreview = PhotoPreview.decode([
            "path": "/storage/emulated/0/DCIM/a.png",
            "decoded": true,
            "mime": "image/png",
            "png": pngData.base64EncodedString(),
        ], for: "/storage/emulated/0/DCIM/a.png")
        precondition(okPreview != nil)
        precondition(PhotoPreview.decode([
            "path": "/storage/emulated/0/DCIM/other.png",
            "decoded": true,
            "mime": "image/png",
            "png": pngData.base64EncodedString(),
        ], for: "/storage/emulated/0/DCIM/a.png") == nil, "mismatched path rejected")
        print("LibraryWorkspace tests ok")
    }

    /// 手机存储工具栏把发送和刷新放在明面，不再提供打不开访达的菜单项。
    @MainActor private static func phoneStorageToolbarTest() {
        _ = NSApplication.shared
        let station = Station()
        precondition(!station.workstationReadRoute.available, "toolbar test stays offline so it does not touch the phone")
        let wide = toolbarMarks(station: station, width: 980)
        precondition(wide.titles.contains("发送到手机"), "phone storage toolbar shows 发送到手机: \(wide.titles) debug \(wide.debug)")
        precondition(wide.titles.contains("刷新"), "phone storage toolbar shows 刷新: \(wide.titles)")
        precondition(!wide.titles.contains("在访达中打开手机存储"), "phone storage has no Finder menu item: \(wide.titles) text \(wide.text)")
        precondition(!wide.text.contains { $0.contains("在访达中打开手机存储") || $0.contains("访达侧栏") || $0 == "显示与位置" },
                     "the Finder prompt and ellipsis menu are gone: \(wide.text)")
        let hidden = wide.titles.first { $0 == "当前显示隐藏项目" || $0 == "当前不显示隐藏项目" }
        precondition(wide.titles == ["发送到手机", "新建文件夹", "刷新", hidden ?? ""],
                     "toolbar order is send, new folder, refresh, hidden: \(wide.titles)")
        precondition(wide.sendWidth > 80 && !wide.sendEnabled, "wide send button shows its title and is unavailable while disconnected: \(wide.sendWidth)")
        let narrow = toolbarMarks(station: station, width: 720)
        precondition(narrow.titles.contains("发送到手机") && narrow.titles.contains("刷新") && !narrow.titles.contains("在访达中打开手机存储"),
                     "narrow toolbar keeps send and refresh without the Finder item: \(narrow.titles)")
        precondition(narrow.sendWidth < 60, "narrow send button keeps only the icon: \(narrow.sendWidth)")
        print("Phone storage toolbar ok")
    }

    private struct ToolbarMarks {
        var titles: [String]
        var text: [String]
        var sendWidth: CGFloat
        var sendEnabled: Bool
        var debug: String
    }

    @MainActor private static func toolbarMarks(station: Station, width: CGFloat) -> ToolbarMarks {
        let host = NSHostingView(rootView: PhoneBrowser(station: station, model: station.phoneFiles, route: station.workstationReadRoute))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 640),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -8000, y: -8000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        let deadline = Date().addingTimeInterval(1.2)
        var found = toolbarControls(in: host)
        while Date() < deadline && found.titles != ["发送到手机", "新建文件夹", "刷新", "当前显示隐藏项目"]
                && found.titles != ["发送到手机", "新建文件夹", "刷新", "当前不显示隐藏项目"] {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            found = toolbarControls(in: host)
        }
        return found
    }

    @MainActor private static func toolbarControls(in root: NSView) -> ToolbarMarks {
        var controls: [(title: String, x: CGFloat, width: CGFloat, enabled: Bool)] = []
        var text: [String] = []
        var notes: [String] = []
        func walk(_ view: NSView) {
            if let field = view as? NSTextField, !field.stringValue.isEmpty { text.append(field.stringValue) }
            if let mark = view as? PhoneToolbarMark {
                let button = enclosingButton(mark)
                let target = button ?? mark
                let frame = target.convert(target.bounds, to: root)
                notes.append("\(mark.title) y=\(Int(frame.minY)) w=\(Int(frame.width)) button=\(button != nil)")
                if frame.minY < 160 {
                    controls.append((mark.title, frame.minX, frame.width, button?.isEnabled ?? false))
                }
            }
            for child in view.subviews { walk(child) }
        }
        walk(root)
        let ordered = controls.sorted { $0.x < $1.x }
        return ToolbarMarks(titles: ordered.map(\.title), text: text,
                            sendWidth: ordered.first?.width ?? 0, sendEnabled: ordered.first?.enabled ?? true,
                            debug: notes.joined(separator: " | "))
    }

    /// G12. A fake transport drives the real photo model. Nothing here deletes a file on the phone.
    @MainActor
    private final class GalleryScript: GalleryTransport {
        struct Reply {
            var data: Data?
            var error: Error?
            var hang = false
            static func data(_ data: Data) -> Reply { Reply(data: data) }
            static func error(_ error: Error) -> Reply { Reply(error: error) }
            static var hang: Reply { Reply(hang: true) }
        }

        var replies: [Reply] = []
        private(set) var requests: [GalleryRequest] = []
        private var parked: [CheckedContinuation<Data, Error>] = []
        var parkedCount: Int { parked.count }

        func send(_ request: GalleryRequest, timeout: TimeInterval) async throws -> Data {
            precondition(timeout == 60, "gallery list timeout \(timeout)")
            requests.append(request)
            precondition(!replies.isEmpty, "no reply for \(Self.describe(request))")
            let reply = replies.removeFirst()
            if reply.hang {
                return try await withCheckedThrowingContinuation { parked.append($0) }
            }
            if let error = reply.error { throw error }
            return reply.data ?? Data()
        }

        func finishOldest(_ data: Data) {
            precondition(!parked.isEmpty, "nothing parked")
            parked.removeFirst().resume(returning: data)
        }

        func failOldest(_ error: Error) {
            precondition(!parked.isEmpty, "nothing parked")
            parked.removeFirst().resume(throwing: error)
        }

        static func describe(_ request: GalleryRequest) -> String {
            switch request {
            case .albums(let preference, let fresh):
                return "albums \(preference) fresh=\(fresh)"
            case .items(let page):
                return "items \(page.album) \(page.position)"
            }
        }
    }

    /// Task 10. Device generation invalidates an in-flight gallery page. The album request is sent again.
    @MainActor
    private static func galleryGenerationSeam() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-seam-\(UUID().uuidString)", isDirectory: true)
        let thumbs = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-seam-thumbs-\(UUID().uuidString)", isDirectory: true)
        defer {
            ClipboardRPC.testSend = nil
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: thumbs)
        }
        try! FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        let station = Station(operationFolder: folder)
        let endpoint = "http://127.0.0.1:18765/mcp"
        station.mcp.testingUse(endpoint: endpoint, token: "seam-token", channel: "local", available: true)
        station.link.testingSerial("phone-a")
        station.applyOperationSignal(deviceID: "phone-a", connected: true, paused: false, endpoint: endpoint, channel: "local")
        let route = station.workstationReadRoute
        precondition(route.available && route.device == "phone-a" && route.endpoint == endpoint, "seam route")
        let generation = station.operations.generation

        final class Gate: @unchecked Sendable {
            struct Call { var name: String; var album: String?; var versioned: Bool }
            let lock = NSLock()
            var calls: [Call] = []
            var replies: [Data] = []
            var entered: CheckedContinuation<Void, Never>?
            var hanging: CheckedContinuation<Data, Error>?

            func takeOrHang(name: String, album: String?, versioned: Bool) -> (Data?, CheckedContinuation<Void, Never>?) {
                lock.lock()
                calls.append(Call(name: name, album: album, versioned: versioned))
                let wake = entered
                entered = nil
                let data = replies.isEmpty ? nil : replies.removeFirst()
                lock.unlock()
                return (data, wake)
            }

            func park(_ continuation: CheckedContinuation<Data, Error>) -> Data? {
                lock.lock()
                defer { lock.unlock() }
                if !replies.isEmpty { return replies.removeFirst() }
                hanging = continuation
                return nil
            }

            func claim(_ count: Int, _ cont: CheckedContinuation<Void, Never>?) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if calls.count >= count { return true }
                entered = cont
                return false
            }

            func enter(name: String, album: String?, versioned: Bool) async throws -> Data {
                let (ready, wake) = takeOrHang(name: name, album: album, versioned: versioned)
                wake?.resume()
                if let ready { return ready }
                return try await withCheckedThrowingContinuation { continuation in
                    if let ready = park(continuation) { continuation.resume(returning: ready) }
                }
            }

            func waitUntil(_ count: Int) async {
                while !claim(count, nil) {
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        if claim(count, cont) { cont.resume() }
                    }
                }
            }

            func push(_ data: Data) {
                lock.lock()
                let pending = hanging
                if pending != nil { hanging = nil } else { replies.append(data) }
                lock.unlock()
                pending?.resume(returning: data)
            }
        }

        let gate = Gate()
        let summary = Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)
        let page = Data(#"{"album":"DCIM/Camera","offset":0,"count":1,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/seam.jpg","name":"seam.jpg","kind":"photo","bytes":1,"modified":5,"album":"DCIM/Camera"}]}"#.utf8)
        gate.push(summary)
        ClipboardRPC.testSend = { _, _, name, arguments, _ in
            guard name == "media_albums" || name == "media_items" else { return nil }
            return try await gate.enter(name: name, album: arguments["album"] as? String, versioned: arguments["galleryVersion"] != nil)
        }
        let model = PhotoLibraryModel(thumbnailDirectory: thumbs)
        let first = Task { await model.ensure(station: station, route: route) }
        await gate.waitUntil(2)
        precondition(gate.calls.map(\.name) == ["media_albums", "media_items"], "opened \(gate.calls.map(\.name))")
        precondition(gate.calls[1].album == "DCIM/Camera" && !gate.calls[1].versioned, "album token \(gate.calls)")
        station.applyOperationSignal(deviceID: nil, connected: false, paused: false, endpoint: endpoint, channel: "local")
        station.applyOperationSignal(deviceID: "phone-a", connected: true, paused: false, endpoint: endpoint, channel: "local")
        precondition(station.operations.generation != generation, "reconnect rotates generation")
        precondition(station.workstationReadRoute == route, "route fields came back")
        gate.push(page)
        await first.value
        precondition(model.items.isEmpty, "old generation committed the gallery page")
        gate.push(page)
        await model.ensure(station: station, route: route)
        precondition(model.items.map(\.name) == ["seam.jpg"], "resumed album \(model.items.map(\.name))")
        precondition(gate.calls.map(\.name) == ["media_albums", "media_items", "media_items"], "resent \(gate.calls.map(\.name))")
        precondition(gate.calls[2].album == "DCIM/Camera" && !gate.calls[2].versioned, "album token changed")
        precondition(model.failure.isEmpty, "cancellation became a gallery error")
        print("Gallery generation seam ok")
    }

    @MainActor
    private static func galleryReadBinding() async {
        let station = Station()
        let route = WorkstationReadRoute(available: true, endpoint: "http://gallery.test", token: "token-a",
                                          device: "phone-a", channel: "local")
        let home = "/storage/emulated/0"
        func photo(_ folder: String, _ name: String) -> String { home + "/" + folder + "/" + name }
        func item(_ path: String, _ album: String, _ modified: Int) -> String {
            let name = (path as NSString).lastPathComponent
            return #"{"path":"\#(path)","name":"\#(name)","kind":"photo","bytes":1,"modified":\#(modified),"album":"\#(album)"}"#
        }
        func v1Page(_ album: String, _ offset: Int, _ count: Int, _ hasMore: Bool, _ items: [String]) -> Data {
            let more = hasMore ? "true" : "false"
            let body = #"{"album":"\#(album)","offset":\#(offset),"count":\#(count),"hasMore":\#(more),"truncated":false,"items":[\#(items.joined(separator: ","))]}"#
            return Data(body.utf8)
        }
        func tool(_ code: String, _ message: String) -> Error {
            ClipboardRPC.Failure(message: message, code: code, layer: .tool, rawCode: code, fromTool: true)
        }
        func integer(_ request: GalleryRequest, _ key: String) -> Int? {
            if let value = request.arguments[key] as? Int { return value }
            return (request.arguments[key] as? NSNumber)?.intValue
        }
        func itemAlbum(_ request: GalleryRequest) -> String? {
            if case .items(let page) = request { return page.album }
            return nil
        }
        let banned = ["UNSUPPORTED_GALLERY_VERSION", "SNAPSHOT_EXPIRED", "Exception", "cursor", "snapshot", "timeout", "permission_denied"]
        func clean(_ text: String, _ note: String) {
            let lower = text.lowercased()
            for word in banned {
                precondition(!lower.contains(word.lowercased()), "\(note) contains \(word): \(text)")
            }
        }
        func until(_ note: String, _ ready: () -> Bool) async {
            for _ in 0..<80 where !ready() { await Task.yield() }
            precondition(ready(), note)
        }
        func model(_ script: GalleryScript, preference: GalleryPreference = .legacy) -> PhotoLibraryModel {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-g12-\(UUID().uuidString)", isDirectory: true)
            try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return PhotoLibraryModel(thumbnailDirectory: directory, preference: preference, transport: script)
        }

        let offlineScript = GalleryScript()
        let offlineModel = model(offlineScript)
        let offline = WorkstationReadRoute(available: false, endpoint: route.endpoint, token: route.token,
                                            device: route.device, channel: route.channel)
        await offlineModel.ensure(station: station, route: offline)
        precondition(offlineScript.requests.isEmpty, "unavailable route sent \(offlineScript.requests.count)")

        let script = GalleryScript()
        let library = model(script)
        let summary = Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":2,"bytes":2,"path":"/storage/emulated/0/DCIM/Camera"},{"id":"Vendor/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/Vendor/Camera"},{"id":"Pictures/Screenshots","name":"截图","count":1,"bytes":1,"path":"/storage/emulated/0/Pictures/Screenshots"},{"id":"Tencent/MicroMsg","name":"微信","count":1,"bytes":1,"path":"/storage/emulated/0/Tencent/MicroMsg"},{"id":"Download/Album","name":"其他","count":1,"bytes":1,"path":"/storage/emulated/0/Download/Album"}],"truncated":false}"#.utf8)
        script.replies = [
            .data(summary),
            .data(v1Page("DCIM/Camera", 0, 2, true, [item(photo("DCIM/Camera", "a.jpg"), "DCIM/Camera", 50)])),
            .error(URLError(.timedOut)),
        ]
        await library.ensure(station: station, route: route)
        precondition(script.requests.first?.arguments.isEmpty == true, "legacy summary sent \(script.requests.first?.arguments ?? [:])")
        precondition(script.requests.compactMap(itemAlbum) == ["DCIM/Camera", "Vendor/Camera"], "opened \(script.requests.map(GalleryScript.describe))")
        precondition(integer(script.requests[1], "offset") == 0 && integer(script.requests[1], "limit") == 36)
        precondition((script.requests[1].arguments["includeAlbums"] as? Bool) == false)
        precondition(script.requests[1].arguments["galleryVersion"] == nil)
        precondition(library.items.contains { $0.name == "a.jpg" } && !library.items.contains { $0.name == "b.jpg" })
        precondition(library.failure.contains("超时") && library.failureAction == .retryPage)
        clean(library.failure, "timeout")
        precondition(script.requests.compactMap(itemAlbum).filter { $0 == "Download/Album" }.isEmpty, "fourth group before scroll")

        script.replies = [
            .data(v1Page("Vendor/Camera", 0, 1, false, [item(photo("Vendor/Camera", "b.jpg"), "Vendor/Camera", 40)])),
            .data(v1Page("Pictures/Screenshots", 0, 1, false, [item(photo("Pictures/Screenshots", "c.jpg"), "Pictures/Screenshots", 30)])),
            .data(v1Page("Tencent/MicroMsg", 0, 1, false, [item(photo("Tencent/MicroMsg", "d.jpg"), "Tencent/MicroMsg", 20)])),
        ]
        await library.performFailure(station: station, route: route)
        precondition(library.failure.isEmpty && library.failureAction == nil)
        precondition(library.groups.map(\.id) == ["camera", "screenshots", "wechat"], "\(library.groups.map(\.id))")
        precondition(library.groups.first { $0.id == "camera" }?.hasMore == true)
        precondition(library.hasLaterGroups)
        precondition(!library.userScrolled)
        precondition(script.requests.compactMap(itemAlbum).filter { $0 == "Download/Album" }.isEmpty, "fourth group still waiting")
        let seen = Set(library.items.map(\.name))
        precondition(seen.isSuperset(of: ["a.jpg", "b.jpg", "c.jpg", "d.jpg"]) && !seen.contains("e.jpg"))

        script.replies = [.data(v1Page("Download/Album", 0, 1, false, [item(photo("Download/Album", "e.jpg"), "Download/Album", 10)]))]
        library.noteScrolled(station: station, route: route)
        await until("fourth group") { library.items.contains { $0.name == "e.jpg" } }
        script.replies = [.data(v1Page("DCIM/Camera", 1, 2, false, [item(photo("DCIM/Camera", "a2.jpg"), "DCIM/Camera", 60)]))]
        await library.loadPage("camera", station: station, route: route)
        precondition(script.requests.compactMap(itemAlbum) == [
            "DCIM/Camera", "Vendor/Camera", "Vendor/Camera", "Pictures/Screenshots", "Tencent/MicroMsg", "Download/Album", "DCIM/Camera",
        ], "order \(script.requests.map(GalleryScript.describe))")
        precondition(integer(script.requests.last!, "offset") == 1)
        precondition(Set(library.items.map(\.name)).isSuperset(of: ["a.jpg", "a2.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"]))
        precondition(library.groups.map(\.id) == ["camera", "screenshots", "wechat", "other:其他"], "\(library.groups.map(\.id))")
        let held = script.requests.count
        await library.ensure(station: station, route: route)
        precondition(script.requests.count == held, "redraw sent another request")

        let keptScript = GalleryScript()
        let kept = model(keptScript)
        keptScript.replies = [
            .data(Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)),
            .data(v1Page("DCIM/Camera", 0, 1, false, [item(photo("DCIM/Camera", "keep.jpg"), "DCIM/Camera", 5)])),
        ]
        await kept.ensure(station: station, route: route)
        precondition(kept.items.map(\.name) == ["keep.jpg"])
        keptScript.replies = [.error(URLError(.timedOut))]
        await kept.reload(station: station, route: route)
        precondition(kept.items.map(\.name) == ["keep.jpg"], "failed refresh cleared the grid")
        precondition(kept.failure.contains("超时") && kept.failureAction == .retryPage)
        clean(kept.failure, "kept timeout")
        keptScript.replies = [.data(Data(#"{"albums":[{"id":"all","name":"全部","count":0,"bytes":0}],"truncated":false}"#.utf8))]
        await kept.reload(station: station, route: route)
        precondition(kept.items.isEmpty && kept.groups.isEmpty && kept.failure.isEmpty, "empty library did not clear")

        let deniedScript = GalleryScript()
        let denied = model(deniedScript)
        deniedScript.replies = [
            .data(Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)),
            .data(v1Page("DCIM/Camera", 0, 1, false, [item(photo("DCIM/Camera", "secret.jpg"), "DCIM/Camera", 5)])),
        ]
        await denied.ensure(station: station, route: route)
        deniedScript.replies = [.error(tool("PERMISSION_DENIED", "PERMISSION_DENIED"))]
        await denied.reload(station: station, route: route)
        precondition(denied.items.isEmpty && denied.groups.isEmpty, "permission left the old grid")
        precondition(denied.failure == "没有读取照片和视频的权限。" && denied.failureAction == .permissions)
        clean(denied.failure, "permission")

        let cache = LibraryCache()
        let phoneA = LibraryCacheKey(endpoint: route.endpoint, device: "phone-a")
        let phoneB = LibraryCacheKey(endpoint: route.endpoint, device: "phone-b")
        let owned = cache.photos(for: phoneA)
        owned.items = [PhotoTile(["path": photo("DCIM/Camera", "old.jpg"), "name": "old.jpg", "modified": 1, "bytes": 1])!]
        let other = cache.photos(for: phoneB)
        precondition(other !== owned && other.items.isEmpty, "new phone showed the previous library")
        precondition(cache.photos(for: phoneB) === other)
        let sameCache = LibraryCache()
        let stable = sameCache.photos(for: phoneA)
        precondition(sameCache.photos(for: phoneA) === stable, "same phone created a second model")

        let lateScript = GalleryScript()
        let late = model(lateScript)
        lateScript.replies = [.hang, .hang, .data(v1Page("DCIM/Camera", 0, 1, false, [item(photo("DCIM/Camera", "good.jpg"), "DCIM/Camera", 5)]))]
        let lateSummary = Data(#"{"albums":[{"id":"Download/Album","name":"其他","count":1,"bytes":1,"path":"/storage/emulated/0/Download/Album"}],"truncated":false}"#.utf8)
        let goodSummary = Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)
        let firstRead = Task { await late.ensure(station: station, route: route) }
        await until("first hang") { lateScript.parkedCount == 1 }
        let refreshed = Task { await late.reload(station: station, route: route) }
        await until("refresh hang") { lateScript.parkedCount == 2 }
        lateScript.finishOldest(lateSummary)
        for _ in 0..<30 { await Task.yield() }
        precondition(lateScript.requests.count == 2, "late summary continued \(lateScript.requests.map(GalleryScript.describe))")
        precondition(!late.items.contains { $0.name == "late.jpg" })
        lateScript.finishOldest(goodSummary)
        await until("refresh page") { late.items.contains { $0.name == "good.jpg" } }
        precondition(!late.items.contains { $0.name == "late.jpg" })
        await firstRead.value
        await refreshed.value

        let accessScript = GalleryScript()
        let accessModel = model(accessScript)
        accessScript.replies = [.hang]
        let token1 = accessModel.openAccess()
        let visit = Task { await accessModel.ensure(station: station, route: route) }
        await until("access hang") { accessScript.parkedCount == 1 }
        let token2 = accessModel.openAccess()
        accessModel.closeAccess(token1)
        precondition(accessScript.parkedCount == 1, "old access cancelled the current read")
        accessModel.closeAccess(token2)
        accessScript.failOldest(CancellationError())
        await visit.value
        precondition(accessModel.items.isEmpty && accessScript.requests.count == 1)

        let downScript = GalleryScript()
        let down = model(downScript, preference: .preferV2)
        downScript.replies = [
            .error(tool("UNSUPPORTED_GALLERY_VERSION", "UNSUPPORTED_GALLERY_VERSION")),
            .data(Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)),
            .data(v1Page("DCIM/Camera", 0, 1, false, [item(photo("DCIM/Camera", "down.jpg"), "DCIM/Camera", 5)])),
        ]
        await down.ensure(station: station, route: route)
        precondition(down.items.contains { $0.name == "down.jpg" })
        let albumCalls = downScript.requests.filter { if case .albums = $0 { return true }; return false }
        precondition(albumCalls.count == 2, "downgrade calls \(albumCalls.map(GalleryScript.describe))")
        precondition(integer(albumCalls[0], "galleryVersion") == 2)
        precondition(albumCalls[1].arguments["galleryVersion"] == nil)
        clean(down.failure, "downgrade")

        let rpcScript = GalleryScript()
        let rpc = model(rpcScript, preference: .preferV2)
        rpcScript.replies = [.error(ClipboardRPC.Failure(message: "UNSUPPORTED_GALLERY_VERSION", code: "UNSUPPORTED_GALLERY_VERSION", layer: .rpc, rawCode: "UNSUPPORTED_GALLERY_VERSION", fromTool: false))]
        await rpc.ensure(station: station, route: route)
        precondition(rpcScript.requests.count == 1, "json-rpc version code downgraded")
        precondition(rpc.items.isEmpty)
        clean(rpc.failure, "json-rpc")

        let expiredScript = GalleryScript()
        let expired = model(expiredScript)
        let oneSummary = Data(#"{"albums":[{"id":"DCIM/Camera","name":"相机","count":1,"bytes":1,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#.utf8)
        expiredScript.replies = [
            .data(oneSummary),
            .error(tool("SNAPSHOT_EXPIRED", "SNAPSHOT_EXPIRED")),
            .data(oneSummary),
            .error(tool("SNAPSHOT_EXPIRED", "SNAPSHOT_EXPIRED")),
        ]
        await expired.ensure(station: station, route: route)
        let expiredAlbums = expiredScript.requests.filter { if case .albums = $0 { return true }; return false }
        precondition(expiredAlbums.count == 2 && expiredScript.requests.count == 4, "expiry \(expiredScript.requests.map(GalleryScript.describe))")
        precondition(expired.failure == "图库已变化，请重新读取。" && expired.failureAction == .reread)
        clean(expired.failure, "expired")

        let cursorScript = GalleryScript()
        let cursor = model(cursorScript)
        cursorScript.replies = [
            .data(oneSummary),
            .error(tool("INVALID_CURSOR", "INVALID_CURSOR")),
        ]
        await cursor.ensure(station: station, route: route)
        precondition(cursorScript.requests.count == 2, "invalid cursor reopened \(cursorScript.requests.map(GalleryScript.describe))")
        precondition(cursor.failure == "读取位置无效，请重新读取。" && cursor.failureAction == .reread)
        clean(cursor.failure, "cursor")

        let brokenScript = GalleryScript()
        let broken = model(brokenScript)
        brokenScript.replies = [
            .data(oneSummary),
            .data(Data(#"{"album":"DCIM/Camera","count":1,"hasMore":false,"truncated":false,"items":[]}"#.utf8)),
        ]
        await broken.ensure(station: station, route: route)
        precondition(broken.items.isEmpty && broken.failure == "读取照片和视频没有完成。")
        clean(broken.failure, "malformed")
        precondition(brokenScript.requests.count == 2)

        let duplicateScript = GalleryScript()
        let duplicate = model(duplicateScript, preference: .preferV2)
        let snap = "0123456789abcdef0123456789abcdef"
        duplicateScript.replies = [
            .data(Data(#"{"galleryVersion":2,"snapshot":"\#(snap)","truncated":false,"albums":[{"id":"all","name":"全部","count":2,"bytes":2},{"id":"dir/DCIM/Camera","name":"相机","count":2,"bytes":2,"path":"/storage/emulated/0/DCIM/Camera"}]}"#.utf8)),
            .data(Data(#"{"galleryVersion":2,"snapshot":"\#(snap)","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1,"modified":1700000000000,"album":"dir/DCIM/Camera"}],"nextCursor":"\#(snap).1.1"}"#.utf8)),
        ]
        await duplicate.ensure(station: station, route: route)
        precondition(duplicate.items.map(\.name) == ["a.jpg"])
        duplicateScript.replies = [.data(Data(#"{"galleryVersion":2,"snapshot":"\#(snap)","album":"dir/DCIM/Camera","start":1,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1,"modified":1700000000000,"album":"dir/DCIM/Camera"}],"nextCursor":null}"#.utf8))]
        duplicate.noteScrolled(station: station, route: route)
        await duplicate.loadPage("camera", station: station, route: route)
        precondition(duplicate.items.map(\.name) == ["a.jpg"] && !duplicate.partial, "duplicate page committed")
        precondition(duplicate.failure == "读取照片和视频没有完成。" && duplicate.failureAction == .reread)
        clean(duplicate.failure, "duplicate")

        let legacyScript = GalleryScript()
        let legacy = model(legacyScript)
        legacyScript.replies = [
            .data(Data(#"{"albums":[{"id":"","name":"全部","count":2,"bytes":2}],"truncated":false}"#.utf8)),
            .data(v1Page("", 0, 2, true, [
                item(photo("DCIM/Camera", "a.jpg"), "DCIM/Camera", 8),
                item(photo("Pictures/Screenshots", "s.jpg"), "Pictures/Screenshots", 7),
            ])),
        ]
        await legacy.ensure(station: station, route: route)
        precondition(legacy.groups.map(\.id) == ["camera", "screenshots"], "\(legacy.groups.map(\.id))")
        precondition(legacy.groups.allSatisfy { !$0.hasMore } && legacy.hasLaterGroups, "legacy tail")
        precondition(legacyScript.requests.compactMap(itemAlbum) == [""])
        legacyScript.replies = [.data(v1Page("", 2, 2, false, []))]
        legacy.noteScrolled(station: station, route: route)
        await until("legacy tail") { legacyScript.requests.compactMap(itemAlbum).count == 2 }
        precondition(legacyScript.requests.compactMap(itemAlbum) == ["", ""])
        precondition(integer(legacyScript.requests.last!, "offset") == 2)
        precondition(legacy.groups.map(\.id) == ["camera", "screenshots"])
        precondition(!legacy.hasLaterGroups)
        precondition(!legacyScript.requests.contains { itemAlbum($0) == "DCIM/Camera" })

        func echoVirtual(_ preference: GalleryPreference) async {
            let script = GalleryScript()
            let library = model(script, preference: preference)
            let summary = Data(#"{"albums":[{"id":".","name":"手机存储","count":2,"bytes":2},{"id":"./all","name":"全部照片","count":1,"bytes":1,"path":"/storage/emulated/0/all"}],"truncated":false}"#.utf8)
            script.replies = [
                .data(summary),
                .data(v1Page(".", 0, 2, false, [
                    item("/storage/emulated/0/root.jpg", ".", 5),
                    item("/storage/emulated/0/also.jpg", ".", 4),
                ])),
                .data(v1Page("./all", 0, 1, false, [item("/storage/emulated/0/all/x.jpg", "./all", 3)])),
            ]
            await library.ensure(station: station, route: route)
            let sent = script.requests.compactMap(itemAlbum)
            precondition(sent == [".", "./all"], "virtual ids \(preference) \(script.requests.map(GalleryScript.describe))")
            precondition(!sent.contains("dir/") && !sent.contains("dir/all") && !sent.contains("dir/all"))
            for request in script.requests {
                if case .items = request {
                    precondition(request.arguments["galleryVersion"] == nil, "virtual page sent a version")
                }
            }
            if preference == .legacy {
                precondition(script.requests.first?.arguments.isEmpty == true, "legacy summary adds fields")
            } else {
                precondition(integer(script.requests[0], "galleryVersion") == 2, "preferV2 summary")
                precondition(script.requests.dropFirst().allSatisfy { $0.arguments["galleryVersion"] == nil }, "a v1 summary stays on v1")
            }
            let names = Set(library.items.map(\.name))
            precondition(names.isSuperset(of: ["root.jpg", "also.jpg", "x.jpg"]), "virtual rows \(names)")
        }
        await echoVirtual(.legacy)
        await echoVirtual(.preferV2)

        let catalogURL = URL(fileURLWithPath: "app/i18n/en.json")
        let catalog = try! JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as! [String: String]
        for key in ["重试本页", "重新读取", "查看连接与权限", "没有读取照片和视频的权限。", "图库已变化，请重新读取。", "读取位置无效，请重新读取。", "图库正忙，请稍后再试。", "读取照片和视频没有完成。", "系统图库暂时读不出来。", "读取超时，可以再试。", "读取超时，已保留刚才的照片和视频。"] {
            let english = catalog[key] ?? ""
            precondition(!english.isEmpty, "missing english \(key)")
            clean(english, key)
            clean(key, key)
        }
        print("Gallery read binding ok")
    }

    /// G01. Old JSON is not V2. The 73-versus-36 function is the isolated host algorithm.
    /// galleryReadBinding checks the live model. This freeze keeps the old payloads and the known page cut.
    /// That is not a live window run.
    private static func legacyGalleryFreeze() {
        let summary = #"{"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}],"truncated":false}"#
        let page = #"{"album":"DCIM/Camera","items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"},{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"DCIM/Camera","duration":7500}],"count":2,"offset":0,"hasMore":false,"truncated":false}"#
        let sampleSummary = #"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","truncated":false,"albums":[{"id":"all","name":"全部","count":2,"bytes":3096},{"id":"dir/DCIM/Camera","name":"相机","count":2,"bytes":3096,"path":"/storage/emulated/0/DCIM/Camera"}]}"#
        let samplePage = #"{"galleryVersion":2,"snapshot":"0123456789abcdef0123456789abcdef","album":"dir/DCIM/Camera","start":0,"count":2,"hasMore":true,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/b.mp4","name":"b.mp4","kind":"video","bytes":2048,"modified":1700000000000,"album":"dir/DCIM/Camera","duration":7500}],"nextCursor":"0123456789abcdef0123456789abcdef.1.1"}"#
        let v1Page = #"{"album":"DCIM/Camera","offset":1,"count":2,"hasMore":false,"truncated":false,"items":[{"path":"/storage/emulated/0/DCIM/Camera/a.jpg","name":"a.jpg","kind":"photo","bytes":1048,"modified":1700000000000,"album":"DCIM/Camera"}]}"#
        precondition(Data(summary.utf8).count == 183 && Data(page.utf8).count == 382, "old payload bytes")
        let summaryObject = try! JSONSerialization.jsonObject(with: Data(summary.utf8)) as! [String: Any]
        let pageObject = try! JSONSerialization.jsonObject(with: Data(page.utf8)) as! [String: Any]
        precondition(!legacyGalleryV2(summaryObject) && !legacyGalleryV2(pageObject) && !legacyGalleryV2(try! JSONSerialization.jsonObject(with: Data(v1Page.utf8)) as! [String: Any]), "old payloads are not v2")
        precondition(legacyGalleryV2(try! JSONSerialization.jsonObject(with: Data(sampleSummary.utf8)) as! [String: Any]), "sample summary is v2")
        precondition(legacyGalleryV2(try! JSONSerialization.jsonObject(with: Data(samplePage.utf8)) as! [String: Any]), "sample page is v2")
        precondition(summaryObject["galleryVersion"] == nil && summaryObject["snapshot"] == nil, "old summary has no new fields")
        precondition(pageObject["galleryVersion"] == nil && pageObject["snapshot"] == nil && pageObject["nextCursor"] == nil && pageObject["start"] == nil, "old page has no new fields")
        let albums = summaryObject["albums"] as! [[String: Any]]
        precondition(albums.map { $0["id"] as! String } == ["all", "DCIM/Camera"], "album order")
        precondition((albums[0]["count"] as! NSNumber).intValue == 2 && albums[0]["bytes"] is NSNumber && albums[0]["name"] is String, "album types")
        precondition((summaryObject["truncated"] as! NSNumber).boolValue == false, "truncated type")
        let refs = legacyAlbums(summaryObject)!
        let plans = PhotoGroups.plan(refs)
        precondition(plans.count == 1 && plans[0].id == "camera" && plans[0].title == "相机" && plans[0].count == 2, "old camera group \(plans)")
        let rows = pageObject["items"] as! [[String: Any]]
        let tiles = rows.compactMap { PhotoTile($0) }
        precondition(tiles.map(\.name) == ["a.jpg", "b.mp4"], "old path order \(tiles.map(\.name))")
        precondition(tiles[0].kind == "photo" && tiles[1].kind == "video" && tiles[1].duration == 7500 && tiles[0].bytes == 1048, "old item fields")
        precondition((pageObject["offset"] as! NSNumber).intValue == 0 && (pageObject["hasMore"] as! NSNumber).boolValue == false, "old page position")
        let envelope = #"{"content":[{"type":"text","text":"{\"error\":\"没有这个文件\"}"}],"isError":true}"#
        let plain = #"{"content":[{"type":"text","text":"没有这个方法"}],"isError":true}"#
        precondition(Data(envelope.utf8).count == 88 && Data(plain.utf8).count == 72, "error envelope bytes")
        let structured = ClipboardRPC.failure(fromToolText: #"{"error":"没有这个文件"}"#)
        precondition(structured.message == "没有这个文件" && structured.fromTool && structured.layer == .tool, "structured error")
        let plainFailure = ClipboardRPC.failure(fromToolText: "没有这个方法")
        precondition(plainFailure.message == "没有这个方法" && plainFailure.code == nil, "plain error stays text")
        precondition(legacyAlbums(["error": "系统图库暂时读不出来。"]) == nil, "no source does not invent an empty library")
        precondition(legacyAlbums([:]) == nil, "missing albums is not an empty library")

        let kept = legacyTakeThenFilter(excludedAt: 36)
        precondition(kept.numbers == [Int]((39...74).reversed()) && !kept.hasMore, "old algorithm keeps the first 36 \(kept.numbers)")
        let filtered = legacyFilterThenTake(start: 0, limit: 73)
        precondition(filtered.count == 73 && filtered[0] == 74 && filtered[35] == 39 && filtered[36] == 37 && filtered[72] == 1, "73 valid rows")
        precondition(legacyFilterThenTake(start: 0, limit: 36).count == 36 && legacyHasMore(start: 0, limit: 36), "filtered first page continues")
        precondition(legacyFilterThenTake(start: 36, limit: 36) == [Int]((2...37).reversed()) && legacyHasMore(start: 36, limit: 36), "filtered second page")
        precondition(legacyFilterThenTake(start: 72, limit: 36) == [1] && !legacyHasMore(start: 72, limit: 36), "filtered last page")
        let movedFirst = legacyTakeThenFilter(excludedAt: 0)
        let movedLast = legacyTakeThenFilter(excludedAt: 73)
        precondition(movedFirst.numbers.count == 36 && !movedFirst.hasMore, "invalid first row stops the old window")
        precondition(movedLast.numbers.first == 74 && movedLast.hasMore, "invalid last row leaves a full probe")

        let first = tiles
        let second = ClipboardRPC.failure(fromToolText: #"{"error":"系统图库暂时读不出来。"}"#)
        precondition(first.count == 2 && second.message.contains("系统图库"), "second group failure leaves the first page")
        let renewed = pageObject
        precondition(renewed["snapshot"] == nil && (renewed["offset"] as! NSNumber).intValue == 0, "old renewal repeats offset and has no snapshot")
        print("Legacy gallery freeze ok")
    }

    private static func legacyGalleryV2(_ payload: [String: Any]) -> Bool {
        guard let version = payload["galleryVersion"] as? NSNumber, version.intValue == 2, !CFNumberIsFloatType(version),
              let snapshot = payload["snapshot"] as? String else { return false }
        return snapshot.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil
    }

    private static func legacyAlbums(_ page: [String: Any]) -> [PhotoAlbumRef]? {
        guard let raw = page["albums"] as? [[String: Any]] else { return nil }
        return raw.compactMap { row in
            guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
            return PhotoAlbumRef(id: id, name: name, count: (row["count"] as? NSNumber)?.intValue ?? 0)
        }
    }

    private static func legacyFilterThenTake(start: Int, limit: Int) -> [Int] {
        let valid = Array((1...74).reversed().filter { $0 != 38 })
        guard start < valid.count else { return [] }
        return Array(valid[start..<min(valid.count, start + limit)])
    }

    private static func legacyHasMore(start: Int, limit: Int) -> Bool {
        start + legacyFilterThenTake(start: start, limit: limit).count < 73
    }

    private static func legacyTakeThenFilter(excludedAt: Int) -> (numbers: [Int], hasMore: Bool) {
        let valid = legacyFilterThenTake(start: 0, limit: 73)
        var raw: [Int?] = []
        var cursor = 0
        for index in 0...valid.count {
            if index == excludedAt {
                raw.append(nil)
            } else {
                raw.append(valid[cursor])
                cursor += 1
            }
        }
        var page: [Int] = []
        var hasMore = false
        for number in raw.prefix(37) {
            guard let number else { continue }
            if page.count == 36 {
                hasMore = true
                break
            }
            page.append(number)
        }
        return (page, hasMore)
    }

    @MainActor
    private static func operationBindingTest() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("station-operations-\(UUID().uuidString)", isDirectory: true)
        let station = Station(operationFolder: folder)
        let initial = station.operations.generation
        station.applyOperationSignal(deviceID: "phone-a", connected: true, paused: false, endpoint: "http://127.0.0.1:18765", channel: "local")
        let first = station.operations.currentOwner!
        precondition(first.deviceID == "phone-a" && first.generation != initial)
        station.applyOperationSignal(deviceID: "phone-b", connected: true, paused: false, endpoint: "http://127.0.0.1:18765", channel: "local")
        station.applyOperationSignal(deviceID: "phone-a", connected: true, paused: false, endpoint: "http://127.0.0.1:18765", channel: "local")
        precondition(station.operations.currentOwner?.deviceID == "phone-a")
        precondition(station.operations.currentOwner?.generation != first.generation, "A→B→A invalidates the first generation")
        let stale = OperationTicket(key: OperationKey(owner: first, taskID: UUID()),
                                    deadline: ContinuousClock().now.advanced(by: .seconds(30)))
        var sends = 0
        if station.operations.authorizeSend(stale) { sends += 1 }
        precondition(sends == 0, "fake network does not send for the old generation")
        var updates = 0
        if station.operations.currentOwner == stale.key.owner { updates += 1 }
        precondition(updates == 0, "an old callback does not update the current device")
        let live = station.operations.generation
        station.applyOperationSignal(deviceID: nil, connected: false, paused: false, endpoint: "http://127.0.0.1:18765", channel: "local")
        station.applyOperationSignal(deviceID: "phone-a", connected: true, paused: false, endpoint: "http://127.0.0.1:18765", channel: "local")
        precondition(station.operations.generation != live, "the same address reconnects under a new generation")
        let resumedOwner = station.operations.currentOwner!
        let openTicket = OperationTicket(key: OperationKey(owner: resumedOwner, taskID: UUID()),
                                         deadline: ContinuousClock().now.advanced(by: .seconds(30)))
        station.applyOperationSignal(deviceID: "phone-a", connected: true, paused: true, endpoint: "http://127.0.0.1:18765", channel: "local")
        precondition(station.operations.currentOwner == nil, "a paused phone accepts no mutation")
        precondition(!station.operations.authorizeSend(openTicket), "pausing sends the open ticket 0 times")
        station.applyOperationSignal(deviceID: nil, connected: false, paused: false, endpoint: "http://127.0.0.1:18765", channel: "local")
        precondition(station.operations.currentOwner == nil)
        precondition(station.operations.confirmMessage == "请先确认目标手机")
        precondition(station.operations.allowsLocalBrowsing)
        station.requestTargetConfirmation()
        precondition(station.settingsOpen && station.settingsPage == .connection, "missing identity opens the confirmation page")
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    static func rpcDeadlineTest() async throws {
        let queue = StationRPCQueue()
        final class Gate: @unchecked Sendable {
            var release: CheckedContinuation<Data, Error>?
            var sent = 0
        }
        let gate = Gate()
        let holder = Task {
            try await queue.run(priority: 0) {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
                    gate.release = cont
                }
            }
        }
        var spins = 0
        while gate.release == nil {
            await Task.yield()
            spins += 1
            precondition(spins < 10_000, "holder did not start")
        }
        let clock = ContinuousClock()
        let started = clock.now
        let expired = Task {
            try await queue.run(priority: 0, deadline: clock.now.advanced(by: .milliseconds(30))) {
                gate.sent += 1
                return Data()
            }
        }
        do {
            _ = try await expired.value
            preconditionFailure("deadline returned success")
        } catch {
            precondition(error.localizedDescription == ClipboardRPC.notSentMessage, "deadline error lost: \(error.localizedDescription)")
        }
        precondition(clock.now - started < .milliseconds(800), "deadline waited for the holder")
        precondition(gate.sent == 0, "expired request was sent")
        let cancelled = Task {
            try await queue.run(priority: 1) {
                gate.sent += 1
                return Data()
            }
        }
        spins = 0
        while await queue.waitingCount != 1 {
            await Task.yield()
            spins += 1
            precondition(spins < 10_000, "cancel target was not queued")
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            preconditionFailure("cancel must throw")
        } catch is CancellationError {
        } catch { preconditionFailure("cancel resumed as \(error)") }
        let waiting = await queue.waitingCount
        precondition(gate.sent == 0 && waiting == 0, "cancelled request stayed queued or ran")
        let followed = Task {
            try await queue.run(priority: 0, deadline: clock.now.advanced(by: .seconds(2))) {
                gate.sent += 1
                return Data("ok".utf8)
            }
        }
        try await Task.sleep(nanoseconds: 40_000_000)
        precondition(gate.sent == 0, "next request started before release")
        gate.release?.resume(returning: Data())
        _ = try await holder.value
        let body = try await followed.value
        precondition(body == Data("ok".utf8) && gate.sent == 1, "remaining budget did not run after release")
        do {
            _ = try await ClipboardRPC.callDetached(endpoint: "http://127.0.0.1/mcp", token: "fixture",
                                                     name: "station_test_detached", arguments: [:], timeout: 0)
            preconditionFailure("detached request without budget was sent")
        } catch {
            precondition(error.localizedDescription == ClipboardRPC.notSentMessage, "detached budget error lost: \(error.localizedDescription)")
        }
    }

    private static func enclosingButton(_ view: NSView) -> NSButton? {
        var current: NSView? = view
        while let node = current {
            if let button = node as? NSButton { return button }
            current = node.superview
        }
        return nil
    }
}
