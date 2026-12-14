import Foundation

@main
enum InstallCoordinatorTest {
    @MainActor
    static func main() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("install-coordinator-\(UUID().uuidString)", isDirectory: true)
        await InstallRecoveryFixture.run(folder: folder)
        try? FileManager.default.removeItem(at: folder)
        print("InstallCoordinatorTest ok")
    }
}
