import AppKit
import Combine
import CoreGraphics
import Darwin
import Foundation

enum CameraFacing: String, CaseIterable {
    case back, front

    var title: String { self == .back ? "后置摄像头" : "前置摄像头" }
}

enum CameraOBS {
    static let collection = "手机工位摄像头（自动）"
    static let scene = "手机工位摄像头"
    static let fileName = "phone-station-camera.json"

    static func prepare(directory: URL, script: URL, control: URL, status: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(fileName)
        let scripts: [[String: Any]] = [["path": script.path,
            "settings": ["control_path": control.path, "status_path": status.path]]]
        var collectionData: [String: Any]
        if manager.fileExists(atPath: target.path) {
            guard let existing = try JSONSerialization.jsonObject(with: Data(contentsOf: target)) as? [String: Any],
                  existing["name"] as? String == collection,
                  let modules = existing["modules"] as? [String: Any],
                  let installedScripts = modules["scripts-tool"] as? [[String: Any]],
                  installedScripts.filter({ ($0["path"] as? String)?.hasSuffix("/obs/camera.lua") == true }).count == 1,
                  let sources = existing["sources"] as? [[String: Any]],
                  sources.contains(where: { $0["id"] as? String == "scene" && $0["name"] as? String == scene }) else {
                throw CameraFailure("OBS 中的手机工位场景配置已被修改，请检查该场景集合。")
            }
            if existing.keys.contains(where: { $0.hasPrefix("AuxAudioDevice") || $0.hasPrefix("DesktopAudioDevice") }) {
                throw CameraFailure("OBS 的手机工位场景包含音频设备，请先在 OBS 中检查。")
            }
            guard let managedScene = sources.first(where: { $0["id"] as? String == "scene" && $0["name"] as? String == scene }),
                  let sceneSettings = managedScene["settings"] as? [String: Any],
                  let items = sceneSettings["items"] as? [[String: Any]],
                  items.allSatisfy({ $0["name"] as? String == "手机工位摄像头画面" }) else {
                throw CameraFailure("OBS 的手机工位摄像头场景包含其他来源，请先在 OBS 中检查。")
            }
            collectionData = existing
            var updatedModules = modules
            updatedModules["scripts-tool"] = installedScripts.map {
                ($0["path"] as? String)?.hasSuffix("/obs/camera.lua") == true ? scripts[0] : $0
            }
            collectionData["modules"] = updatedModules
            collectionData["sources"] = sources.compactMap { source -> [String: Any]? in
                if source["name"] as? String == "手机工位摄像头画面" { return nil }
                guard source["id"] as? String == "scene", source["name"] as? String == scene,
                      var settings = source["settings"] as? [String: Any],
                      let items = settings["items"] as? [[String: Any]] else { return source }
                settings["items"] = items.filter { $0["name"] as? String != "手机工位摄像头画面" }
                var updated = source
                updated["settings"] = settings
                return updated
            }
        } else {
            let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file),
                      let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if value["name"] as? String == collection {
                    throw CameraFailure("OBS 中已有同名场景集合，请先重命名它。")
                }
            }
            let sceneSource: [String: Any] = ["name": scene, "id": "scene",
                "settings": ["id_counter": 0, "items": []]]
            collectionData = ["name": collection, "sources": [sceneSource],
                "scene_order": [["name": scene]], "current_scene": scene,
                "current_program_scene": scene, "modules": ["scripts-tool": scripts]]
        }
        collectionData["virtual-camera"] = ["type2": 1, "scene": scene]
        let data = try JSONSerialization.data(withJSONObject: collectionData, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: target, options: .atomic)
    }
}

struct CameraFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor
final class CameraSession: ObservableObject {
    enum State { case idle, starting, running, switching, stopping }

    @Published private(set) var state: State = .idle
    @Published private(set) var notice = ""
    @Published var facing: CameraFacing = .back
    var allowed: () -> Bool = { true }

    private var task: Task<Void, Never>?
    private var process: Process?
    private var retiringCapture = false
    private var log: URL?
    private var lockFD: Int32 = -1
    private var selectedSerial: String?
    private var stoppingReason = ""
    private var token = ""

