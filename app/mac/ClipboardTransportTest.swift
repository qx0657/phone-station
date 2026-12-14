import Foundation

/// Real HTTP queue/timeout regression against a local fixture, never a phone.
@main enum ClipboardTransportTest {
    @MainActor static func main() async throws {
        let mock = Process(), output = Pipe()
        mock.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        mock.arguments = ["python3", "-u", "-c", """
import json, time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    exchanges = 0
    redirected = 0
    deadline = 0
    detached = 0
    def log_message(self, *args): pass
    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        name = request['params']['name']
        if self.path == '/redirected': Handler.redirected += 1
        if name == 'station_test_redirect' and self.path == '/mcp':
            self.send_response(307)
            self.send_header('Location', '/redirected')
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        is_error = False
        if name == 'station_test_plain_error':
            text, is_error = '没有这个文件', True
        elif name == 'station_test_json_error':
            text, is_error = json.dumps({'error': '文件已变化'}), True
        elif name == 'station_test_redirect_count' or self.path == '/redirected':
            text = json.dumps({'redirected': Handler.redirected})
        elif name == 'station_device_status':
            time.sleep(0.75)
            text = json.dumps({'health': {'issues': []}})
        elif name == 'station_test_deadline':
            Handler.deadline += 1
            text = '{}'
        elif name == 'station_test_detached':
            Handler.detached += 1
            text = '{}'
        elif name == 'station_test_seen':
            text = json.dumps({'deadline': Handler.deadline, 'detached': Handler.detached})
        else:
            if name == 'clipboard.exchange': Handler.exchanges += 1
            newer = Handler.exchanges >= 2
            value = {'shared': True, 'automatic': True, 'macOnline': True,
                     'phoneVersion': 'p2' if newer else 'p1', 'sessionId': 'fixture',
                     'phone': {'kind': 'text', 'text': 'fixture-new' if newer else 'fixture-old'}}
            text = json.dumps(value)
        result = {'content': [{'type': 'text', 'text': text}]}
        if is_error:
            result['isError'] = True
        reply = json.dumps({'jsonrpc': '2.0', 'id': request['id'], 'result': result}).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)
server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
"""]
        mock.standardOutput = output
        try mock.run()
        defer { mock.terminate(); mock.waitUntilExit() }
        var port = Data()
        while let byte = try output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([10]) { port.append(byte) }
        let endpoint = "http://127.0.0.1:\(String(data: port, encoding: .utf8)!)/mcp"
        do {
            _ = try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_test_redirect", arguments: [:])
            preconditionFailure("HTTP redirect accepted")
        } catch {}
        let count = try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_test_redirect_count", arguments: [:])
        let redirectInfo = try JSONSerialization.jsonObject(with: count) as! [String: Int]
        precondition(redirectInfo["redirected"] == 0, "redirect must not leak the bearer or replay a mutation")
        do {
            _ = try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_test_plain_error", arguments: [:])
            preconditionFailure("plain tool error accepted")
        } catch {
            precondition(error.localizedDescription == "没有这个文件", "plain tool error lost: \(error.localizedDescription)")
        }
        do {
            _ = try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_test_json_error", arguments: [:])
            preconditionFailure("json tool error accepted")
        } catch {
            precondition(error.localizedDescription == "文件已变化", "json tool error lost: \(error.localizedDescription)")
        }
        for bad in [endpoint + "?token=fixture", endpoint + "#fragment", endpoint.replacingOccurrences(of: "http://", with: "http://user@"),
                    endpoint.replacingOccurrences(of: "http://", with: "https://")] {
            do {
                _ = try await ClipboardRPC.call(endpoint: bad, token: "fixture", name: "station_test_redirect_count", arguments: [:])
                preconditionFailure("invalid MCP endpoint accepted")
            } catch {}
        }
        var local = ClipboardLocalState(count: 1, clip: .empty)
        var writes: [String] = []
        let clipboard = ClipboardSession(startTimer: false, readLocal: { local }, writeLocal: {
            writes.append($0); local.count += 1; local.clip = ClipboardClip(kind: "text", text: $0)
        }, rpcTimeout: 3, slowAfterThreshold: 0.3)
        clipboard.route = { (endpoint, "fixture") }
        clipboard.refresh()
        await waitFor { clipboard.connected }
        var dispatched = false
        let diagnostic = Task {
            try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_device_status",
                arguments: [:], timeout: 3, onStart: { await MainActor.run { dispatched = true } })
        }
        await waitFor { dispatched }
        clipboard.refresh()
        let started = ContinuousClock().now
        do {
            _ = try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_test_deadline",
                                             arguments: [:], timeout: 0.03)
            preconditionFailure("expired queued request was sent")
        } catch {
            precondition(error.localizedDescription == ClipboardRPC.notSentMessage,
                         "deadline error lost: \(error.localizedDescription)")
        }
        precondition(ContinuousClock().now - started < .milliseconds(800), "deadline waited for the holder")
        do {
            _ = try await ClipboardRPC.callDetached(endpoint: endpoint, token: "fixture", name: "station_test_detached",
                                                     arguments: [:], timeout: 0)
            preconditionFailure("detached request without budget was sent")
        } catch {
            precondition(error.localizedDescription == ClipboardRPC.notSentMessage,
                         "detached budget error lost: \(error.localizedDescription)")
        }
        _ = try await diagnostic.value
        await waitFor { writes == ["fixture-new"] }
        precondition(clipboard.connected && clipboard.lastSyncDirection == "手机 → Mac",
                     "queued clipboard exchange with remaining budget must still deliver the new copy")
        let seen = try await ClipboardRPC.call(endpoint: endpoint, token: "fixture", name: "station_test_seen", arguments: [:])
        let counts = try JSONSerialization.jsonObject(with: seen) as! [String: Int]
        precondition(counts["deadline"] == 0 && counts["detached"] == 0, "expired requests reached HTTP: \(counts)")
        print("ClipboardTransportTest passed: deadline expires before send, remaining budget still delivers")
    }
    @MainActor static func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<5000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        preconditionFailure("local transport fixture did not finish")
    }
}
