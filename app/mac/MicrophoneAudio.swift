import CoreAudio
import Foundation
import OSLog

@MainActor
protocol MicrophoneAudioBridge: AnyObject {
    var state: MicrophoneAudio.State { get }
    var onChange: (MicrophoneAudio.State) -> Void { get set }
    func start()
    func stop()
    func refresh()
}

protocol MicrophoneCaptureHandle: AnyObject, Sendable {
    func start()
    func stop(synchronous: Bool)
}

@MainActor
final class MicrophoneAudio: MicrophoneAudioBridge {
    enum State: Equatable {
        case missing
        case incompatible
        case ready(AudioObjectID, reading: Bool)
    }

    static let requiredDriverVersion: Int32 = 2
    private nonisolated static let uid = "com.qx0657.phonestation.microphone"
    private nonisolated static let pcmProperty: AudioObjectPropertySelector = 0x70736d31 // 'psm1'
    private static let readersProperty: AudioObjectPropertySelector = 0x70736d72 // 'psmr'
    private static let versionProperty: AudioObjectPropertySelector = 0x70736d76 // 'psmv'
    private static let logger = Logger(subsystem: "com.qx0657.phonestation", category: "microphone")
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var hardwareListener: AudioObjectPropertyListenerBlock?
    private var readerListener: AudioObjectPropertyListenerBlock?
    private(set) var state: State = .missing
    var onChange: (State) -> Void = { _ in }

    func start() {
        guard hardwareListener == nil else { return }
        var devices = Self.address(kAudioHardwarePropertyDevices)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(system, &devices, .main, listener) == noErr {
            hardwareListener = listener
        }
        refresh()
    }

    func stop() {
        if let hardwareListener {
            var devices = Self.address(kAudioHardwarePropertyDevices)
            AudioObjectRemovePropertyListenerBlock(system, &devices, .main, hardwareListener)
            self.hardwareListener = nil
        }
        removeReaderListener()
        device = AudioObjectID(kAudioObjectUnknown)
    }

    func refresh() {
        var uid = Self.uid as CFString
        var translate = Self.address(kAudioHardwarePropertyTranslateUIDToDevice)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let result = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(system, &translate, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        if result != noErr { id = AudioObjectID(kAudioObjectUnknown) }
        if id != device {
            removeReaderListener()
            device = id
        }
        guard device != kAudioObjectUnknown else { publish(.missing); return }
        var pcm = Self.address(Self.pcmProperty)
        var readers = Self.address(Self.readersProperty)
        var versionAddr = Self.address(Self.versionProperty)
        guard AudioObjectHasProperty(device, &pcm),
              AudioObjectHasProperty(device, &readers),
              AudioObjectHasProperty(device, &versionAddr) else {
            publish(.incompatible)
            return
        }
        var versionNumber: Unmanaged<CFNumber>?
        size = UInt32(MemoryLayout.size(ofValue: versionNumber))
        var versionValue: Int32 = 0
        guard AudioObjectGetPropertyData(device, &versionAddr, 0, nil, &size, &versionNumber) == noErr,
              let versionNumber,
              CFNumberGetValue(versionNumber.takeRetainedValue(), .sInt32Type, &versionValue),
              versionValue >= Self.requiredDriverVersion else {
            Self.logger.notice("Microphone driver protocol version \(versionValue) is older than \(Self.requiredDriverVersion)")
            publish(.incompatible)
            return
        }
        if readerListener == nil {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
            guard AudioObjectAddPropertyListenerBlock(device, &readers, .main, listener) == noErr else {
                publish(.incompatible)
                return
            }
            readerListener = listener
        }
        var value: Unmanaged<CFBoolean>?
        size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &readers, 0, nil, &size, &value) == noErr, let value else {
            publish(.incompatible)
            return
        }
        publish(.ready(device, reading: CFBooleanGetValue(value.takeRetainedValue())))
    }

    private func removeReaderListener() {
        if let readerListener {
            var readers = Self.address(Self.readersProperty)
            AudioObjectRemovePropertyListenerBlock(device, &readers, .main, readerListener)
            self.readerListener = nil
        }
    }

