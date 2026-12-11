import Foundation
import Darwin

@main enum StationRunnerTest {
    static func main() throws {
        let ordinary = StationRunner.capture(URL(fileURLWithPath: "/bin/sh"), ["-c", "printf ok; exit 7"])
        precondition(ordinary.code == 7 && ordinary.output == "ok" && !ordinary.timedOut)
        let payload = Data(repeating: 65, count: 1024 * 1024)
        let copy = StationRunner.capture(URL(fileURLWithPath: "/usr/bin/wc"), ["-c"], input: payload)
        precondition(copy.succeeded && Int(copy.output) == payload.count)
        let refuses = StationRunner.capture(URL(fileURLWithPath: "/bin/sh"), ["-c", "exec 0<&-; sleep 0.05; exit 0"], timeoutMs: 1500, input: payload)
        precondition(refuses.succeeded, "early stdin close must not send SIGPIPE to the app")
        let start = Date()
        let blocked = StationRunner.capture(URL(fileURLWithPath: "/bin/sleep"), ["20"], timeoutMs: 250, terminateGraceMs: 200, input: payload)
        precondition(blocked.timedOut && Date().timeIntervalSince(start) < 3, "stdin must not defeat timeout")

        let unrelated = Process()
        unrelated.executableURL = URL(fileURLWithPath: "/bin/sleep")
        unrelated.arguments = ["30"]
        try unrelated.run()
        defer { unrelated.terminate(); unrelated.waitUntilExit() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = StationRunner.capture(URL(fileURLWithPath: "/bin/sh"),
            ["-c", "sh -c 'trap \"\" TERM; echo $$ > \"$1\"; while :; do sleep 0.2; done' child \"$1\" & wait", "parent", file.path], timeoutMs: 250, terminateGraceMs: 200)
        precondition(result.timedOut)
        let child = Int32(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        defer { if kill(child, 0) == 0 { kill(child, SIGKILL) } }
        for _ in 0..<100 {
            if kill(child, 0) != 0 { break }
            usleep(20_000)
        }
        precondition(kill(child, 0) != 0, "TERM-resistant descendant survived timeout")
        precondition(unrelated.isRunning, "timeout touched an unrelated process")
        if (ProcessInfo.processInfo.environment["ADB_MDNS"] ?? "").isEmpty {
            precondition(StationRunner.environment["ADB_MDNS"] == "0",
                         "adb started by the app must not run the mDNS parser that aborts on spaced instance names")
        }
        if (ProcessInfo.processInfo.environment["ADB_MDNS_AUTO_CONNECT"] ?? "").isEmpty {
            precondition(StationRunner.environment["ADB_MDNS_AUTO_CONNECT"] == "0",
                         "adb started by the app must not auto-connect beside connect.sh")
        }

        // captureUntil returns as soon as stopWhen matches, without waiting for child teardown.
        let earlyStart = Date()
        let early = StationRunner.captureUntil(
            URL(fileURLWithPath: "/bin/sh"),
            ["-c", "printf 'line1\\nREADY\\n'; sleep 0.8"],
            timeoutMs: 1500, cleanupGraceMs: 300, terminateGraceMs: 200
        ) { $0.contains("READY\n") }
        precondition(early.succeeded && early.output == "line1\nREADY", "captureUntil should return matched output")
        precondition(Date().timeIntervalSince(earlyStart) < 0.5, "captureUntil waited for slow child exit")

        // captureUntil returns full output and exit code when stopWhen never matches.
        let unmatched = StationRunner.captureUntil(
            URL(fileURLWithPath: "/bin/sh"),
            ["-c", "printf 'err1\\nerr2\\n'; exit 5"],
            timeoutMs: 1500
        ) { $0.contains("READY\n") }
        precondition(unmatched.code == 5 && !unmatched.timedOut && unmatched.output == "err1\nerr2",
                     "captureUntil should preserve exit code and output on EOF")

        // captureUntil cleans up a child that hangs past the cleanup deadline after early return.
        let hungFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: hungFile) }
        let hung = StationRunner.captureUntil(
            URL(fileURLWithPath: "/bin/sh"),
            ["-c", "echo $$ > \"$1\"; printf 'READY\\n'; sleep 20", "hung", hungFile.path],
            timeoutMs: 250, cleanupGraceMs: 250, terminateGraceMs: 200
        ) { $0.contains("READY\n") }
        precondition(hung.succeeded)
        let hungPid = Int32(try String(contentsOf: hungFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        defer { if kill(hungPid, 0) == 0 { kill(hungPid, SIGKILL) } }
        for _ in 0..<150 {
            if kill(hungPid, 0) != 0 { break }
            usleep(20_000)
        }
        precondition(kill(hungPid, 0) != 0, "captureUntil must clean up hung child after cleanup deadline")

        // captureUntil times out and kills process when neither stopWhen nor EOF arrives.
        let timeoutStart = Date()
        let timedOut = StationRunner.captureUntil(
            URL(fileURLWithPath: "/bin/sh"),
            ["-c", "printf 'partial'; sleep 20"],
            timeoutMs: 250, terminateGraceMs: 200
        ) { $0.contains("READY\n") }
        precondition(timedOut.timedOut && Date().timeIntervalSince(timeoutStart) < 3, "captureUntil must enforce timeout")

        // StationText.reason ignores normal INFO diagnostic lines such as scrcpy texture output.
        precondition(StationText.reason("INFO: scrcpy 5.0.1\nINFO: Texture: 1312x2848", fallback: "投屏已结束。") == "投屏已结束。",
                     "INFO diagnostic lines must not replace the fallback notice")
        precondition(StationText.reason("INFO: Texture: 1312x2848\nERROR: Device disconnected", fallback: "投屏已结束。") == "ERROR: Device disconnected",
                     "explicit error line should still be surfaced")

        print("StationRunnerTest ok")
    }
}
