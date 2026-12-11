import Foundation

@main enum MicrophonePhoneTest {
    static func main() throws {
        let serial = "192.168.1.11:37001"
        let mdns = "adb-phone (2)._adb-tls-connect._tcp"
        precondition(MicrophonePhone.Transport(serial) == .address(MicrophonePhone.Address("192.168.1.11", "37001")!))
        precondition(MicrophonePhone.Transport(mdns) == .mdns("adb-phone (2)"))
        for invalid in ["emulator-5554", "127.0.0.1:5555", "USB123", "phone._adb-tls-pairing._tcp", "192.168.1.11:0"] {
            precondition(MicrophonePhone.Transport(invalid) == nil)
        }
        precondition(MicrophonePhone.isLocalRoute("interface: en0\nflags: <UP,HOST,DONE>"))
        precondition(!MicrophonePhone.isLocalRoute("interface: en0\nflags: <UP,GATEWAY>"))
        precondition(!MicrophonePhone.isLocalRoute("interface: utun4\nflags: <UP,HOST>"))
        precondition(!MicrophonePhone.isLocalRoute("interface: en0\nflags: <UP,BLACKHOLE>"))
        precondition(!MicrophonePhone.isLocalRoute("interface: en0"))

        let station = PhoneRoster.Seat(serial: "USB123", identity: "A", transport: "USB 连接", aliases: ["USB123", serial, mdns])
        let usb = PhoneRoster.Seat(serial: "USB456", identity: "B", transport: "USB 连接", aliases: ["USB456"])
        precondition(MicrophonePhone.candidates([station], preferred: nil) == .success([serial, mdns]))
        precondition(MicrophonePhone.candidates([station, usb], preferred: nil) == .failure(.selectPhone))
        precondition(MicrophonePhone.candidates([station, usb], preferred: "USB456") == .failure(.wireless))
        precondition(MicrophonePhone.candidates([station, usb], preferred: "USB123") == .success([serial, mdns]))
        precondition(MicrophonePhone.candidates([], preferred: nil) == .failure(.wireless))

        let facts = "PGT-AN20\n35\nSAMPLE_SERIAL\n37001\n"
        let allowed = try MicrophonePhone.readProbe(facts + "Result: Bundle[{phone_station_microphone=ready}]", port: 37001)
        precondition(allowed.0 == "SAMPLE_SERIAL" && allowed.1 == nil)
        let disabled = try MicrophonePhone.readProbe(facts + "Result: Bundle[{phone_station_microphone=disabled}]", port: 37001)
        precondition(disabled.1 == .disabled)
        let oldPhone = try MicrophonePhone.readProbe(facts + "Could not find provider", port: 37001)
        precondition(oldPhone.1 == .updatePhone)
        precondition((try? MicrophonePhone.readProbe(facts, port: 5555)) == nil)
        precondition((try? MicrophonePhone.readProbe(facts, port: 5555, advertised: true)) == nil)

        let honorFacts = "PGT-AN20\n35\nSAMPLE_SERIAL\n\nResult: Bundle[{phone_station_microphone=ready}]"
        precondition((try? MicrophonePhone.readProbe(honorFacts, port: 37001)) == nil)
        let advertised = try MicrophonePhone.readProbe(honorFacts, port: 37001, advertised: true)
        precondition(advertised.0 == "SAMPLE_SERIAL" && advertised.1 == nil)
        let crlfFacts = "PGT-AN20\r\n35\r\nSAMPLE_SERIAL\r\n\r\nResult: Bundle[{phone_station_microphone=ready}]\r\n"
        let crlfParsed = try MicrophonePhone.readProbe(crlfFacts, port: 37001, advertised: true)
        precondition(crlfParsed.0 == "SAMPLE_SERIAL" && crlfParsed.1 == nil)
        let ads = MicrophonePhone.parseDiscovery("use\tadb-phone (2)\t192.168.1.11\t37002\nuse\tadb-phone\t192.168.1.11\t37001\nskip\tadb-phone\t172.19.0.1\tutun2\n")
        precondition(ads.count == 2 && ads[0].name == "adb-phone (2)")
        precondition(ads.first { $0.address == MicrophonePhone.Address("192.168.1.11", "37001") }?.name == "adb-phone")

        let oppositeChannels: [UInt8] = [0x00, 0x7f, 0x00, 0x81]
        let stereo = Array(repeating: oppositeChannels, count: 480).flatMap { $0 }
        var decoder = MicrophonePCM()
        let partial = try decoder.push(Data("PS".utf8))
        precondition(partial.isEmpty)
        let truncated = try decoder.push(Data("M1".utf8) + Data(stereo.dropLast()))
        precondition(truncated.isEmpty)
        let block = try decoder.push(Data(stereo.suffix(1)))
        precondition(block == [Data(repeating: 0, count: 960)])
        let fullScale: [UInt8] = [0xff, 0x7f, 0xff, 0x7f]
        let maximum = Data(Array(repeating: fullScale, count: 480).flatMap { $0 })
        let loud = try decoder.push(maximum + maximum)
        precondition(loud.count == 2 && loud[0].prefix(2) == Data([0xff, 0x7f]) && loud[0] == loud[1])
        precondition(AppMicrophoneChannel.endpoint()?.host == "127.0.0.1" && AppMicrophoneChannel.endpoint()?.path == "/__mic")
        var invalid = MicrophonePCM()
        precondition((try? invalid.push(Data("NOPE".utf8))) == nil)

        let suite = "microphone-capture-mode"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        precondition(MicrophoneCaptureMode.remembered(defaults) == .included)
        defaults.set(MicrophoneCaptureMode.reduced.rawValue, forKey: MicrophoneCaptureMode.defaultsKey)
        precondition(MicrophoneCaptureMode.remembered(defaults) == .reduced)
        defaults.set("playback", forKey: MicrophoneCaptureMode.defaultsKey)
        precondition(MicrophoneCaptureMode.remembered(defaults) == .included)
        let session = "0123456789abcdef0123456789abcdef"
        precondition(MicrophoneCaptureMode.recorderArguments(session: session, mode: .included) == session + " mic")
        precondition(MicrophoneCaptureMode.recorderArguments(session: session, mode: .reduced) == session + " voice")
        precondition(MicrophoneCaptureMode.recorderArguments(session: session.uppercased(), mode: .reduced) == nil)
        precondition(MicrophoneCaptureMode.recorderArguments(session: "mic-voice-communication", mode: .reduced) == nil)

        let cache = MicrophonePhone.AdvertisementCache(ttl: 60)
        let endpoint = MicrophonePhone.Address("192.168.1.11", "37001")!
        let t0 = Date(timeIntervalSince1970: 1000)
        precondition(!cache.contains(endpoint, now: t0))
        cache.remember(endpoint, now: t0)
        precondition(cache.contains(endpoint, now: t0.addingTimeInterval(30)))
        precondition(!cache.contains(endpoint, now: t0.addingTimeInterval(61)))
        cache.remember(endpoint, now: t0)
        cache.clear()
        precondition(!cache.contains(endpoint, now: t0))

        // Early probe reply detection requires a complete newline-terminated known status on line 5.
        precondition(!MicrophonePhone.hasCompleteProbeReply("PGT-AN20\n35\nSAMPLE_SERIAL\n\n"))
        precondition(!MicrophonePhone.hasCompleteProbeReply("PGT-AN20\n35\nSAMPLE_SERIAL\n\nResult: Bundle[{phone_station_microphone=ready}]"))
        precondition(MicrophonePhone.hasCompleteProbeReply("PGT-AN20\n35\nSAMPLE_SERIAL\n\nResult: Bundle[{phone_station_microphone=ready}]\n"))
        precondition(MicrophonePhone.hasCompleteProbeReply("PGT-AN20\n35\nSAMPLE_SERIAL\n37001\nResult: Bundle[{phone_station_microphone=paused}]\r\n"))
        precondition(!MicrophonePhone.hasCompleteProbeReply("PGT-AN20\n35\nSAMPLE_SERIAL\n37001\nError while accessing provider\n"))

        // AdvertisementCache.verify deduplicates concurrent in-flight lookups and rejects stale results after clear().
        let dedupCache = MicrophonePhone.AdvertisementCache(ttl: 60)
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let callsLock = NSLock()
        var verifyCalls = 0
        var results: [Bool] = []
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            let ok = dedupCache.verify(endpoint) {
                callsLock.lock(); verifyCalls += 1; callsLock.unlock()
                entered.signal()
                release.wait()
                return true
            }
            callsLock.lock(); results.append(ok); callsLock.unlock()
            group.leave()
        }
        entered.wait()
        group.enter()
        DispatchQueue.global().async {
            let ok = dedupCache.verify(endpoint) {
                callsLock.lock(); verifyCalls += 1; callsLock.unlock()
                return true
            }
            callsLock.lock(); results.append(ok); callsLock.unlock()
            group.leave()
        }
        usleep(50_000)
        release.signal()
        group.wait()
        precondition(verifyCalls == 1 && results == [true, true], "concurrent verifications must share one lookup")
        precondition(dedupCache.contains(endpoint))

