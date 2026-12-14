import Foundation

private final class SharePullStub: URLProtocol {
    static var request: URLRequest?
    static var body = Data()
    static var status = 200
    static var contentLength: String?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.request = request
        var headers = ["Content-Type": "application/octet-stream"]
        if let contentLength = Self.contentLength { headers["Content-Length"] = contentLength }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
enum FileTransferTest {
    static func main() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { try await run() }
            catch { fatalError(String(describing: error)) }
            done.signal()
        }
        while done.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }

    private static func run() async throws {
        let wide = 8 * 1024 * 1024 + 1
        let path = "/storage/emulated/0/DCIM/Camera/wide.jpg"
        let endpoint = "http://127.0.0.1:18765/mcp"
        let request = FileShare.pullRequest(path: path, size: Int64(wide), endpoint: endpoint, token: "t")
        precondition(request?.httpMethod == "GET")
        precondition(request?.url?.path == "/v2/share")
        precondition(request?.value(forHTTPHeaderField: "Phone-Station-Path") == path)
        precondition(request?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        precondition(request?.url?.absoluteString.contains("files_read") != true)
        precondition(FileShare.pullRequest(path: path, size: FileShare.maxShareBytes + 1, endpoint: endpoint, token: "t") == nil)
        precondition(FileShare.pullRequest(path: "/storage/emulated/0/Android/data/a.jpg", size: 1, endpoint: endpoint, token: "t") == nil)

        SharePullStub.body = Data(repeating: 7, count: wide)
        SharePullStub.request = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SharePullStub.self]
        let session = URLSession(configuration: config)
        do {
            _ = try await FileTransfer.pull(path: path, size: Int64(wide), endpoint: endpoint, token: "t", session: session)
            fatalError("wide body was accepted")
        } catch let error as FileTransfer.Failure {
            precondition(error == .refused)
            precondition(error.localizedDescription == "这个文件不能接收")
        }
        precondition(SharePullStub.request == nil, "wide pull must not start a request")
        do {
            _ = try await PhotoOriginal.pull(path: path, size: Int64(wide), endpoint: endpoint, token: "t", session: session)
            fatalError("wide photo was accepted")
        } catch let error as FileTransfer.Failure {
            precondition(error == .refused)
        }
        precondition(SharePullStub.request == nil)

        let small = Data("jpeg".utf8)
        SharePullStub.body = small
        SharePullStub.contentLength = "4"
        let file = try await FileTransfer.pull(path: path, size: 4, endpoint: endpoint, token: "t", session: session)
        precondition(file == small)
        precondition(SharePullStub.request?.httpMethod == "GET")
        precondition(SharePullStub.request?.url?.path == "/v2/share")
        precondition(SharePullStub.request?.value(forHTTPHeaderField: "Phone-Station-Path") == path)
        let photo = try await PhotoOriginal.pull(path: path, size: 4, endpoint: endpoint, token: "t", session: session)
        precondition(photo == file)

        // A stale directory size is not a failed read when the body is complete.
        SharePullStub.body = Data("jpeg".utf8)
        SharePullStub.contentLength = "4"
        let stale = try await FileTransfer.pull(path: path, size: 99, endpoint: endpoint, token: "t", session: session)
        precondition(stale == Data("jpeg".utf8))

        // A body shorter than the stated length is still incomplete.
        SharePullStub.body = Data("no".utf8)
        SharePullStub.contentLength = "4"
        do {
            _ = try await FileTransfer.pull(path: path, size: 4, endpoint: endpoint, token: "t", session: session)
            fatalError("short read was accepted")
        } catch let error as FileTransfer.Failure {
            precondition(error == .incomplete)
            precondition(error.localizedDescription == "文件已变化或读取不完整，请刷新后再试。")
        }
        SharePullStub.contentLength = nil
        SharePullStub.body = Data()

        var offsets: [Int] = []
        var seen: [Int] = []
        let rows = try await DirectoryPages.collect { offset in
            offsets.append(offset)
            if offset == 0 {
                return ["path": "/storage/emulated/0/Pictures", "entries": [["name": "a.jpg"]], "hasMore": true, "continuation": 48]
            }
            return ["path": "/storage/emulated/0/Pictures", "entries": [["name": "b.jpg"]], "hasMore": false]
        } onPage: { page in
            seen.append(page.count)
        }
        precondition(offsets == [0, 48])
        precondition(seen == [1, 2])
        precondition(rows.count == 2)
        precondition(rows[0]["name"] as? String == "a.jpg")
        precondition(rows[1]["name"] as? String == "b.jpg")
        print("FileTransferTest ok")
    }
}
