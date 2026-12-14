import Foundation

@main
enum CameraSessionTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let scenes = root.appendingPathComponent("scenes")
        let script = root.appendingPathComponent("obs/camera.lua")
        let control = root.appendingPathComponent("request")
        let status = root.appendingPathComponent("status")
        try CameraOBS.prepare(directory: scenes, script: script, control: control, status: status)
        let file = scenes.appendingPathComponent(CameraOBS.fileName)
        var collection = try read(file)
        expect(collection["name"] as? String == CameraOBS.collection, "collection name")
        expect(collection["AuxAudioDevice1"] == nil, "new collection does not enable a microphone")
        let output = collection["virtual-camera"] as? [String: Any]
        expect(output?["type2"] as? Int == 1 && output?["scene"] as? String == CameraOBS.scene, "fixed virtual camera scene")

        var modules = collection["modules"] as! [String: Any]
        var scripts = modules["scripts-tool"] as! [[String: Any]]
        scripts.append(["path": "/other/keep.lua", "settings": ["keep": true]])
        modules["scripts-tool"] = scripts
        collection["modules"] = modules
        var sources = collection["sources"] as! [[String: Any]]
        sources.append(["id": "screen_capture", "name": "手机工位摄像头画面"])
        sources.append(["id": "color_source_v3", "name": "保留的来源"])
        collection["sources"] = sources
        try write(collection, to: file)
        let replacement = root.appendingPathComponent("new/obs/camera.lua")
        try CameraOBS.prepare(directory: scenes, script: replacement, control: control, status: status)
        collection = try read(file)
        sources = collection["sources"] as! [[String: Any]]
        expect(!sources.contains { $0["name"] as? String == "手机工位摄像头画面" }, "stale camera source removed")
        expect(sources.contains { $0["name"] as? String == "保留的来源" }, "unrelated source preserved")
        modules = collection["modules"] as! [String: Any]
        scripts = modules["scripts-tool"] as! [[String: Any]]
        expect(scripts.count == 2 && scripts.contains { $0["path"] as? String == "/other/keep.lua" }, "other scripts preserved")
        expect(scripts.contains { $0["path"] as? String == replacement.path }, "bridge path updated")

        let originalCollection = collection
        sources = collection["sources"] as! [[String: Any]]
        let sceneIndex = sources.firstIndex { $0["name"] as? String == CameraOBS.scene }!
        var scene = sources[sceneIndex]
        scene["settings"] = ["items": [["name": "保留的来源"]]]
        sources[sceneIndex] = scene
        collection["sources"] = sources
        try write(collection, to: file)
        let beforeExtraSource = try Data(contentsOf: file)
        do {
            try CameraOBS.prepare(directory: scenes, script: script, control: control, status: status)
            fatalError("other scene items must be reviewed")
        } catch is CameraFailure {}
        let afterExtraSource = try Data(contentsOf: file)
        expect(afterExtraSource == beforeExtraSource, "refusal preserves scene items")

        collection = originalCollection
        collection["AuxAudioDevice1"] = ["name": "microphone"]
        try write(collection, to: file)
        let before = try Data(contentsOf: file)
        do {
            try CameraOBS.prepare(directory: scenes, script: script, control: control, status: status)
            fatalError("audio configuration must be reviewed")
        } catch is CameraFailure {}
        let after = try Data(contentsOf: file)
        expect(after == before, "refusal preserves existing collection")

        let collision = root.appendingPathComponent("collision")
        try FileManager.default.createDirectory(at: collision, withIntermediateDirectories: false)
        try write(["name": CameraOBS.collection], to: collision.appendingPathComponent("other.json"))
        do {
            try CameraOBS.prepare(directory: collision, script: script, control: control, status: status)
            fatalError("same-name collection must not be overwritten")
        } catch is CameraFailure {}
        let session = CameraSession()
        session.stop()
        guard case .idle = session.state else { preconditionFailure("stopping an idle camera does not start a capture") }
        session.noteSerial("other-phone")
        guard case .idle = session.state else { preconditionFailure("an idle camera ignores a serial change") }
        precondition(session.notice.isEmpty, "an idle camera does not claim a saved capture")
        let pictures = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        precondition(!pictures.contains { $0.pathExtension == "jpg" }, "accepting camera setup does not save a photo")
        print("CameraSessionTest ok")
    }

    static func read(_ file: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    static func write(_ value: [String: Any], to file: URL) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: file)
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }
}
