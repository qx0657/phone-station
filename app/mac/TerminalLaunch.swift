import AppKit
import CoreServices
import Foundation

/// Opens adb shell in the terminal the user chose for Unix executables.
struct TerminalLaunch: Equatable {
    enum Kind: Equatable {
        case appleTerminal
        case iTerm
        case scriptFile
    }

    var bundleID: String
    var name: String
    var kind: Kind

    /// `bundleID` is the Shell-role handler for `public.unix-executable`. Missing or uninstalled means Terminal.
    static func plan(bundleID: String?, name: String?) -> TerminalLaunch {
        let id = bundleID?.isEmpty == false ? bundleID! : "com.apple.Terminal"
        switch id {
        case "com.apple.Terminal":
            return TerminalLaunch(bundleID: id, name: "终端", kind: .appleTerminal)
        case "com.googlecode.iterm2":
            return TerminalLaunch(bundleID: id, name: cleaned(name) ?? "iTerm", kind: .iTerm)
        default:
            return TerminalLaunch(bundleID: id, name: cleaned(name) ?? "终端", kind: .scriptFile)
        }
    }

    static func current() -> TerminalLaunch {
        guard let id = shellHandler(),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return plan(bundleID: "com.apple.Terminal", name: nil)
        }
        return plan(bundleID: id, name: FileManager.default.displayName(atPath: url.path))
    }

    static func command(executable: String, serial: String?) -> String {
        if let serial {
            return "\(shellQuote(executable)) -s \(shellQuote(serial)) shell"
        }
        return shellQuote(executable)
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    var appleScript: String {
        switch kind {
        case .appleTerminal:
            return """
            on run argv
                tell application id "com.apple.Terminal"
                    activate
                    do script item 1 of argv
                end tell
            end run
            """
        case .iTerm:
            return """
            on run argv
                tell application id "com.googlecode.iterm2"
                    activate
                    set created to (create window with default profile)
                    tell current session of created
                        write text item 1 of argv
                    end tell
                end tell
            end run
            """
        case .scriptFile:
            return ""
        }
    }

    /// Hand the command to an app that does not accept Terminal or iTerm events.
    static func openScript(command: String, bundleID: String) -> String? {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return "无法打开终端。"
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("phone-station-shell", isDirectory: true)
        let file = directory.appendingPathComponent("shell-\(UUID().uuidString).command")
        let body = "#!/bin/zsh\ncd \"$HOME\"\nexec \(command)\n"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(body.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        } catch {
            return "无法打开终端。"
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let wait = DispatchSemaphore(value: 0)
        var opened = false
        NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: configuration) { _, error in
            opened = error == nil
            wait.signal()
        }
        if wait.wait(timeout: .now() + 20) == .timedOut {
            return "打开终端超时。"
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
            try? FileManager.default.removeItem(at: file)
        }
        return opened ? nil : "无法打开终端。"
    }

    private static func shellHandler() -> String? {
        let role = LSRolesMask(rawValue: 0x00000008)
        guard let value = LSCopyDefaultRoleHandlerForContentType("public.unix-executable" as NSString, role) else {
            return nil
        }
        return value.takeRetainedValue() as String
    }

    private static func cleaned(_ name: String?) -> String? {
        guard var name, !name.isEmpty else { return nil }
        if name.hasSuffix(".app") { name.removeLast(4) }
        return name.isEmpty ? nil : name
    }
}