        // Clearing during an in-flight verification prevents caching stale results.
        dedupCache.clear()
        let enteredStale = DispatchSemaphore(value: 0)
        let releaseStale = DispatchSemaphore(value: 0)
        var staleResult = true
        group.enter()
        DispatchQueue.global().async {
            staleResult = dedupCache.verify(endpoint) {
                enteredStale.signal()
                releaseStale.wait()
                return true
            }
            group.leave()
        }
        enteredStale.wait()
        dedupCache.clear()
        releaseStale.signal()
        group.wait()
        precondition(!staleResult && !dedupCache.contains(endpoint), "clear() must discard in-flight verification result")

        // Single-process agent error mapping, phone ID validation, and fast-start command generation.
        precondition(MicrophonePhone.parseAgentError("disabled") == .disabled)
        precondition(MicrophonePhone.parseAgentError("paused") == .paused)
        precondition(MicrophonePhone.parseAgentError("muted") == .muted)
        precondition(MicrophonePhone.parseAgentError("busy") == .inUse)
        precondition(MicrophonePhone.parseAgentError("wireless") == .wireless)
        precondition(MicrophonePhone.parseAgentError("unsupported") == .unsupported)
        precondition(MicrophonePhone.parseAgentError("updatePhone") == .updatePhone)
        precondition(MicrophonePhone.parseAgentError("otherPhone") == .otherPhone)
        precondition(MicrophonePhone.parseAgentError("unavailable") == .unavailable)
        precondition(MicrophonePhone.parseAgentError("unknown_code") == nil)

