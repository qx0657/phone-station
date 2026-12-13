import Foundation

@main
enum FileDropTest {
    static func main() {
        let current = "/storage/emulated/0/Download"
        let folder = current + "/盒"
        let parent = "/storage/emulated/0"
        precondition(FileDrop.destination(current: current, rowPath: nil, rowIsDirectory: false, rowIsParent: false) == current)
        precondition(FileDrop.destination(current: current, rowPath: folder, rowIsDirectory: true, rowIsParent: false) == folder)
        precondition(FileDrop.destination(current: current, rowPath: current + "/a.jpg", rowIsDirectory: false, rowIsParent: false) == current)
        precondition(FileDrop.destination(current: current, rowPath: parent, rowIsDirectory: true, rowIsParent: true) == parent)
        precondition(FileDrop.destination(current: "/storage/emulated/0/Android", rowPath: nil, rowIsDirectory: false, rowIsParent: false) == nil)
        precondition(FileDrop.uploadNames(["a.jpg", ".DS_Store", "._a.jpg", "b.part", ".sb-temp", "c.txt"]) == ["a.jpg", "c.txt"])
        precondition(FinderJunk.ignored(".DS_Store"))
        precondition(FinderJunk.ignored("._hidden"))
        precondition(FinderJunk.ignored("photo.jpg.download"))
        precondition(FinderJunk.ignored("photo.crdownload"))
        precondition(FinderJunk.ignored(".localized"))
        precondition(!FinderJunk.ignored("摩的师傅二维码.jpg"))
        let ordered = ["..", "盒", "a.jpg", "b.jpg"]
        precondition(FileDrop.draggedIDs(anchor: "a.jpg", selected: ["a.jpg", "b.jpg"], ordered: ordered) == ["a.jpg", "b.jpg"])
        precondition(FileDrop.draggedIDs(anchor: "盒", selected: ["a.jpg"], ordered: ordered) == ["盒"])
        precondition(FileDrop.draggedIDs(anchor: "..", selected: [".."], ordered: ordered).isEmpty)
        let inbox = "/Users/glow/Downloads/手机工位"
        precondition(FileDrop.side(path: inbox + "/a.txt", inboxRoot: inbox) == .macInbox)
        precondition(FileDrop.side(path: inbox, inboxRoot: inbox) == .macInbox)
        precondition(FileDrop.side(path: "/Users/glow/Desktop/a.txt", inboxRoot: inbox) == .finder)
        precondition(FileDrop.sameParent([inbox + "/a.txt", inbox + "/b.txt"], folder: inbox))
        precondition(!FileDrop.sameParent([inbox + "/盒/a.txt"], folder: inbox))
        precondition(!FileDrop.sameParent([], folder: inbox))
        precondition(FileDrop.effect(from: .finder, onto: .phone, modifiers: []) == .copy)
        precondition(FileDrop.effect(from: .finder, onto: .phone, modifiers: .command) == .move)
        precondition(FileDrop.effect(from: .macInbox, onto: .phone, modifiers: []) == .copy)
        precondition(FileDrop.effect(from: .macInbox, onto: .phone, modifiers: .command) == .move)
        precondition(FileDrop.effect(from: .macInbox, onto: .macInbox, modifiers: []) == .move)
        precondition(FileDrop.effect(from: .macInbox, onto: .macInbox, modifiers: .option) == .copy)
        precondition(FileDrop.effect(from: .macInbox, onto: .macInbox, modifiers: [.option, .command]) == .copy)
        precondition(FileDrop.effect(from: .phone, onto: .macInbox, modifiers: []) == .copy)
        precondition(FileDrop.effect(from: .phone, onto: .macInbox, modifiers: .command) == .move)
        precondition(FileDrop.effect(from: .phone, onto: .phone, modifiers: .option) == .move)
        precondition(FileDrop.effect(from: .finder, onto: .macInbox, modifiers: []) == nil)
        precondition(FileDrop.segmentTarget(index: 0, source: .finder) == .phone)
        precondition(FileDrop.segmentTarget(index: 0, source: .macInbox) == .phone)
        precondition(FileDrop.segmentTarget(index: 0, source: .phone) == nil)
        precondition(FileDrop.segmentTarget(index: 1, source: .phone) == .macInbox)
        precondition(FileDrop.segmentTarget(index: 1, source: .finder) == nil)
        precondition(FileDrop.segmentTarget(index: 2, source: .phone) == nil)
        precondition(FileDrop.segmentIndex(x: 10, widths: [40, 50, 30]) == 0)
        precondition(FileDrop.segmentIndex(x: 40, widths: [40, 50, 30]) == 1)
        precondition(FileDrop.segmentIndex(x: 100, widths: [40, 50, 30]) == 2)
        precondition(FileDrop.segmentIndex(x: 120, widths: [40, 50, 30]) == nil)
        precondition(FileDrop.dragSource(hasPhone: true, hasInbox: true, urls: [], inboxRoot: inbox) == .phone)
        precondition(FileDrop.dragSource(hasPhone: false, hasInbox: true, urls: [URL(fileURLWithPath: "/tmp/a")], inboxRoot: inbox) == .macInbox)
        precondition(FileDrop.dragSource(hasPhone: false, hasInbox: false, urls: [URL(fileURLWithPath: inbox + "/a.txt")], inboxRoot: inbox) == .macInbox)
        precondition(FileDrop.dragSource(hasPhone: false, hasInbox: false, urls: [URL(fileURLWithPath: "/tmp/a")], inboxRoot: inbox) == .finder)
        let probeDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ps-path-probe-" + UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: probeDirectory, withIntermediateDirectories: true)
        let probe = probeDirectory.appendingPathComponent("a.txt")
        try! Data("x".utf8).write(to: probe)
        let spelled = probe.path
        let prefixed = spelled.hasPrefix("/private/") ? spelled : "/private" + spelled
        precondition(FileManager.default.fileExists(atPath: prefixed))
        precondition(FileDrop.sameFilePath(spelled) == FileDrop.sameFilePath(prefixed))
        precondition(FileDrop.sameFilePath(spelled) == FileDrop.sameFilePath(URL(fileURLWithPath: prefixed).path))
        try! FileManager.default.removeItem(at: probeDirectory)
        print("FileDropTest ok")
    }
}
