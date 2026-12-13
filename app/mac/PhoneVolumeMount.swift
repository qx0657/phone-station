import Combine
import Darwin
import Foundation

enum VolumeFailure: Error, LocalizedError {
    case offline
    case missing
    var errorDescription: String? {
        switch self {
        case .offline: return "手机未连接"
        case .missing: return "没有这个文件"
        }
    }
}

/// A phone route copied off the main actor. Volume requests read this and do not wait for the UI thread.
struct VolumeChannel: Sendable {
    var endpoint: String
    var token: String
    var device: String?
}

/// The Finder volume and the file page use the same list, read, write, move and delete calls.
final class StationPhoneStore: PhoneVolumeStore {
    private let channelLock = NSLock()
    private var channel: VolumeChannel?
    private let cacheLock = NSLock()
    private var listed: [String: [PhoneVolumeEntry]] = [:]
    private var items: [String: PhoneVolumeEntry] = [:]
    private let chunk = 32 * 1024

    func adopt(_ route: WorkstationReadRoute?) {
        channelLock.lock()
        if let route, route.available {
            channel = VolumeChannel(endpoint: route.endpoint, token: route.token, device: route.device)
        } else {
            channel = nil
        }
        channelLock.unlock()
    }

    func children(of phonePath: String) async throws -> [PhoneVolumeEntry] {
        if let cached = loadCached(phonePath) {
            remember(phonePath, cached)
            return cached
        }
        let channel = try channelNow()
        let endpoint = AdbDeviceStream.Endpoint.configured(ProcessInfo.processInfo.environment)
        do {
            let entries = try await PhoneDirectory.list(folder: phonePath, serial: channel.device, endpoint: endpoint) { offset in
                try await self.rpc(channel, "files_list", [
                    "path": phonePath, "offset": offset, "limit": FileShare.browserPage
                ], timeout: PhoneVolumeTiming.rpc)
            }
            let mapped = entries.compactMap { entry -> PhoneVolumeEntry? in
                if FinderJunk.ignored(entry.name) || entry.name == "." || entry.name == ".." { return nil }
                return PhoneVolumeEntry(name: entry.name, directory: entry.directory, size: entry.size, modified: entry.modified)
            }
            remember(phonePath, mapped)
            storeCached(phonePath, mapped)
            return mapped
        } catch {
            if let cached = loadCached(phonePath) {
                remember(phonePath, cached)
                return cached
            }
            throw error
        }
    }

    func info(at phonePath: String) async throws -> PhoneVolumeEntry? {
        if phonePath == FileShare.phoneHome {
            return PhoneVolumeEntry(name: "手机存储", directory: true, size: 0, modified: 0)
        }
        if let cached = remembered(phonePath) { return cached }
        let parent = (phonePath as NSString).deletingLastPathComponent
        let name = (phonePath as NSString).lastPathComponent
        if parent != phonePath, let rows = rememberedList(parent) ?? loadCached(parent) {
            guard let found = rows.first(where: { $0.name == name }) else { return nil }
            rememberItem(phonePath, found)
            return found
        }
        let channel = try channelNow()
        do {
            let reply = try await rpc(channel, "files_stat", ["path": phonePath], timeout: PhoneVolumeTiming.rpc)
            guard reply["path"] as? String == phonePath, let type = reply["type"] as? String else { return nil }
            let size = (reply["size"] as? NSNumber)?.int64Value ?? 0
            let modified = (reply["mtime"] as? NSNumber)?.int64Value ?? 0
            let found = PhoneVolumeEntry(name: name, directory: type == "directory", size: size, modified: modified)
            rememberItem(phonePath, found)
            return found
        } catch {
            if error.localizedDescription.contains("没有这个文件") { return nil }
            throw error
        }
    }

