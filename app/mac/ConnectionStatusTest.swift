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
        workstationPresentationTest()
        operationBindingTest()
        activityReceiptsTest()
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

    /// G01. Old JSON is not V2. The 73-versus-36 function is the isolated host algorithm.
    /// PhotoLibrary.finishRead is private, so the second-group error is checked through ClipboardRPC
    /// and the already decoded first page is left in place. That is not a live window run.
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
