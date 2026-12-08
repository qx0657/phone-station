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
    }
}
