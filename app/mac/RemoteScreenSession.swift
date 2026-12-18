import AppKit
@preconcurrency import AVFoundation
import AudioToolbox
import Foundation
import Network

@MainActor
final class RemoteScreenSession: NSObject, NSWindowDelegate, URLSessionTaskDelegate {
    var onEnded: (String, URL?) -> Void = { _, _ in }
    var onReady: () -> Void = {}
    var onRecordingEnded: (String, URL?) -> Void = { _, _ in }
    var onVideoSizeChanged: (CGFloat) -> Void = { _ in }
    var onWindowShown: () -> Void = {}
    private var socket: URLSessionWebSocketTask?
    private var transport: URLSession?
    private var task: Task<Void, Never>?
    private var window: NSWindow?
    private weak var embeddedHost: NSView?
    private var view: RemoteScreenView?
    private var isRemoteSession = false
    private var wantsDetachedWindow = false
    private var route: (String, String)?
    private var id: String?
    private var ended = false
    private var display = AVSampleBufferDisplayLayer()
    private var audio = AVSampleBufferAudioRenderer()
    private var synchronizer = AVSampleBufferRenderSynchronizer()
    private var videoFormat: CMVideoFormatDescription?
    private var audioFormat: CMAudioFormatDescription?
    private var sps: Data?
    private var pps: Data?
    private var origin: Int64?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var recordURL: URL?
    private var recordOrigin: Int64?
    private var awaitingRecording = false
    private var audioKnown = false
    private var requestedRecordingAt: Date?
    var audioGraceInterval: TimeInterval = 2
    private var receivedVideo = false
    private var width = 1
    private var height = 1
    private var inputQueue: [Data] = []
    private var sendingInput = false
    private var pendingKey = "remoteScreen.pending.v1"
    private var localConnection: NWConnection?
    private var localBridgeStop: (@Sendable () -> Void)?