    private func publish(_ next: State) {
        guard next != state else { return }
        state = next
        onChange(next)
    }

    nonisolated static func virtualDevice() -> AudioObjectID {
        var name = Self.uid as CFString
        var translate = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let result = withUnsafePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &translate, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return result == noErr ? id : AudioObjectID(kAudioObjectUnknown)
    }

    nonisolated static func write(_ bytes: Data, to id: AudioObjectID) -> Bool {
        var property = address(pcmProperty)
        var value = bytes as CFData
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<CFData>.size), $0) == noErr
        }
    }

    private nonisolated static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}

/// Serialized with stream replacement so a late read from an old adb connection
/// cannot write sound into a newer microphone session.
final class MicrophoneCapture: MicrophoneCaptureHandle, @unchecked Sendable {
    enum Event: Equatable, Sendable {
        case identified(String)
        case receiving
        case failed(MicrophoneIssue)
        case needsPrepare(String?)
        case stopped
    }

    private enum LaunchSpec {
        case prepared(target: MicrophonePhone.Target, agentPath: String)
        case fast(target: MicrophonePhone.FastTarget, pinnedPhone: String?)

        var adb: URL {
            switch self {
            case let .prepared(target, _): return target.adb
            case let .fast(target, _): return target.adb
            }
        }

        var shell: [String] {
            switch self {
            case let .prepared(target, _): return target.shell
            case let .fast(target, _): return target.shell
            }
        }

        func command(session: String, mode: MicrophoneCaptureMode) -> String? {
            switch self {
            case let .prepared(target, agentPath):
                return MicrophonePhone.launchCommand(target: target, agentPath: agentPath, session: session, mode: mode)
            case let .fast(target, pinnedPhone):
                return target.launchCommand(pinnedPhone: pinnedPhone, session: session, mode: mode)
            }
        }
    }

    private static let queue = DispatchQueue(label: "com.qx0657.phonestation.microphone", qos: .userInitiated)
    private static let logger = Logger(subsystem: "com.qx0657.phonestation", category: "microphone")
    private let spec: LaunchSpec
    private let device: AudioObjectID
    private let mode: MicrophoneCaptureMode
    private let report: @Sendable (Event) -> Void
    private var process: Process?
    private var input: FileHandle?
    private var reader: DispatchSourceRead?
    private var errorReader: DispatchSourceRead?
    private var errorFD: Int32 = -1
    private var timer: DispatchSourceTimer?
    private var errorBytes = Data()
    private var errorLineBuffer = Data()
    private var phoneTiming: String?
    private var identifiedPhoneID: String?
    private var reportedIssue: MicrophoneIssue?
    private var reportedNeedPrepare = false
    private var parser = MicrophonePCM()
    private var closed = false
    private var stdoutClosed = false
    private var receiving = false
    private var launchAt: UInt64 = 0
    private var lastFrame = DispatchTime.now()

    init(target: MicrophonePhone.Target, recorder: String, device: AudioObjectID, mode: MicrophoneCaptureMode, report: @escaping @Sendable (Event) -> Void) {
        self.spec = .prepared(target: target, agentPath: recorder)
        self.device = device
        self.mode = mode
        self.report = report
    }

    init(fastTarget: MicrophonePhone.FastTarget, pinnedPhone: String?, device: AudioObjectID, mode: MicrophoneCaptureMode, report: @escaping @Sendable (Event) -> Void) {
        self.spec = .fast(target: fastTarget, pinnedPhone: pinnedPhone)
        self.device = device
        self.mode = mode
        self.report = report
    }

    func start() { Self.queue.async { self.launch() } }

    func stop(synchronous: Bool = false) {
        if synchronous {
            Self.queue.sync { self.finish(notify: false, reason: "shutdown") }
        } else {
            Self.queue.async { self.finish(notify: false, reason: "stopped") }
        }
    }

