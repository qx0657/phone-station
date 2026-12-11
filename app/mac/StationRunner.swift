import Foundation

struct CommandResult {
    let code: Int32
    let output: String
    let timedOut: Bool

    var succeeded: Bool { code == 0 && !timedOut }
}

enum StationRunner {
    static var environment: [String: String] {
        var values = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = [
            "\(home)/Library/Android/sdk/platform-tools",
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
        ]
        values["PATH"] = (extra + [values["PATH"] ?? ""]).joined(separator: ":")
        // Read when this process starts adb. An empty value does not disable either one.
        // adb 37 aborts in its mDNS thread on an instance name that contains a space, such as "name (2)".
        if (values["ADB_MDNS"] ?? "").isEmpty {
            values["ADB_MDNS"] = "0"
        }
        if (values["ADB_MDNS_AUTO_CONNECT"] ?? "").isEmpty {
            values["ADB_MDNS_AUTO_CONNECT"] = "0"
        }
        return values
    }

    static func executable(_ name: String) -> URL? {
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(directory)).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    static func script(_ name: String) -> URL {
        Bundle.main.resourceURL!
            .appendingPathComponent("phone-station/scripts")
            .appendingPathComponent(name)
    }

    static func capture(_ executable: URL, _ arguments: [String], timeout: Int = 15,
                        timeoutMs: Int? = nil, terminateGraceMs: Int = 2000,
                        input: Data? = nil) -> CommandResult {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            return CommandResult(code: -1, output: "无法创建任务目录。", timedOut: false)
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("output")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        guard let writer = try? FileHandle(forWritingTo: log) else {
            return CommandResult(code: -1, output: "无法创建任务日志。", timedOut: false)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = writer
        process.standardError = writer
        // Keep credential input in memory. Nonblocking writes share the command
        // deadline, so a child refusing stdin cannot stall before the timeout.
        let inputPipe = input.map { _ in Pipe() }
        if let inputPipe {
            let fd = inputPipe.fileHandleForWriting.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
                  fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else {
                try? writer.close()
                return CommandResult(code: -1, output: "无法准备任务输入。", timedOut: false)
            }
        }
        defer { try? inputPipe?.fileHandleForReading.close(); try? inputPipe?.fileHandleForWriting.close() }
        process.standardInput = inputPipe?.fileHandleForReading ?? FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            try? writer.close()
            try? FileManager.default.removeItem(at: log)
            return CommandResult(code: -1, output: error.localizedDescription, timedOut: false)
        }
        UsageCounters.noteProcess(executable: executable, arguments: arguments)
        // macOS Foundation gives a launched Process its own group. Verify this
        // before sending a group signal; never signal the app's own group.
        let pid = process.processIdentifier
        let isolatedGroup = getpgid(pid) == pid && pid != getpgrp()
        let deadline = DispatchTime.now() + .milliseconds(timeoutMs ?? timeout * 1000)
        if let input, let inputPipe {
            try? inputPipe.fileHandleForReading.close()
            let fd = inputPipe.fileHandleForWriting.fileDescriptor
            input.withUnsafeBytes { buffer in
                var sent = 0
                while sent < buffer.count && process.isRunning && DispatchTime.now() < deadline {
                    let count = write(fd, buffer.baseAddress!.advanced(by: sent), min(65536, buffer.count - sent))
                    if count > 0 { sent += count }
                    else if count < 0 && errno == EINTR { continue }
                    else if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { usleep(10_000) }
                    else { break }
                }
            }
            try? inputPipe.fileHandleForWriting.close()
        }
        let timedOut = finished.wait(timeout: deadline) == .timedOut
        if timedOut {
            terminate(process, pid: pid, isolatedGroup: isolatedGroup, finished: finished, graceMs: terminateGraceMs)
        }
        try? writer.close()
        let output = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: log)
        return CommandResult(code: timedOut ? -1 : process.terminationStatus,
                             output: output.trimmingCharacters(in: .whitespacesAndNewlines),
                             timedOut: timedOut)
    }

    /// Reads combined stdout/stderr incrementally and returns as soon as `stopWhen`
    /// accepts the accumulated output. When returning early, the child finishes on its
    /// own in the background and is terminated only if it exceeds the cleanup deadline.
    static func captureUntil(
        _ executable: URL,
        _ arguments: [String],
        timeout: Int = 15,
        timeoutMs: Int? = nil,
        cleanupGraceMs: Int? = nil,
        terminateGraceMs: Int = 2000,
        maxBytes: Int = 65_536,
        stopWhen: (String) -> Bool
    ) -> CommandResult {
        let outputPipe = Pipe()
        let readHandle = outputPipe.fileHandleForReading
        let writeHandle = outputPipe.fileHandleForWriting
        let readFD = readHandle.fileDescriptor
        let flags = fcntl(readFD, F_GETFL)
        guard flags >= 0, fcntl(readFD, F_SETFL, flags | O_NONBLOCK) == 0 else {
            try? readHandle.close()
            try? writeHandle.close()
            return CommandResult(code: -1, output: "无法准备任务输出。", timedOut: false)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            try? readHandle.close()
            try? writeHandle.close()
            return CommandResult(code: -1, output: error.localizedDescription, timedOut: false)
        }
        UsageCounters.noteProcess(executable: executable, arguments: arguments)
        try? writeHandle.close()
        let pid = process.processIdentifier
        let isolatedGroup = getpgid(pid) == pid && pid != getpgrp()
        let effectiveTimeoutMs = timeoutMs ?? timeout * 1000
        let deadline = DispatchTime.now() + .milliseconds(effectiveTimeoutMs)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var matched = false
        var eof = false
        while !matched && !eof {
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline.uptimeNanoseconds { break }
            let remainingMs = Int32(min(Int64(Int32.max), Int64((deadline.uptimeNanoseconds - now + 999_999) / 1_000_000)))
            var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, remainingMs)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            while !matched && !eof {
                let count = Darwin.read(readFD, &buffer, buffer.count)
                if count > 0 {
                    if data.count < maxBytes {
                        data.append(contentsOf: buffer.prefix(min(count, maxBytes - data.count)))
                    }
                    if stopWhen(String(decoding: data, as: UTF8.self)) {
                        matched = true
                    }
                } else if count == 0 {
                    eof = true
                } else if errno == EINTR {
                    continue
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                } else {
                    eof = true
                }
            }
        }
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if matched {
            let graceMs = cleanupGraceMs ?? max(1000, min(effectiveTimeoutMs, 2000))
            let cleanupDeadline = max(deadline, DispatchTime.now() + .milliseconds(graceMs))
            DispatchQueue.global(qos: .utility).async {
                var discard = [UInt8](repeating: 0, count: 4096)
                var closed = false
                while !closed {
                    let now = DispatchTime.now().uptimeNanoseconds
                    if now >= cleanupDeadline.uptimeNanoseconds { break }
                    let remainingMs = Int32(min(Int64(Int32.max), Int64((cleanupDeadline.uptimeNanoseconds - now + 999_999) / 1_000_000)))
                    var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
                    let ready = poll(&pfd, 1, remainingMs)
                    if ready < 0 {
                        if errno == EINTR { continue }
                        break
                    }
                    if ready == 0 { break }
                    while true {
                        let count = Darwin.read(readFD, &discard, discard.count)
                        if count > 0 { continue }
                        if count == 0 { closed = true; break }
                        if errno == EINTR { continue }
                        if errno == EAGAIN || errno == EWOULDBLOCK { break }
                        closed = true
                        break
                    }
                }
                if finished.wait(timeout: cleanupDeadline) == .timedOut {
                    Self.terminate(process, pid: pid, isolatedGroup: isolatedGroup, finished: finished, graceMs: terminateGraceMs)
                }
                try? readHandle.close()
            }
            return CommandResult(code: 0, output: output, timedOut: false)
        }
        if eof {
            try? readHandle.close()
            let timedOut = finished.wait(timeout: deadline) == .timedOut
            if timedOut {
                terminate(process, pid: pid, isolatedGroup: isolatedGroup, finished: finished, graceMs: terminateGraceMs)
            }
            return CommandResult(code: timedOut ? -1 : process.terminationStatus, output: output, timedOut: timedOut)
        }
        terminate(process, pid: pid, isolatedGroup: isolatedGroup, finished: finished, graceMs: terminateGraceMs)
        try? readHandle.close()
        return CommandResult(code: -1, output: output, timedOut: true)
    }

    private static func terminate(_ process: Process, pid: Int32, isolatedGroup: Bool, finished: DispatchSemaphore, graceMs: Int = 2000) {
        if isolatedGroup {
            kill(-pid, SIGTERM)
            let grace = DispatchTime.now() + .milliseconds(graceMs)
            _ = finished.wait(timeout: grace)
            // The shell may exit before a TERM-resistant child. Continue
            // checking the group even after the leader has been reaped.
            while kill(-pid, 0) == 0 && DispatchTime.now() < grace { usleep(20_000) }
            if kill(-pid, 0) == 0 { kill(-pid, SIGKILL) }
        } else {
            process.terminate()
            if finished.wait(timeout: .now() + .milliseconds(graceMs)) == .timedOut { kill(pid, SIGKILL) }
        }
        if process.isRunning {
            _ = finished.wait(timeout: .now() + .seconds(2))
        }
    }

    static func scriptResult(_ name: String, _ arguments: [String] = [], timeout: Int = 30,
                             input: Data? = nil) -> CommandResult {
        capture(URL(fileURLWithPath: "/bin/zsh"), [script(name).path] + arguments, timeout: timeout, input: input)
    }

    static func startScript(_ name: String, _ arguments: [String], log: URL,
                            onExit: @escaping (Process) -> Void) throws -> Process {
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let writer = try FileHandle(forWritingTo: log)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [script(name).path] + arguments
        process.environment = environment
        process.standardOutput = writer
        process.standardError = writer
        process.terminationHandler = onExit
        do {
            try process.run()
            UsageCounters.noteProcess(executable: process.executableURL ?? URL(fileURLWithPath: "/bin/zsh"),
                                      arguments: process.arguments ?? [])
            try? writer.close()
            return process
        } catch {
            try? writer.close()
            throw error
        }
    }

    static func logText(_ url: URL?) -> String {
        guard let url else { return "" }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: url)
        return String(text.suffix(1800)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum StationText {
    static func reason(_ output: String, fallback: String) -> String {
        let lines = output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let relevant = lines.last { line in
            let normalized = line.lowercased()
            return normalized.contains("error") || normalized.contains("失败") || normalized.contains("找不到") ||
                normalized.contains("没有") || normalized.contains("无法") || normalized.contains("refused") ||
                normalized.contains("permission") || normalized.contains("no route")
        }
        if let relevant {
            return String(relevant.prefix(220))
        }
        let meaningful = lines.last { line in
            let upper = line.uppercased()
            return !upper.hasPrefix("INFO:") && !upper.hasPrefix("DEBUG:") && !upper.hasPrefix("VERBOSE:")
        }
        return String((meaningful ?? fallback).prefix(220))
    }
}