    private let manager = FileManager.default
    private var directory: URL {
        let root = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appendingPathComponent("PhoneStation/Camera", isDirectory: true)
    }
    private var control: URL { directory.appendingPathComponent("request") }
    private var status: URL { directory.appendingPathComponent("status") }
    private var scenes: URL {
        manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("obs-studio/basic/scenes", isDirectory: true)
    }
    private var bridge: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("phone-station/lib/obs/camera.lua")
    }
    private var obsURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.obsproject.obs-studio")
            ?? (manager.fileExists(atPath: "/Applications/OBS.app") ? URL(fileURLWithPath: "/Applications/OBS.app") : nil)
    }
    var obsInstalled: Bool { obsURL != nil }

    func openOBS() {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.obsproject.obs-studio").first {
            app.activate(from: .current, options: [.activateAllWindows])
        } else if let obsURL {
            NSWorkspace.shared.openApplication(at: obsURL, configuration: NSWorkspace.OpenConfiguration())
        } else if let url = URL(string: "https://obsproject.com/download") {
            NSWorkspace.shared.open(url)
        }
    }

    func start(serial: String) {
        guard state == .idle else { return }
        notice = ""
        state = .starting
        selectedSerial = serial
        token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let currentToken = token
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.startSession(serial: serial, token: currentToken)
            } catch is CancellationError {
                return
            } catch {
                guard self.token == currentToken else { return }
                self.stop(reason: error.localizedDescription)
            }
        }
    }

    func stop(reason: String = "") {
        guard state != .idle && state != .stopping else { return }
        stoppingReason = reason
        task?.cancel()
        task = nil
        if lockFD >= 0 { try? manager.removeItem(at: control) }
        state = .stopping
        if let process, process.isRunning {
            process.terminate()
        } else {
            finishStop()
        }
    }

    func noteSerial(_ serial: String?) {
        guard let selectedSerial, state != .idle, serial != selectedSerial else { return }
        stop(reason: "手机连接已变化，摄像头已停止。")
    }

    private func startSession(serial: String, token: String) async throws {
        guard let obsURL else { throw CameraFailure("请先安装 OBS Studio。") }
        guard let bridge, manager.fileExists(atPath: bridge.path) else {
            throw CameraFailure("摄像头组件缺失，请重新安装手机工位。")
        }
        guard StationRunner.executable("scrcpy") != nil else {
            throw CameraFailure("未找到 scrcpy，请先安装后重试。")
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        lockFD = open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            if lockFD >= 0 { close(lockFD); lockFD = -1 }
            throw CameraFailure("另一项手机摄像头任务正在运行。")
        }
        let runningOBS = try await reusableOBS(script: bridge)
        if !runningOBS {
            try CameraOBS.prepare(directory: scenes, script: bridge, control: control, status: status)
        }
        try? manager.removeItem(at: control)

        var window: UInt32 = 0
        var appliedFacing: CameraFacing?
        var obsLaunched = runningOBS
        var wasRunning = false
        let startDeadline = Date().addingTimeInterval(25)
        var switchDeadline: Date?
        while true {
            try Task.checkCancellation()
            guard self.token == token, allowed() else {
                throw CameraFailure("手机连接已变化，摄像头已停止。")
            }
            let requested = facing
            var holdRunning = false
            if appliedFacing != requested {
                let switching = wasRunning
                if switching {
                    state = .switching
                    if switchDeadline == nil { switchDeadline = Date().addingTimeInterval(30) }
                    try await acknowledgeSwitch(token: token)
                }
                window = try await openCapture(serial: serial, facing: requested, holdToken: switching ? token : nil)
                guard facing == requested else { continue }
                appliedFacing = requested
                holdRunning = switching
                if !obsLaunched {
                    try await launchOBS(obsURL)
                    obsLaunched = true
                }
            }
            let reply = readStatus()
            if reply?.token == token {
                switch reply?.state {
                case "running" where !holdRunning:
                    wasRunning = true
                    state = .running
                    switchDeadline = nil
                case "busy": throw CameraFailure("OBS 虚拟摄像头正在被其他任务使用。")
                case "missing": throw CameraFailure("OBS 场景不完整，请退出 OBS 后重试。")
                case "stopped": throw CameraFailure("OBS 虚拟摄像头已停止。")
                default: break
                }
            } else if wasRunning {
                throw CameraFailure("OBS 摄像头连接已结束。")
            }
            if !wasRunning && Date() > startDeadline {
                throw CameraFailure("OBS 未能启动摄像头，请检查屏幕录制权限和摄像头扩展后重试。")
            }
            if let switchDeadline, Date() > switchDeadline {
                throw CameraFailure("镜头没有切换成功，摄像头已停止。")
            }
            if wasRunning && (reply?.age ?? .infinity) > 4 {
                throw CameraFailure("OBS 摄像头连接已中断。")
            }
            try writeRequest(token: token, window: appliedFacing == facing ? window : 0)
            try await Task.sleep(nanoseconds: 700_000_000)
        }
    }

    /// Returns whether OBS can keep running. A newer camera script replaces an idle Phone Station OBS.
    private func reusableOBS(script: URL) async throws -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.obsproject.obs-studio").first else {
            return false
        }
        guard scriptIsNewer(than: app, script: script), bridgeIsIdle() else {
            if !bridgeIsIdle() {
                throw CameraFailure("OBS 正在运行。请退出 OBS，或切换到手机工位摄像头场景集合后重试。")
            }
            return true
        }
        app.terminate()
        let deadline = Date().addingTimeInterval(8)
        while !app.isTerminated && Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        if !app.isTerminated {
            throw CameraFailure("OBS 正在运行。请退出 OBS，或切换到手机工位摄像头场景集合后重试。")
        }
        return false
    }

    private func scriptIsNewer(than app: NSRunningApplication, script: URL) -> Bool {
        guard let started = app.launchDate,
              let modified = try? manager.attributesOfItem(atPath: script.path)[.modificationDate] as? Date else { return false }
        return modified > started
    }

    private func acknowledgeSwitch(token: String) async throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            try Task.checkCancellation()
            try writeRequest(token: token, window: 0)
            if let reply = readStatus(), reply.token == token, reply.state == "switching" { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw CameraFailure("OBS 未能切换镜头，请退出 OBS 后重新启动摄像头。")
    }

    private func openCapture(serial: String, facing: CameraFacing, holdToken: String?) async throws -> UInt32 {
        try await retireCapture()
        let output = manager.temporaryDirectory.appendingPathComponent("phone-camera-\(UUID().uuidString).log")
        let previous = log
        log = output
        let launched = try StationRunner.startScript("camera.sh", [serial, facing.rawValue, String(getpid())], log: output) { [weak self] finished in
            Task { @MainActor in self?.processEnded(finished) }
        }
        process = launched
        if let previous, previous != output { try? manager.removeItem(at: previous) }
        return try await waitForWindow(process: launched, holdToken: holdToken)
    }

    private func retireCapture() async throws {
        guard let running = process else { return }
        if !running.isRunning {
            if process === running { process = nil }
            return
        }
        retiringCapture = true
        running.terminate()
        let deadline = Date().addingTimeInterval(8)
        while process === running && Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if process === running, running.isRunning {
            kill(running.processIdentifier, SIGKILL)
            let killDeadline = Date().addingTimeInterval(2)
            while process === running && Date() < killDeadline {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        if process === running { process = nil }
        retiringCapture = false
    }

    private func waitForWindow(process: Process, holdToken: String?) async throws -> UInt32 {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            try Task.checkCancellation()
            guard process.isRunning else { throw CameraFailure("手机摄像头未能启动，请检查连接。") }
            if let holdToken { try writeRequest(token: holdToken, window: 0) }
            if let log, let text = try? String(contentsOf: log, encoding: .utf8),
               let line = text.split(separator: "\n").last(where: { $0.hasPrefix("PHONE_CAMERA_PID=") }),
               let pid = Int32(line.dropFirst("PHONE_CAMERA_PID=".count)),
               let window = Self.windowID(for: pid) { return window }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw CameraFailure("手机摄像头没有出画，请检查无线调试连接。")
    }

    private static func windowID(for pid: pid_t) -> UInt32? {
        guard let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  ((bounds["Width"] as? NSNumber)?.doubleValue ?? 0) >= 40,
                  ((bounds["Height"] as? NSNumber)?.doubleValue ?? 0) >= 40,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            return number
        }
        return nil
    }

    private func launchOBS(_ url: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = ["--collection", CameraOBS.collection]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    private func writeRequest(token: String, window: UInt32) throws {
        let deadline = Int(Date().timeIntervalSince1970) + 10
        try Data("\(token) \(window) \(deadline)\n".utf8).write(to: control, options: .atomic)
    }

    private func readStatus() -> (token: String, state: String, age: TimeInterval)? {
        guard let text = try? String(contentsOf: status, encoding: .utf8) else { return nil }
        let parts = text.split(whereSeparator: \.isWhitespace)
        guard parts.count == 3, let timestamp = TimeInterval(parts[2]) else { return nil }
        return (String(parts[0]), String(parts[1]), max(0, Date().timeIntervalSince1970 - timestamp))
    }

    private func bridgeIsIdle() -> Bool {
        guard let reply = readStatus() else { return false }
        return reply.token == "-" && reply.state == "idle" && reply.age < 3
    }

    private func processEnded(_ finished: Process) {
        guard process === finished else { return }
        process = nil
        if retiringCapture && state != .stopping { return }
        if state != .stopping {
            stoppingReason = StationText.reason(StationRunner.logText(log), fallback: "手机摄像头已停止。")
            log = nil
            stop(reason: stoppingReason)
        } else {
            finishStop()
        }
    }

    private func finishStop() {
        if let log { _ = StationRunner.logText(log); self.log = nil }
        if lockFD >= 0 { flock(lockFD, LOCK_UN); close(lockFD); lockFD = -1 }
        selectedSerial = nil
        state = .idle
        notice = stoppingReason
        stoppingReason = ""
    }
}