    private func launch() {
        guard !closed, let remoteCommand = spec.command(session: MicrophonePhone.sessionID(), mode: mode) else {
            finish(reason: "invalid arguments")
            return
        }
        let task = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        task.executableURL = spec.adb
        task.arguments = spec.shell + [remoteCommand]
        task.environment = StationRunner.environment
        task.standardInput = stdin
        task.standardOutput = stdout
        task.standardError = stderr
        task.terminationHandler = { [weak self] proc in
            Self.queue.async { [weak self] in
                self?.finish(reason: "process exited (\(proc.terminationStatus))")
            }
        }
        let writeFD = stdin.fileHandleForWriting.fileDescriptor
        let readFD = stdout.fileHandleForReading.fileDescriptor
        let errFD = stderr.fileHandleForReading.fileDescriptor
        guard nonblocking(writeFD), nonblocking(readFD), nonblocking(errFD), fcntl(writeFD, F_SETNOSIGPIPE, 1) == 0 else {
            finish(reason: "pipe setup failed")
            return
        }
        do { try task.run() }
        catch {
            finish(reason: "launch failed: \(error.localizedDescription)")
            return
        }
        try? stdin.fileHandleForReading.close()
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
        process = task
        input = stdin.fileHandleForWriting
        launchAt = DispatchTime.now().uptimeNanoseconds
        lastFrame = .now()

        let source = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: Self.queue)
        source.setEventHandler { [weak self] in self?.read(from: readFD) }
        let output = stdout.fileHandleForReading
        source.setCancelHandler { try? output.close() }
        reader = source
        source.resume()

        let errSource = DispatchSource.makeReadSource(fileDescriptor: errFD, queue: Self.queue)
        errSource.setEventHandler { [weak self] in self?.readError(from: errFD) }
        let errHandle = stderr.fileHandleForReading
        self.errorFD = errFD
        errSource.setCancelHandler { try? errHandle.close() }
        errorReader = errSource
        errSource.resume()