    func read(at phonePath: String, offset: Int64, length: Int) async throws -> Data {
        let channel = try channelNow()
        let count = min(max(length, 1), 65536)
        let reply = try await rpc(channel, "files_read", [
            "action": "bytes", "path": phonePath, "offset": NSNumber(value: offset), "length": count
        ], timeout: PhoneVolumeTiming.rpc)
        guard let hex = reply["hex"] as? String, let data = PhoneBytes.decode(hex) else {
            throw ClipboardRPC.Failure(message: "手机返回的数据不完整")
        }
        return data
    }

    func write(at phonePath: String, data: Data) async throws {
        let channel = try channelNow()
        var version: String?
        if let reply = try? await rpc(channel, "files_stat", ["path": phonePath], timeout: PhoneVolumeTiming.rpc),
           reply["targetVersion"] as? String != nil, reply["type"] as? String == "file" {
            version = reply["targetVersion"] as? String
        }
        if data.isEmpty {
            _ = try await writeChunk(channel, phonePath, Data(), action: "bytes", version: version)
            invalidate(around: phonePath)
            return
        }
        var offset = 0
        var action = "bytes"
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            version = try await writeChunk(channel, phonePath, data.subdata(in: offset..<end), action: action, version: version)
            action = "append-bytes"
            offset = end
        }
        invalidate(around: phonePath)
    }

    func remove(at phonePath: String) async throws {
        let channel = try channelNow()
        let reply: [String: Any]
        do {
            reply = try await rpc(channel, "files_stat", ["path": phonePath], timeout: PhoneVolumeTiming.rpc)
        } catch {
            if error.localizedDescription.contains("没有这个文件") { return }
            throw error
        }
        guard reply["path"] as? String == phonePath, let version = reply["targetVersion"] as? String, !version.isEmpty else {
            throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。")
        }
        _ = try await rpc(channel, "trash_put", ["path": phonePath, "targetVersion": version], timeout: PhoneVolumeTiming.rpc)
        invalidate(around: phonePath)
    }

    func move(from: String, to: String) async throws {
        let channel = try channelNow()
        let reply = try await rpc(channel, "files_stat", ["path": from], timeout: PhoneVolumeTiming.rpc)
        guard reply["path"] as? String == from, let version = reply["targetVersion"] as? String, !version.isEmpty else {
            throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。")
        }
        _ = try await rpc(channel, "files_manage", [
            "action": "move", "path": from, "to": to, "targetVersion": version
        ], timeout: PhoneVolumeTiming.rpc)
        invalidate(around: from)
        invalidate(around: to)
    }

    func mkdir(at phonePath: String) async throws {
        let channel = try channelNow()
        _ = try await rpc(channel, "files_manage", ["action": "mkdir", "path": phonePath], timeout: PhoneVolumeTiming.rpc)
        invalidate(around: phonePath)
    }

    /// The file page already saved this folder. A hit is the whole answer, so Finder does not stat each child.
    private func loadCached(_ phonePath: String) -> [PhoneVolumeEntry]? {
        for device in cacheKeys() {
            guard let rows = FolderCache.load(directory: FolderCache.supportDirectory, device: device, path: phonePath) else { continue }
            return rows.compactMap { row in
                if FinderJunk.ignored(row.name) || row.name == "." || row.name == ".." { return nil }
                return PhoneVolumeEntry(name: row.name, directory: row.directory, size: row.size, modified: row.modified)
            }
        }
        return nil
    }

    private func storeCached(_ phonePath: String, _ entries: [PhoneVolumeEntry]) {
        guard let device = cacheKeys().first else { return }
        let rows = entries.map { FolderSnapshot(name: $0.name, directory: $0.directory, size: $0.size, modified: $0.modified) }
        try? FolderCache.save(directory: FolderCache.supportDirectory, device: device, path: phonePath, rows: rows)
        FolderCache.rememberDevice(device)
    }

    /// The file page may have keyed this list by serial or by the gateway endpoint. Try both.
    private func cacheKeys() -> [String] {
        channelLock.lock()
        let device = channel?.device
        let endpoint = channel?.endpoint ?? ""
        channelLock.unlock()
        var keys: [String] = []
        func add(_ key: String) {
            if !key.isEmpty && !keys.contains(key) { keys.append(key) }
        }
        add(FolderCache.resolvedDevice(device: device, endpoint: endpoint))
        add(FolderCache.deviceKey(device: nil, endpoint: endpoint))
        if let saved = UserDefaults.standard.string(forKey: FolderCache.deviceDefaultsKey) { add(saved) }
        return keys
    }

    private func remember(_ folder: String, _ entries: [PhoneVolumeEntry]) {
        cacheLock.lock()
        listed[folder] = entries
        let prefix = folder + "/"
        let live = Set(entries.map { prefix + $0.name })
        for key in Array(items.keys) where key.hasPrefix(prefix) && !key.dropFirst(prefix.count).contains("/") && !live.contains(key) {
            items.removeValue(forKey: key)
        }
        for entry in entries {
            items[prefix + entry.name] = entry
        }
        cacheLock.unlock()
    }

    private func rememberItem(_ phonePath: String, _ entry: PhoneVolumeEntry) {
        cacheLock.lock()
        items[phonePath] = entry
        cacheLock.unlock()
    }

    private func remembered(_ phonePath: String) -> PhoneVolumeEntry? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return items[phonePath]
    }

    private func rememberedList(_ folder: String) -> [PhoneVolumeEntry]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return listed[folder]
    }

    private func invalidate(around phonePath: String) {
        let parent = (phonePath as NSString).deletingLastPathComponent
        if parent != phonePath { dropCache(parent) }
        dropCache(phonePath)
    }

    private func dropCache(_ folder: String) {
        for device in cacheKeys() {
            let file = FolderCache.fileURL(directory: FolderCache.supportDirectory, device: device, path: folder)
            try? FileManager.default.removeItem(at: file)
        }
        cacheLock.lock()
        listed.removeValue(forKey: folder)
        let prefix = folder + "/"
        for key in Array(items.keys) where key == folder || key.hasPrefix(prefix) {
            items.removeValue(forKey: key)
        }
        cacheLock.unlock()
    }

    private func channelNow() throws -> VolumeChannel {
        channelLock.lock()
        defer { channelLock.unlock() }
        guard let channel else { throw VolumeFailure.offline }
        return channel
    }

    /// Direct phone call. No main-actor hop, so a Finder callback cannot wait on the UI thread.
    private func rpc(_ channel: VolumeChannel, _ name: String, _ arguments: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        let data = try await ClipboardRPC.callDetached(endpoint: channel.endpoint, token: channel.token, name: name,
                                                        arguments: arguments, timeout: timeout)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClipboardRPC.Failure(message: "手机返回的数据不完整")
        }
        return object
    }

    private func writeChunk(_ channel: VolumeChannel, _ path: String, _ data: Data, action: String, version: String?) async throws -> String? {
        var args: [String: Any] = ["action": action, "path": path, "hex": PhoneBytes.hex(data)]
        if action == "append-bytes" {
            guard let version else { throw ClipboardRPC.Failure(message: "文件已变化，请刷新后再试。") }
            args["targetVersion"] = version
        } else if let version {
            args["targetVersion"] = version
        }
        let reply = try await rpc(channel, "files_write", args, timeout: PhoneVolumeTiming.rpc)
        return reply["targetVersion"] as? String ?? version
    }
}

