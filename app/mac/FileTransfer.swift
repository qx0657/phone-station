import Foundation

/// Phone-to-Mac file body. Files over 8 MiB stay on the file handle in FileDelivery.
enum FileTransfer {
    static let legacyByteLimit: Int64 = 8 << 20

    enum Failure: Error, Equatable, LocalizedError {
        case refused
        case incomplete
        var errorDescription: String? {
            switch self {
            case .refused: return "这个文件不能接收"
            case .incomplete: return "文件已变化或读取不完整，请刷新后再试。"
            }
        }
    }

    static func pull(path: String, size: Int64, endpoint: String, token: String, session: URLSession = .shared) async throws -> Data {
        guard size >= 0, size <= legacyByteLimit else { throw Failure.refused }
        guard let request = FileShare.pullRequest(path: path, size: size, endpoint: endpoint, token: token) else {
            throw Failure.refused
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure.incomplete
        }
        // The directory listing's size is only a hint. A complete body matches the
        // response length even when that hint is stale. A short body still fails.
        if let raw = http.value(forHTTPHeaderField: "Content-Length"), let expected = Int64(raw) {
            guard Int64(data.count) == expected else { throw Failure.incomplete }
        }
        return data
    }
}

/// Photo originals use the same share stream as a file-page send.
enum PhotoOriginal {
    static func pull(path: String, size: Int64, endpoint: String, token: String, session: URLSession = .shared) async throws -> Data {
        try await FileTransfer.pull(path: path, size: size, endpoint: endpoint, token: token, session: session)
    }
}

/// Follow a directory listing until the phone says the page is complete.
enum DirectoryPages {
    static func collect(page: (_ offset: Int) async throws -> [String: Any],
                        onPage: (([[String: Any]]) -> Void)? = nil) async throws -> [[String: Any]] {
        var offset = 0
        var rows: [[String: Any]] = []
        var hops = 0
        while hops < 4096 {
            hops += 1
            let reply = try await page(offset)
            rows.append(contentsOf: reply["entries"] as? [[String: Any]] ?? [])
            onPage?(rows)
            guard reply["hasMore"] as? Bool == true,
                  let next = (reply["continuation"] as? NSNumber)?.intValue, next > offset else { return rows }
            offset = next
        }
        return rows
    }
}