    func start(endpoint: String, token: String, recording: URL?, detached: Bool = true) {
        guard task == nil else { return }
        isRemoteSession = true
        wantsDetachedWindow = detached
        route = (endpoint, token); id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(); ended = false
        inputQueue.removeAll(); sendingInput = false
        recordURL = recording; awaitingRecording = recording != nil
        audioKnown = false; requestedRecordingAt = recording == nil ? nil : Date()
        videoFormat = nil; audioFormat = nil; sps = nil; pps = nil; origin = nil; receivedVideo = false
        display = AVSampleBufferDisplayLayer(); audio = AVSampleBufferAudioRenderer()
        synchronizer = AVSampleBufferRenderSynchronizer()
        synchronizer.addRenderer(display); synchronizer.addRenderer(audio)
        ensureRendererView()
        guard let id else { return }
        let previous = UserDefaults.standard.string(forKey: pendingKey)
        UserDefaults.standard.set(id, forKey: pendingKey)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                // Recover only cleanup from an interrupted App; never reopen old capture.
                if let previous { _ = try? await Self.call(endpoint: endpoint, token: token, name: "screen.close", arguments: ["sessionId": previous]) }
                guard !Task.isCancelled else { return }
                let urlString = endpoint.replacingOccurrences(of: "http://", with: "ws://").replacingOccurrences(of: "/mcp", with: "/__screen/\(id)")
                guard let url = URL(string: urlString), url.host == "127.0.0.1", url.scheme == "ws" else { throw ScreenProtocolError.invalid }
                var request = URLRequest(url: url); request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForRequest = 30
                let transport = URLSession(configuration: config, delegate: self, delegateQueue: nil); self.transport = transport
                let socket = transport.webSocketTask(with: request); socket.maximumMessageSize = 4 * 1024 * 1024
                self.socket = socket; socket.resume()
                // Start exactly once; loss of this response is resolved by querying its job.
                do { _ = try await Self.call(endpoint: endpoint, token: token, name: "screen.open", arguments: ["sessionId": id]) }
                catch {
                    let job = try await Self.call(endpoint: endpoint, token: token, name: "station_operation_status", arguments: ["jobId": id])
                    let state = job["state"] as? String ?? "missing"
                    guard ["queued", "running", "completed"].contains(state) else { throw error }
                }
                guard !Task.isCancelled else { return }
                self.presentConnectedSurface()
                let timeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    guard !Task.isCancelled, let self, !self.receivedVideo else { return }
                    let readOnly = !self.acceptsInput
                    self.stop(reason: readOnly
                        ? "未收到画面。请在手机上允许这次投屏。这次只看画面。"
                        : "未收到画面。请在手机上允许这次投屏；增强模式还需 Shizuku，中继版本也要相符。")
                }
                defer { timeout.cancel() }
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard case let .data(data) = message else { throw ScreenProtocolError.invalid }
                    try self.receive(ScreenPacket(data))
                }
            } catch { if !self.ended { self.stop(reason: "远程投屏已结束：\(error.localizedDescription)") } }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    private static func call(endpoint: String, token: String, name: String, arguments: [String: Any]) async throws -> [String: Any] {
        let data = try await ClipboardRPC.call(endpoint: endpoint, token: token, name: name, arguments: arguments)
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ScreenProtocolError.invalid }
        return value
    }
    /// The decoder view outlives whichever host is showing it. Tests call this without opening a socket.
    func ensureRendererView() {
        let renderer = view ?? RemoteScreenView(frame: NSRect(x: 0, y: 0, width: 420, height: 760))
        renderer.wantsLayer = true
        renderer.layer?.backgroundColor = NSColor.black.cgColor
        renderer.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        renderer.layer?.addSublayer(display)
        renderer.display = display
        renderer.input = { [weak self] action, point in self?.touch(action: action, point: point) }
        renderer.key = { [weak self] code in self?.sendKey(code) }
        renderer.text = { [weak self] text in self?.sendText(text) }
        renderer.scroll = { [weak self] point, x, y in self?.scroll(point: point, x: x, y: y) }
        if width > 1, height > 1 { renderer.videoSize = CGSize(width: width, height: height) }
        if view == nil { view = renderer }
    }

    var hasEnded: Bool { ended }
    var hostedRenderer: NSView? { view }
    var acceptsInput = true
    private(set) var rejectedInput = 0
    var isNativeInputSupported: Bool { acceptsInput && (socket != nil || localConnection != nil) && !ended }

    static func recordingStopsOnSizeChange(recording: Bool, previousWidth: Int, previousHeight: Int, nextWidth: Int, nextHeight: Int) -> Bool {
        recording && (previousWidth != nextWidth || previousHeight != nextHeight)
    }

    func sendNavigationKey(_ code: UInt32) { sendKey(code) }

    func refreshWindowTitle() {
        window?.title = StationL10n.text(isRemoteSession ? "手机工位 · 远程投屏" : "手机工位 · 本机投屏")
    }

    /// Clear the delegate before hiding the shell window so `windowWillClose` cannot call `stop()`.
    func attachEmbeddedHost(_ host: NSView) {
        guard let view else { return }
        if let window {
            window.delegate = nil
            view.removeFromSuperview()
            window.orderOut(nil)
            self.window = nil
        }
        if view.superview !== host {
            view.removeFromSuperview()
            view.frame = host.bounds
            view.autoresizingMask = [.width, .height]
            host.addSubview(view)
        }
        embeddedHost = host
    }

    func detachEmbeddedHost(_ host: NSView) {
        guard embeddedHost === host else { return }
        if view?.superview === host { view?.removeFromSuperview() }
        embeddedHost = nil
    }

    func detachToWindow() {
        guard let view else { return }
        if window != nil {
            focusWindow()
            return
        }
        view.removeFromSuperview()
        embeddedHost = nil
        let aspect = width > 1 && height > 1 ? CGFloat(width) / CGFloat(height) : 9.0 / 19.5
        let windowHeight: CGFloat = 760
        let windowWidth = min(520, max(280, (windowHeight * aspect).rounded()))
        let rect = NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight)
        let shell = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        shell.title = StationL10n.text(isRemoteSession ? "手机工位 · 远程投屏" : "手机工位 · 本机投屏")
        view.frame = NSRect(origin: .zero, size: rect.size)
        shell.contentView = view
        if width > 1, height > 1 { shell.contentAspectRatio = NSSize(width: width, height: height) }
        shell.delegate = self
        shell.isReleasedWhenClosed = false
        window = shell
        onWindowShown()
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        shell.center()
        shell.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func focusWindow() {
        guard let window else { return }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Drop the shell window and leave the renderer without a parent. Does not stop decoding or recording.
    func releaseWindowKeepingStream() {
        guard let window else { return }
        window.delegate = nil
        view?.removeFromSuperview()
        window.orderOut(nil)
        self.window = nil
        embeddedHost = nil
    }

    private func presentConnectedSurface() {
        ensureRendererView()
        guard wantsDetachedWindow else { return }
        detachToWindow()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        stop(reason: isRemoteSession ? "远程投屏已关闭。" : "本机投屏已关闭。")
    }

    func receive(_ packet: ScreenPacket) throws {
        if packet.channel == 0 {
            guard ScreenPacket.number(packet.payload) == 0x68323634 else { throw ScreenProtocolError.invalid }; return
        }
        if packet.channel == 2 {
            let codec = ScreenPacket.number(packet.payload)
            guard codec == 0x00616163 || codec == 0 else { throw ScreenProtocolError.invalid }; if codec == 0 { audioKnown = true }; return
        }
        if packet.session {
            let b = [UInt8](packet.payload)
            let w = Int(ScreenPacket.number(b[0..<4])), h = Int(ScreenPacket.number(b[4..<8]))
            guard w > 0, h > 0, w <= 8192, h <= 8192 else { throw ScreenProtocolError.invalid }
            if Self.recordingStopsOnSizeChange(recording: writer != nil, previousWidth: width, previousHeight: height, nextWidth: w, nextHeight: h) {
                finishRecording(message: "画面尺寸改变，录屏已保存；可再次开始录屏。")
                videoFormat = nil
                sps = nil
                pps = nil
            }
            width = w; height = h; view?.videoSize = CGSize(width: w, height: h)
            window?.contentAspectRatio = NSSize(width: w, height: h)
            onVideoSizeChanged(CGFloat(w) / CGFloat(h))
            return
        }
        if packet.configuration {
            if packet.channel == 1 { try configureVideo(packet.payload) }
            else { try configureAudio(packet.payload); audioKnown = true }
            return
        }
        guard packet.microseconds >= 0 else { throw ScreenProtocolError.invalid }
        if origin == nil {
            origin = packet.microseconds
            synchronizer.setRate(1, time: CMTime(value: -80_000, timescale: 1_000_000))
        }
        let isVideo = packet.channel == 1
        guard let format = isVideo ? videoFormat : audioFormat else { return }
        let payload = isVideo ? ScreenPacket.avcc(try ScreenPacket.nals(packet.payload)) : packet.payload
        let live = try sample(payload, format: format, pts: packet.microseconds - (origin ?? 0), video: isVideo, key: packet.keyFrame)
        if isVideo {
            if display.status == .failed { display.flush() }
            // Let the hardware decoder consume reference frames even when the window is occluded.
            display.enqueue(live)
            if !receivedVideo {
                receivedVideo = true
                // Connection setup can outlast the audio grace period. Start that
                // period with the first video so late AAC metadata is retained.
                if awaitingRecording { requestedRecordingAt = Date() }
                onReady()
            }
        } else if audio.isReadyForMoreMediaData { audio.enqueue(live) }
        if awaitingRecording && isVideo && packet.keyFrame && (audioKnown || Date().timeIntervalSince(requestedRecordingAt ?? Date()) > audioGraceInterval) { try beginRecording(format: format, pts: packet.microseconds) }
        if let writer, let base = recordOrigin {
            let input = isVideo ? videoInput : audioInput
            if let input, packet.microseconds >= base {
                guard input.isReadyForMoreMediaData else { finishRecording(message: "录屏写入跟不上，已保存现有视频。"); return }
                let recorded = try sample(payload, format: format, pts: packet.microseconds - base, video: isVideo, key: packet.keyFrame)
                if !input.append(recorded) || writer.status == .failed { finishRecording(message: "录屏保存失败。"); return }
            }
        }
    }
    private func configureVideo(_ bytes: Data) throws {
        for nal in try ScreenPacket.nals(bytes) {
            if nal.first.map({ $0 & 31 }) == 7 { sps = nal }
            if nal.first.map({ $0 & 31 }) == 8 { pps = nal }
        }
        guard let sps, let pps else { throw ScreenProtocolError.invalid }
        var format: CMFormatDescription?
        let status = sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
            let pointers = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
            let sizes = [sps.count, pps.count]
            return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
        }}
        guard status == noErr, let format else { throw ScreenProtocolError.invalid }; videoFormat = format
    }
    private func configureAudio(_ cookie: Data) throws {
        let b = [UInt8](cookie); guard b.count >= 2 else { throw ScreenProtocolError.invalid }
        let rates: [Double] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        let index = Int((b[0] & 7) << 1 | b[1] >> 7), channels = UInt32((b[1] >> 3) & 15)
        guard index < rates.count, channels >= 1, channels <= 2 else { throw ScreenProtocolError.invalid }
        var desc = AudioStreamBasicDescription(mSampleRate: rates[index], mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 2, mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: channels, mBitsPerChannel: 0, mReserved: 0)
        // Core Audio expects an ES descriptor magic cookie, rather than Android's raw AudioSpecificConfig.
        guard cookie.count < 100, b[0] >> 3 == 2 else { throw ScreenProtocolError.invalid }
        let decoder = Data([0x40, 0x15, 0, 0, 0, 0, 1, 0xf4, 0, 0, 1, 0xf4, 0, 5, UInt8(cookie.count)]) + cookie
        let es = Data([0, 1, 0, 4, UInt8(decoder.count)]) + decoder + Data([6, 1, 2])
        let magic = Data([3, UInt8(es.count)]) + es
        var format: CMAudioFormatDescription?
        let status = magic.withUnsafeBytes { ptr in CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &desc, layoutSize: 0, layout: nil, magicCookieSize: magic.count, magicCookie: ptr.baseAddress, extensions: nil, formatDescriptionOut: &format) }
        guard status == noErr, let format else { throw ScreenProtocolError.invalid }; audioFormat = format
    }
    private func sample(_ data: Data, format: CMFormatDescription, pts: Int64, video: Bool, key: Bool) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0, blockBufferOut: &block) == noErr, let block else { throw ScreenProtocolError.invalid }
        let copied = data.withUnsafeBytes { ptr in CMBlockBufferReplaceDataBytes(with: ptr.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) }
        guard copied == noErr else { throw ScreenProtocolError.invalid }
        if !video {
            var description = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(data.count))
            var audioSample: CMSampleBuffer?
            guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1, presentationTimeStamp: CMTime(value: pts, timescale: 1_000_000), packetDescriptions: &description, sampleBufferOut: &audioSample) == noErr, let audioSample else { throw ScreenProtocolError.invalid }
            return audioSample
        }
        var timing = CMSampleTimingInfo(duration: video ? .invalid : CMTime(value: 1024, timescale: 48000), presentationTimeStamp: CMTime(value: pts, timescale: 1_000_000), decodeTimeStamp: .invalid)
        var size = data.count; var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { throw ScreenProtocolError.invalid }
        if video, let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(), Unmanaged.passUnretained(key ? kCFBooleanFalse : kCFBooleanTrue).toOpaque())
        }
        return sample
    }
    func startRecording(_ url: URL) { guard writer == nil, !awaitingRecording else { return }; recordURL = url; awaitingRecording = true; requestedRecordingAt = Date() }
    private func beginRecording(format: CMFormatDescription, pts: Int64) throws {
        guard let recordURL else { return }
        let partial = recordURL.deletingLastPathComponent().appendingPathComponent(".\(recordURL.lastPathComponent).partial.mp4")
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mp4)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format); v.expectsMediaDataInRealTime = true
        guard writer.canAdd(v) else { throw ScreenProtocolError.invalid }; writer.add(v)
        if let audioFormat {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFormat); a.expectsMediaDataInRealTime = true
            guard writer.canAdd(a) else { throw ScreenProtocolError.invalid }; writer.add(a); audioInput = a
        }
        guard writer.startWriting() else { throw writer.error ?? ScreenProtocolError.invalid }
        writer.startSession(atSourceTime: .zero); self.writer = writer; videoInput = v; recordOrigin = pts; awaitingRecording = false
    }
    func stopRecording() { finishRecording(message: "录屏已保存。") }
    private func finishRecording(message: String, completion: (() -> Void)? = nil) {
        let w = writer, url = recordURL
        writer = nil; recordURL = nil; recordOrigin = nil; awaitingRecording = false
        videoInput?.markAsFinished(); audioInput?.markAsFinished(); videoInput = nil; audioInput = nil
        guard let w else { onRecordingEnded("未收到可录制的画面。", nil); completion?(); return }
        Task { @MainActor [weak self] in
            await w.finishWriting()
            var saved: URL?
            if w.status == .completed, let url {
                do { try FileManager.default.moveItem(at: w.outputURL, to: url); saved = url } catch {}
            }
            self?.onRecordingEnded(saved != nil ? message : "录屏保存失败。", saved); completion?()
        }
    }
    func startLocal(port: UInt16, recording: URL? = nil, detached: Bool = true) {
        guard task == nil, port > 0 else { return }
        startLocalAsync({ (port, {}) }, recording: recording, detached: detached)
    }

    func startLocalAsync(_ open: @escaping @Sendable () async throws -> (UInt16, @Sendable () -> Void),
                         recording: URL? = nil,
                         detached: Bool = true) {
        guard task == nil else { return }
        isRemoteSession = false
        wantsDetachedWindow = detached
        route = nil; id = nil; ended = false
        inputQueue.removeAll(); sendingInput = false
        recordURL = recording; awaitingRecording = recording != nil
        audioKnown = false; requestedRecordingAt = recording == nil ? nil : Date()
        videoFormat = nil; audioFormat = nil; sps = nil; pps = nil; origin = nil; receivedVideo = false
        display = AVSampleBufferDisplayLayer(); audio = AVSampleBufferAudioRenderer()
        synchronizer = AVSampleBufferRenderSynchronizer()
        synchronizer.addRenderer(display); synchronizer.addRenderer(audio)
        ensureRendererView()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let (port, stopBridge) = try await open()
                if Task.isCancelled || self.ended {
                    stopBridge()
                    return
                }
                self.localBridgeStop = stopBridge
                guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw ScreenProtocolError.invalid }
                let connection = NWConnection(host: .ipv4(.loopback), port: nwPort, using: .tcp)
                self.localConnection = connection
                try await Self.waitReady(connection)
                guard !Task.isCancelled else { connection.cancel(); return }
                self.presentConnectedSurface()
                let timeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    guard !Task.isCancelled, let self, !self.receivedVideo else { return }
                    self.stop(reason: "未收到本机画面，请检查手机屏幕是否已解锁且连接稳定。")
                }
                defer { timeout.cancel() }
                var buffer = ScreenFrameBuffer()
                while !Task.isCancelled {
                    let chunk = try await Self.readChunk(connection)
                    if chunk.isEmpty { break }
                    for packet in try buffer.append(chunk) { try self.receive(ScreenPacket(packet)) }
                }
                if !self.ended { self.stop(reason: "本机投屏已结束。") }
            } catch {
                if !self.ended { self.stop(reason: "本机投屏已结束：\(error.localizedDescription)") }
            }
        }
    }

    private static func writeChunk(_ connection: NWConnection, data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    private static func waitReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.finish { cont.resume() }
                case .failed(let error): once.finish { cont.resume(throwing: error) }
                case .cancelled: once.finish { cont.resume(throwing: ScreenProtocolError.invalid) }
                default: break
                }
            }
            connection.start(queue: .global())
        }
    }

    private static func readChunk(_ connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error { cont.resume(throwing: error); return }
                if let data, !data.isEmpty { cont.resume(returning: data); return }
                if isComplete { cont.resume(returning: Data()); return }
                cont.resume(returning: Data())
            }
        }
    }

    func stop(reason: String = "远程投屏已关闭。") {
        guard !ended else { return }; ended = true
        let stopBridge = localBridgeStop
        localBridgeStop = nil
        stopBridge?()
        localConnection?.cancel(); localConnection = nil
        task?.cancel(); task = nil; socket?.cancel(with: .normalClosure, reason: nil); socket = nil
        transport?.invalidateAndCancel(); transport = nil
        synchronizer.rate = 0; display.flushAndRemoveImage(); audio.flush()
        window?.delegate = nil
        view?.removeFromSuperview()
        embeddedHost = nil
        let closing = window
        window = nil
        view = nil
        closing?.close()
        if let id, let (endpoint, token) = route {
            Task { _ = try? await Self.call(endpoint: endpoint, token: token, name: "screen.close", arguments: ["sessionId": id]) }
        }
        let report: () -> Void = { [weak self] in self?.onEnded(reason, nil) }
        if writer != nil || awaitingRecording { finishRecording(message: "录屏已保存。", completion: report) } else { report() }
    }
    private func send(_ data: Data) {
        guard acceptsInput else {
            rejectedInput += 1
            return
        }
        guard (socket != nil || localConnection != nil), !ended else { return }
        guard inputQueue.count < 64 else {
            stop(reason: isRemoteSession ? "远程输入连接拥堵，投屏已结束。" : "本机输入连接拥堵，投屏已结束。")
            return
        }
        inputQueue.append(data)
        guard !sendingInput else { return }; sendingInput = true
        Task {
            defer { self.sendingInput = false }
            do {
                while !self.inputQueue.isEmpty, !self.ended {
                    let input = self.inputQueue.removeFirst()
                    if let socket = self.socket {
                        try await socket.send(.data(input))
                    } else if let connection = self.localConnection {
                        let framed = ScreenPacket.bigEndian(UInt64(input.count), bytes: 4) + input
                        try await Self.writeChunk(connection, data: framed)
                    } else {
                        break
                    }
                }
            } catch {
                self.stop(reason: self.isRemoteSession ? "远程控制连接已断开。" : "本机控制连接已断开。")
            }
        }
    }
    private func touch(action: UInt8, point: CGPoint) {
        guard width > 0, height > 0 else { return }
        let x = UInt32(max(0, min(Double(width - 1), point.x * Double(width))))
        let y = UInt32(max(0, min(Double(height - 1), point.y * Double(height))))
        send(ScreenPacket.touch(action: action, x: x, y: y, width: UInt16(width), height: UInt16(height)))
    }
    private func scroll(point: CGPoint, x: Double, y: Double) {
        var b = Data([3])
        b.append(ScreenPacket.bigEndian(UInt64(max(0, min(Double(width - 1), point.x * Double(width)))), bytes: 4))
        b.append(ScreenPacket.bigEndian(UInt64(max(0, min(Double(height - 1), point.y * Double(height)))), bytes: 4))
        b.append(ScreenPacket.bigEndian(UInt64(width), bytes: 2)); b.append(ScreenPacket.bigEndian(UInt64(height), bytes: 2))
        for axis in [x, y] { b.append(ScreenPacket.bigEndian(UInt64(UInt16(bitPattern: Int16(max(-32768, min(32767, axis / 16 * 32767))))), bytes: 2)) }
        b.append(ScreenPacket.bigEndian(0, bytes: 4)); send(b)
    }
    private func sendKey(_ code: UInt32) { send(ScreenPacket.key(code, down: true)); send(ScreenPacket.key(code, down: false)) }
    private func sendText(_ text: String) {
        let bytes = Data(text.utf8); guard !bytes.isEmpty, bytes.count <= 4091 else { return }
        var b = Data([1]); b.append(ScreenPacket.bigEndian(UInt64(bytes.count), bytes: 4)); b.append(bytes); send(b)
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func finish(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}

@MainActor
final class RemoteScreenView: NSView {
    var display: AVSampleBufferDisplayLayer?
    var videoSize = CGSize(width: 1, height: 1) { didSet { needsLayout = true } }
    var input: (UInt8, CGPoint) -> Void = { _, _ in }
    var key: (UInt32) -> Void = { _ in }
    var scroll: (CGPoint, Double, Double) -> Void = { _, _, _ in }
    var text: (String) -> Void = { _ in }
    private var touching = false
    private var lastTouch = CGPoint(x: 0.5, y: 0.5)
    override var acceptsFirstResponder: Bool { true }
    override func layout() { super.layout(); display?.frame = bounds; display?.videoGravity = .resizeAspect }
    private func point(_ event: NSEvent) -> CGPoint? {
        let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height)
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        let rect = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        let p = convert(event.locationInWindow, from: nil)
        guard rect.contains(p) else { return nil }
        return CGPoint(x: (p.x - rect.minX) / rect.width, y: 1 - (p.y - rect.minY) / rect.height)
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); if let p = point(event) { touching = true; lastTouch = p; input(0, p) } }
    override func mouseDragged(with event: NSEvent) { if touching, let p = point(event) { lastTouch = p; input(2, p) } }
    override func mouseUp(with event: NSEvent) { if touching { input(1, point(event) ?? lastTouch); touching = false } }
    override func scrollWheel(with event: NSEvent) { scroll(point(event) ?? CGPoint(x: 0.5, y: 0.5), event.scrollingDeltaX / 10, event.scrollingDeltaY / 10) }
    override func rightMouseDown(with event: NSEvent) { key(4) }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: key(4)
        case 36: key(66)
        case 51: key(67)
        case 123: key(21)
        case 124: key(22)
        case 125: key(20)
        case 126: key(19)
        case 115: key(3)
        default: if let characters = event.characters, !event.modifierFlags.contains(.command) { text(characters) }
        }
    }
}