/// Loopback WebDAV on 127.0.0.1. The file page keeps working when this volume is absent.
@MainActor
final class PhoneVolumeController: ObservableObject {
    @Published private(set) var root: URL?
    private let store = StationPhoneStore()
    private let mounts = DispatchQueue(label: "com.qx0657.phonestation.finder-mounts")
    private var server: PhoneVolumeServer?
    private var mountedName: String?
    private var failedName: String?
    private var generation = 0
    private var watch = Set<AnyCancellable>()
    private weak var station: Station?
    private let blocked = ["手机未连接", "正在连接手机…", "手机工位已暂停"]

    func attach(_ station: Station) {
        self.station = station
        store.adopt(station.workstationReadRoute)
        station.mcp.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.sync() }
        }.store(in: &watch)
        station.link.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.sync() }
        }.store(in: &watch)
        sync()
    }

    func retry() {
        failedName = nil
        sync()
    }

    func prepareToQuit(_ completion: @escaping () -> Void) {
        watch.removeAll()
        station = nil
        stop()
        mounts.async { DispatchQueue.main.async(execute: completion) }
    }

    private func stop() {
        generation += 1
        store.adopt(nil)
        let server = self.server
        let name = mountedName
        self.server = nil
        self.root = nil
        self.mountedName = nil
        guard let server, let name else { return }
        // Unmount runs in another process. This process only answers HTTP, and only for a few seconds.
        mounts.async {
            PhoneVolumeMount.unmount(PhoneVolumeMount.node(named: name))
            server.stop()
        }
    }

    private func sync() {
        guard let station else { return }
        switch station.workstationConnection.phase {
        case .offline, .paused:
            if server != nil || root != nil { stop() }
            return
        case .checking:
            // A status refresh says 「正在连接」without dropping the phone. Keep the volume.
            return
        case .online:
            break
        }
        store.adopt(station.workstationReadRoute)
        let raw = station.workstationDeviceName
        if blocked.contains(raw) { return }
        // The headline falls back to 「已配对手机」between model reads. Don't remount onto a dead port.
        let name = raw == "已配对手机" && mountedName != nil && mountedName != "已配对手机" ? mountedName! : raw
        if mountedName == name, server != nil { return }
        if failedName == name { return }
        start(name)
    }

    private func start(_ name: String) {
        let route = station?.workstationReadRoute
        stop()
        store.adopt(route)
        let token = generation
        mountedName = name
        do {
            let started = try PhoneVolumeServer(store: store)
            server = started
            let port = started.port
            mounts.async { [weak self] in
                let mounted = PhoneVolumeMount.mount(name: name, port: port)
                if mounted == nil { started.stop() }
                DispatchQueue.main.async { [weak self] in
                    // stop() queued this mount's cleanup before scheduling its replacement.
                    guard let self, token == self.generation else { return }
                    if let mounted {
                        self.root = mounted
                        self.failedName = nil
                    } else {
                        if self.server === started { self.server = nil }
                        self.failedName = name
                    }
                }
            }
        } catch {
            failedName = name
        }
    }
}

