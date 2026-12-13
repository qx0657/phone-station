"""Loopback-only Chat Completions fixture for the Swift client tests."""
import base64
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path != "/v1/models":
            self.send_error(404)
            return
        auth = self.headers.get("Authorization")
        if auth == "Bearer reject-models":
            payload = json.dumps({"error": {"message": "invalid api key", "type": "authentication_error"}}).encode()
            self.send_json(401, payload)
            return
        if auth == "Bearer redirect-models":
            self.send_response(307)
            self.send_header("Location", "/unexpected")
            self.end_headers()
            return
        if auth == "Bearer empty-models":
            self.send_json(200, b'{"data":[]}')
            return
        rows = [
            {"id": " gemma "},
            {"id": ""},
            {"id": "gemma"},
            {"id": "llama"},
            {"name": "skip"},
        ]
        if auth == "Bearer fixture-key":
            rows.append({"id": "authed"})
        self.send_json(200, json.dumps({"object": "list", "data": rows}).encode())

    def send_json(self, status, payload):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        try:
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.path == "/v1/chat/completions" and set(body) == {"model", "messages"}
        model = body["model"]
        if model == "unauthorized":
            self.send_error(401)
            return
        if model == "rejected":
            payload = json.dumps({"error": {"message": "invalid api key", "type": "authentication_error"}}).encode()
            self.send_response(401)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            try:
                self.wfile.write(payload)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if model == "redirect":
            self.send_response(307)
            self.send_header("Location", "/unexpected")
            self.end_headers()
            return
        if model == "slow":
            time.sleep(5)
        content = "OK"
        messages = body["messages"]
        if model == "ok":
            assert self.headers["Authorization"] == "Bearer fixture-key"
            assert messages == [{"role": "user", "content": "OK?"}]
        else:
            assert self.headers.get("Authorization") is None
        if model == "groups":
            apps = json.loads(messages[-1]["content"])
            assert 0 < len(apps) <= 32
            assert all(set(app) == {"label", "package", "system"} for app in apps)
            assert all(not app["system"] and app["package"].startswith("pkg") for app in apps)
            first, last = apps[0]["package"], apps[-1]["package"]
            foreign = "pkg32" if first == "pkg0" else "pkg0"
            rows = [
                {"name": "购物", "packages": [foreign, "not.installed"]},
                {"name": "工具", "packages": [first, first, last]},
            ]
            if len(apps) > 4:
                rows.extend([
                    {"name": "云端硬盘", "packages": [apps[1]["package"]]},
                    {"name": "未分组", "packages": [apps[2]["package"]]},
                    {"name": "视频", "packages": [apps[3]["package"]]},
                    {"name": "音乐音频", "packages": [apps[3]["package"]]},
                ])
            content = json.dumps({"groups": rows}, ensure_ascii=False)
        if model == "ai-group":
            system = messages[0]["content"]
            assert messages[0]["role"] == "system"
            assert "社交通讯、人工智能、购物" in system
            assert "修图、剪辑、支付和系统助手不是人工智能。" in system
            apps = json.loads(messages[-1]["content"])
            content = json.dumps({"groups": [
                {"name": "人工智能", "packages": [apps[0]["package"]]},
                {"name": "云端模型", "packages": [apps[1]["package"]]},
            ]}, ensure_ascii=False)
        if model == "photos":
            parts = messages[-1]["content"]
            ids = [p["text"] for p in parts[1::2]]
            images = [p["image_url"]["url"] for p in parts[2::2]]
            assert 0 < len(ids) == len(images) <= 4
            assert all(i.startswith("p") and i[1:].isdigit() for i in ids)
            assert all(base64.b64decode(i.split(",", 1)[1]) == b"fixture pixels" for i in images)
            content = json.dumps({"suggestions": [
                {"kind": "delete", "ids": ids, "reason": "invalid category"},
                {"kind": "similar", "ids": [ids[0], ids[0], "not-sent"], "reason": "too few"},
                {"kind": "blurry", "ids": ids, "reason": ""},
                {"kind": "similar", "ids": [*ids[:2], "not-sent"], "reason": "Matching frames"},
                {"kind": "blurry", "ids": [ids[1], ids[-1]], "reason": "Soft edges"},
            ]})
        if model == "bad-content":
            content = "not a JSON suggestion"
        reply = {"choices": [{"message": {"content": content}, "extra": True}], "vendor_extra": 123}
        payload = b"not JSON" if model == "bad-envelope" else json.dumps(reply).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        try:
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        print(server.server_port, flush=True)
        server.serve_forever()
