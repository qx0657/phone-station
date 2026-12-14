import Foundation

@main
enum CleanProtocolTest {
    @MainActor
    static func main() async {
        rejectAmbiguousPayloads()
        switchStaysOffUnlessExact()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clean-protocol-\(UUID().uuidString)", isDirectory: true)
        await CleanRecoveryFixture.run(folder: folder)
        try? FileManager.default.removeItem(at: folder)
        print("CleanProtocolTest ok")
    }

    private static func rejectAmbiguousPayloads() {
        let base = CleanRecoveryFixture.offer
        precondition(CleanDecoding.offer(base)?.targets.count == 2)
        precondition(CleanDecoding.offer(base.replacingOccurrences(of: "\"estimatedBytes\":4", with: "\"estimatedBytes\":0.0")) == nil)
        precondition(CleanDecoding.offer(base.replacingOccurrences(of: "\"estimatedBytes\":4", with: "\"estimatedBytes\":1e2")) == nil)
        precondition(CleanDecoding.offer(base.replacingOccurrences(of: "\"estimatedBytes\":4", with: "\"estimatedBytes\":true")) == nil)
        precondition(CleanDecoding.offer(base.replacingOccurrences(of: "\"undoable\":false", with: "\"undoable\":0")) == nil)
        let duplicated = base.replacingOccurrences(
            of: #"{"package":"example.second","estimatedBytes":8,"own":false}"#,
            with: #"{"package":"example.first","estimatedBytes":8,"own":false}"#)
        precondition(CleanDecoding.offer(duplicated) == nil, "duplicate package")
        precondition(CleanDecoding.offer(base.replacingOccurrences(of: "\"v\":2", with: "\"v\":2,\"v\":2")) == nil, "duplicate key")
        precondition(CleanDecoding.receipt(CleanRecoveryFixture.partialReceipt)?.state == .partial)
        precondition(CleanDecoding.receipt(CleanRecoveryFixture.partialReceipt.replacingOccurrences(of: "\"code\":\"execution_failed\"", with: "\"code\":\"EXECUTION_FAILED\"")) == nil)
        precondition(CleanDecoding.receipt(CleanRecoveryFixture.partialReceipt.replacingOccurrences(of: ",\"code\":\"execution_failed\"", with: "")) == nil, "failed step needs a code")
        precondition(CleanDecoding.receipt(CleanRecoveryFixture.partialReceipt.replacingOccurrences(of: "\"revision\":3", with: "\"revision\":true")) == nil)
        let contradicted = CleanRecoveryFixture.partialReceipt.replacingOccurrences(of: "\"state\":\"partial\"", with: "\"state\":\"complete\"")
        precondition(CleanDecoding.receipt(contradicted) == nil, "summary must match the items")
        precondition(CleanDecoding.receipt(CleanRecoveryFixture.unknownReceipt)?.state == .unknown)
        precondition(CleanDecoding.receipt(#"{"v":2,"state":"complete","mode":"enhanced","batchId":"22222222222222222222222222222222","revision":1,"updatedAtMs":1,"items":[]}"#) == nil)
    }

    @MainActor
    private static func switchStaysOffUnlessExact() {
        let name = "phone-station-clean-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let missing = CleanSession(folder: root.appendingPathComponent("missing"), defaults: defaults)
        precondition(!missing.batchEnabled && missing.plan == .legacy)
        defaults.set("true", forKey: "cleanBatchEnabled")
        let enabled = CleanSession(folder: root.appendingPathComponent("on"), defaults: defaults)
        precondition(enabled.batchEnabled && enabled.plan == .requireFreshPreview)
        for raw in ["1", "yes", "TRUE", "true "] {
            defaults.set(raw, forKey: "cleanBatchEnabled")
            let session = CleanSession(folder: root.appendingPathComponent(raw), defaults: defaults)
            precondition(!session.batchEnabled && session.plan == .legacy, raw)
        }
        defaults.set(true, forKey: "cleanBatchEnabled")
        let flagged = CleanSession(folder: root.appendingPathComponent("bool"), defaults: defaults)
        precondition(!flagged.batchEnabled && flagged.plan == .legacy, "a non-string value stays off")
    }
}
