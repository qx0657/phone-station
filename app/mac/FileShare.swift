import Foundation

/// 拖放和分享的路径规则，与 `lib/link/share.go` 一致。发送走网关的 `/v2/share`。
enum FileShare {
    static let phoneHome = "/storage/emulated/0"
    /// 分享头里的长度是有符号 32 位。超过这个字段的文件不送。
    static let maxShareBytes: Int64 = (1 << 31) - 1
    /// Matches FileOps.DIR_BROWSER. One folder open asks for this many rows.
    static let browserPage = 400

    static func shareURL(endpoint: String) -> URL? {
        guard var parts = URLComponents(string: endpoint),
              parts.scheme == "http" || parts.scheme == "https" else { return nil }
        parts.path = "/v2/share"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    static func send(name: String, data: Data, endpoint: String, token: String) async -> Bool {
        guard phoneDownload(name) != nil, Int64(data.count) <= maxShareBytes, shareText(name),
              let url = shareURL(endpoint: endpoint), !token.isEmpty else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(name, forHTTPHeaderField: "Phone-Station-Name")
        request.httpBody = data
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 204
        } catch {
            return false
        }
    }

    static func uploadRequest(name: String, size: Int64, endpoint: String, token: String) -> URLRequest? {
        guard size >= 0, size <= maxShareBytes, phoneDownload(name) != nil, shareText(name),
              let url = shareURL(endpoint: endpoint), !token.isEmpty else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(name, forHTTPHeaderField: "Phone-Station-Name")
        request.setValue(String(size), forHTTPHeaderField: "Content-Length")
        request.timeoutInterval = 30 * 60
        return request
    }

    /// Pull one phone file, including one larger than 8 MiB, on the share stream.
    static func pullRequest(path: String, size: Int64, endpoint: String, token: String) -> URLRequest? {
        guard size >= 0, size <= maxShareBytes, browseAllowed(path),
              let url = shareURL(endpoint: endpoint), !token.isEmpty else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(path, forHTTPHeaderField: "Phone-Station-Path")
        request.timeoutInterval = 30 * 60
        return request
    }

    static func shareText(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            return value >= 0x20 && value <= 0x7e && scalar != "\"" && scalar != "\\"
        }
    }

    static let stationFolder = "手机工位"

    static func phoneDownload(_ name: String) -> String? {
        guard fileName(name) else { return nil }
        return phoneHome + "/Download/" + stationFolder + "/" + name
    }

    /// 文件页能进入的共享存储路径。Android 整棵目录和回收站没有浏览入口。
    static func browseAllowed(_ path: String) -> Bool {
        if path.isEmpty || path.contains("\0") || path.contains("\\") { return false }
        let normal = (path as NSString).standardizingPath
        if normal == phoneHome { return true }
        guard normal.hasPrefix(phoneHome + "/") else { return false }
        let rel = String(normal.dropFirst((phoneHome + "/").count))
        if rel.isEmpty || rel == "Android" || rel.hasPrefix("Android/") { return false }
        if rel == ".phonestation-trash" || rel.hasPrefix(".phonestation-trash/") { return false }
        return true
    }

    static func folderShortcut(_ path: String) -> URL? {
        guard browseAllowed(path), path == (path as NSString).standardizingPath else { return nil }
        var parts = URLComponents()
        parts.scheme = "phonestation"
        parts.host = "folder"
        parts.queryItems = [URLQueryItem(name: "path", value: path)]
        return parts.url
    }

    static func folderFromShortcut(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "phonestation", parts.host == "folder", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.queryItems?.count == 1, let item = parts.queryItems?.first, item.name == "path",
              let path = item.value, folderShortcut(path) != nil else { return nil }
        return path
    }

    static func firstDifference(_ left: String, _ right: String) -> String {
        let a = left.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let b = right.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let count = min(20, max(a.count, b.count))
        for index in 0..<count {
            let one = index < a.count ? a[index] : ""
            let two = index < b.count ? b[index] : ""
            if one != two { return "第 \(index + 1) 行不同" }
        }
        if a.count != b.count { return "行数不同" }
        return "内容相同"
    }

    static func macName(_ phonePath: String) -> String? {
        guard let normal = phoneFile(phonePath) else { return nil }
        return (normal as NSString).lastPathComponent
    }

    private static func fileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }

    private static func phoneFile(_ input: String) -> String? {
        if input.isEmpty || input.contains("\0") || input.contains("\\") { return nil }
        let normal = (input as NSString).standardizingPath
        let prefix = phoneHome + "/"
        guard normal.hasPrefix(prefix), normal != phoneHome else { return nil }
        let rel = String(normal.dropFirst(prefix.count))
        if rel == "Android" || rel.hasPrefix("Android/") { return nil }
        let base = (normal as NSString).lastPathComponent
        if base == "." || base == "/" || base.isEmpty { return nil }
        return normal
    }
}
