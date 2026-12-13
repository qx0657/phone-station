import Foundation

/// One directory listing for the file page and the Finder volume.
enum PhoneDirectory {
    static func list(folder: String, serial: String?, endpoint: AdbDeviceStream.Endpoint?,
                     page: @escaping (_ offset: Int) async throws -> [String: Any],
                     reveal: (([PhoneEntry]) -> Void)? = nil) async throws -> [PhoneEntry] {
        if let serial, let endpoint {
            do {
                let listed = try await AdbDirectory.list(serial: serial, path: folder, endpoint: endpoint) { rows in
                    reveal?(PhoneEntry.syncEntries(rows, at: folder))
                }
                return PhoneEntry.syncEntries(listed, at: folder)
            } catch is CancellationError {
                throw CancellationError()
            } catch AdbDirectory.Failure.tooBig {
                throw AdbDirectory.Failure.tooBig
            } catch {
                // The sync service can be missing. The file channel still lists the folder.
            }
        }
        let entries = try await DirectoryPages.collect { offset in
            let reply = try await page(offset)
            try Task.checkCancellation()
            return reply
        } onPage: { rows in
            if let listed = try? PhoneEntry.listing(["path": folder, "entries": rows], at: folder) {
                reveal?(listed)
            }
        }
        return try PhoneEntry.listing(["path": folder, "entries": entries], at: folder)
    }
}