        precondition(MicrophonePhone.isValidPhoneID("SAMPLE_SERIAL-1.0"))
        precondition(!MicrophonePhone.isValidPhoneID(""))
        precondition(!MicrophonePhone.isValidPhoneID("unknown"))
        precondition(!MicrophonePhone.isValidPhoneID("bad;id"))

        let fast = MicrophonePhone.FastTarget(
            adb: URL(fileURLWithPath: "/usr/bin/adb"),
            serial: "192.168.1.11:37001",
            address: endpoint,
            agentDirectory: "/data/local/tmp/phone-station-microphone/abcd",
            agentDigest: "abcd"
        )
        let fastCmd = fast.launchCommand(pinnedPhone: nil, session: session, mode: .included)!
        precondition(fastCmd.contains("PGT-AN20|PGT_AN20") && fastCmd.contains("PS_ERR:needPrepare"))
        precondition(fastCmd.contains("exec env CLASSPATH=/data/local/tmp/phone-station-microphone/abcd/mic-agent.dex /system/bin/app_process / MicrophoneAgent \(session) mic"))
        precondition(!fastCmd.contains("PS_ERR:otherPhone"))
        let pinnedCmd = fast.launchCommand(pinnedPhone: "SAMPLE_SERIAL", session: session, mode: .reduced)!
        precondition(pinnedCmd.contains("PS_ERR:otherPhone") && pinnedCmd.contains("MicrophoneAgent \(session) voice"))
        precondition(fast.launchCommand(pinnedPhone: "bad;id", session: session, mode: .included) == nil)
        precondition(fast.launchCommand(pinnedPhone: nil, session: "BAD", mode: .included) == nil)
    }
}