        heartbeat()
        guard !closed else { return }
        let watchdog = DispatchSource.makeTimerSource(queue: Self.queue)
        watchdog.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(100))
        watchdog.setEventHandler { [weak self] in self?.heartbeat() }
        timer = watchdog
        watchdog.resume()
    }

    private func nonblocking(_ fd: Int32) -> Bool {
        let flags = fcntl(fd, F_GETFL)
        return flags >= 0 && fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0
    }

    private func read(from fd: Int32) {
        guard !closed else { return }
        var buffer = Data(count: 8192)
        let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard count > 0 else {
            // Stdout can close before the phone writes PS_ERR. Cancelling the
            // source avoids a level-triggered spin; finish waits for stderr.
            reader?.cancel()
            reader = nil
            stdoutClosed = true
            if errorReader == nil {
                finish(reason: "stdout closed")
            }
            return
        }
        do {
            for block in try parser.push(Data(buffer.prefix(count))) {
                guard MicrophoneAudio.write(block, to: device) else { finish(reason: "driver rejected PCM"); return }
                lastFrame = .now()
                if !receiving {
                    receiving = true
                    let ms = Int((DispatchTime.now().uptimeNanoseconds - launchAt) / 1_000_000)
                    if let phoneTiming {
                        Self.logger.notice("Microphone first frame in \(ms)ms (\(phoneTiming, privacy: .public))")
                    } else {
                        Self.logger.notice("Microphone first frame in \(ms)ms")
                    }
                    report(.receiving)
                }
            }
        } catch { finish(reason: "invalid PCM stream") }
    }

    private func readError(from fd: Int32) {
        guard !closed else { return }
        var buffer = Data(count: 512)
        let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard count > 0 else {
            flushErrorLineBuffer()
            errorFD = -1
            errorReader?.cancel()
            errorReader = nil
            if stdoutClosed {
                finish(reason: "stdout closed")
            }
            return
        }
        errorLineBuffer.append(buffer.prefix(count))
        while let newline = errorLineBuffer.firstIndex(of: 0x0a) {
            let lineData = errorLineBuffer.prefix(upTo: newline)
            errorLineBuffer.removeSubrange(errorLineBuffer.startIndex...newline)
            handleErrorLine(lineData)
        }
        if errorLineBuffer.count > 1024 {
            flushErrorLineBuffer()
        }
    }

    private func handleErrorLine(_ lineData: Data) {
        let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        if line.hasPrefix("timing ") {
            phoneTiming = line
            Self.logger.notice("Microphone phone startup \(line, privacy: .public)")
            return
        }
        if line.hasPrefix("PS_ID:") {
            let id = String(line.dropFirst("PS_ID:".count))
            if MicrophonePhone.isValidPhoneID(id) {
                identifiedPhoneID = id
                report(.identified(id))
            }
            return
        }
        if line.hasPrefix("PS_ERR:") {
            let code = String(line.dropFirst("PS_ERR:".count))
            if code == "needPrepare" {
                reportedNeedPrepare = true
            } else if let issue = MicrophonePhone.parseAgentError(code) {
                reportedIssue = issue
            }
            return
        }
        appendErrorSummary(line)
    }

    private func drainPendingError() {
        let fd = errorFD
        guard fd >= 0 else {
            flushErrorLineBuffer()
            return
        }
        var buffer = Data(count: 512)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                errorLineBuffer.append(buffer.prefix(count))
                while let newline = errorLineBuffer.firstIndex(of: 0x0a) {
                    let lineData = errorLineBuffer.prefix(upTo: newline)
                    errorLineBuffer.removeSubrange(errorLineBuffer.startIndex...newline)
                    handleErrorLine(lineData)
                }
                if errorLineBuffer.count > 1024 {
                    flushErrorLineBuffer()
                }
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        flushErrorLineBuffer()
    }

    private func flushErrorLineBuffer() {
        guard !errorLineBuffer.isEmpty else { return }
        let trailing = errorLineBuffer
        errorLineBuffer.removeAll(keepingCapacity: false)
        handleErrorLine(trailing)
    }

    private func appendErrorSummary(_ line: String) {
        guard errorBytes.count < 512 else { return }
        let text = errorBytes.isEmpty ? line : "\n" + line
        let encoded = Data(text.utf8)
        errorBytes.append(encoded.prefix(min(encoded.count, 512 - errorBytes.count)))
    }

    private func heartbeat() {
        guard !closed, let input else { return }
        let age = DispatchTime.now().uptimeNanoseconds - lastFrame.uptimeNanoseconds
        if age > (receiving ? 2_500_000_000 : 6_000_000_000) {
            finish(reason: receiving ? "audio frame timeout" : "first frame timeout")
            return
        }
        var pulse: UInt8 = 1
        if Darwin.write(input.fileDescriptor, &pulse, 1) != 1 && errno != EAGAIN && errno != EINTR {
            finish(reason: "heartbeat pipe closed")
        }
    }

    private func finish(notify: Bool = true, reason: String) {
        guard !closed else { return }
        closed = true
        if notify {
            drainPendingError()
        }
        timer?.cancel(); timer = nil
        reader?.cancel(); reader = nil
        errorFD = -1
        errorReader?.cancel(); errorReader = nil
        try? input?.close(); input = nil
        if let proc = process, proc.isRunning {
            let pid = proc.processIdentifier
            proc.terminate()
            Self.queue.asyncAfter(deadline: .now() + .milliseconds(500)) {
                if proc.isRunning && pid > 0 { kill(pid, SIGKILL) }
            }
        }
        process = nil
        _ = MicrophoneAudio.write(Data(), to: device)
        if notify {
            let stderrSummary = String(data: errorBytes, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if stderrSummary.isEmpty {
                Self.logger.notice("Microphone capture stopped: \(reason, privacy: .public)")
            } else {
                Self.logger.notice("Microphone capture stopped: \(reason, privacy: .public); stderr: \(stderrSummary, privacy: .public)")
            }
            if reportedNeedPrepare {
                report(.needsPrepare(identifiedPhoneID))
            } else if let reportedIssue {
                report(.failed(reportedIssue))
            } else {
                report(.stopped)
            }
        }
    }
}