enum PhoneVolumeMount {
    static func node(named name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Phone Station/Volumes", isDirectory: true)
            .appendingPathComponent(safe, isDirectory: true)
    }

    static func mount(name: String, port: UInt16) -> URL? {
        let node = node(named: name)
        // A mount already at this path is left alone. Listing or unmounting it can faccessat this process's own volume.
        if volumeMounted(node) { return nil }
        do { try FileManager.default.createDirectory(at: node, withIntermediateDirectories: true) } catch { return nil }
        if volumeMounted(node) { return nil }
        let ok = run("/sbin/mount_webdav", ["-S", "-v", name, "http://127.0.0.1:\(port)/", node.path], timeout: 3)
        return ok ? node : nil
    }

    static func unmount(_ node: URL) {
        _ = run("/sbin/umount", [node.path], timeout: 3)
    }

    /// Mount table only. MNT_NOWAIT does not stat the volume.
    static func volumeMounted(_ node: URL) -> Bool {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return false }
        let target = node.path
        for index in 0..<Int(count) where mountPoint(buffer[index]) == target { return true }
        return false
    }

    private static func mountPoint(_ fs: statfs) -> String {
        var copy = fs
        let size = MemoryLayout.size(ofValue: copy.f_mntonname)
        return withUnsafePointer(to: &copy.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: size) { String(cString: $0) }
        }
    }

    private static func run(_ launch: String, _ args: [String], timeout: TimeInterval) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return false }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
    }
}

