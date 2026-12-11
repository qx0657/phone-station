import Foundation

enum NativeScreenError: LocalizedError {
    case unavailable
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "本地原生画面桥不可用。"
        case .failed(let message):
            return message.isEmpty ? "本地画面桥未能启动。" : message
        }
    }
}

enum NativeScreen {
    private static func resources() -> (binary: URL, server: URL)? {
        guard let root = Bundle.main.resourceURL else { return nil }
        let lib = root.appendingPathComponent("phone-station/lib")
        let binary = lib.appendingPathComponent("station")
        let server = lib.appendingPathComponent("scrcpy-server-4.1")
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              FileManager.default.isReadableFile(atPath: server.path) else { return nil }
        return (binary, server)
    }

    static func canRunLocal(serial: String?) -> Bool {
        guard let serial, !serial.isEmpty else { return false }
        return resources() != nil
    }

    static func start(serial: String) async throws -> (UInt16, @Sendable () -> Void) {
        guard !serial.isEmpty, let (binary, server) = resources() else {
            throw NativeScreenError.unavailable
        }
        return try await Task.detached(priority: .userInitiated) {
            try launch(binary: binary, server: server, serial: serial)
        }.value
    }

    private static func launch(binary: URL, server: URL, serial: String) throws -> (UInt16, @Sendable () -> Void) {
        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.executableURL = binary
        process.arguments = ["screen", "-serial", serial, "-server", server.path]
        process.environment = StationRunner.environment
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw NativeScreenError.failed(error.localizedDescription)
        }

        let stopOnce = StopOnce(process: process)
        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + .seconds(12))
        watchdog.setEventHandler { stopOnce.stop() }
        watchdog.resume()

        let outHandle = outPipe.fileHandleForReading
        var lineBytes = Data()
        while lineBytes.count < 256 {
            let chunk = (try? outHandle.read(upToCount: 1)) ?? nil
            guard let chunk, !chunk.isEmpty else { break }
            if chunk[0] == 0x0A { break }
            if chunk[0] != 0x0D { lineBytes.append(chunk) }
        }
        watchdog.cancel()

        let line = String(data: lineBytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = line.split(separator: ":")
        guard parts.count == 2, parts[0] == "127.0.0.1", let port = UInt16(parts[1]), port > 0 else {
            stopOnce.stop()
            let errData = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw NativeScreenError.failed(StationText.reason(errText, fallback: "本地画面桥未能连接到手机。"))
        }

        // Drain stdout/stderr so pipes never block the long-running bridge process.
        DispatchQueue.global(qos: .background).async {
            while let data = try? outHandle.read(upToCount: 4096), !data.isEmpty {}
        }
        let errHandle = errPipe.fileHandleForReading
        DispatchQueue.global(qos: .background).async {
            while let data = try? errHandle.read(upToCount: 4096), !data.isEmpty {}
        }

        return (port, { stopOnce.stop() })
    }
}

private final class StopOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private let process: Process

    init(process: Process) {
        self.process = process
    }

    func stop() {
        lock.lock()
        let shouldStop = !stopped
        stopped = true
        lock.unlock()
        guard shouldStop else { return }
        if process.isRunning {
            process.terminate()
        }
    }
}
