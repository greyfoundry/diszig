#!/usr/bin/env python3
"""Loopback checks for the optional REST proxy handler.

The Python process owns the HTTP listener. The Zig probe only calls
`proxy.Handler.handle` with an already-parsed request, so this fixture exercises
the transport path without adding a server to the SDK.
"""

import http.server
import json
import pathlib
import subprocess
import sys
import threading

ROOT = pathlib.Path(__file__).resolve().parents[2]
ZIG = "zig"

records = {"requests": []}
extra = {}

USER_JSON = (
    b'{"id":"1","username":"tester","discriminator":"0","public_flags":0,'
    b'"flags":0,"global_name":null}'
)

MESSAGE_JSON = (
    b'{"id":"3","channel_id":"2","type":0,"content":"hello","mentions":[],'
    b'"mention_roles":[],"attachments":[],"embeds":[],'
    b'"timestamp":"2026-01-01T00:00:00Z","edited_timestamp":null,"flags":0,'
    b'"components":[],"author":{"id":"1","username":"tester","discriminator":"0",'
    b'"public_flags":0,"flags":0,"global_name":null},"pinned":false,'
    b'"mention_everyone":false,"tts":false}'
)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def _send(self, status, body=b"", headers=None):
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        if headers:
            for name, value in headers.items():
                self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def _begin(self):
        records["requests"].append(
            (self.path, self.headers.get("Authorization"))
        )
        extra["content_type"] = self.headers.get("Content-Type")
        extra["accept"] = self.headers.get("Accept")
        extra["reason"] = self.headers.get("X-Audit-Log-Reason")

    def _read_body(self):
        length = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(length) if length else b""

    def do_GET(self):
        self._begin()
        if self.path == "/users/@me":
            self._send(200, USER_JSON)
        elif self.path == "/rate":
            self._send(
                429,
                b'{"message":"You are being rate limited.","retry_after":3.0,'
                b'"global":false}',
                headers={
                    "Retry-After": "3",
                    "X-RateLimit-Bucket": "rate-bucket",
                    "X-RateLimit-Remaining": "0",
                    "X-RateLimit-Reset-After": "3",
                },
            )
        else:
            self._send(404, b'{"message":"Not Found","code":0}')

    def do_POST(self):
        self._begin()
        body = self._read_body()
        if self.path == "/channels/2/messages":
            extra["body"] = body
            self._send(200, MESSAGE_JSON)
        else:
            self._send(404, b'{"message":"Not Found","code":0}')


def start():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, server.server_address[1], thread


def find_probe():
    if len(sys.argv) > 1:
        return pathlib.Path(sys.argv[1])
    name = "proxy_probe.exe" if sys.platform == "win32" else "proxy_probe"
    probe = ROOT / "zig-out" / "bin" / name
    if not probe.exists():
        subprocess.run(
            [ZIG, "build", "proxy-probe"], cwd=ROOT, check=True, capture_output=True
        )
    return probe


def run(probe, mode, port):
    result = subprocess.run(
        [str(probe), mode, str(port)],
        text=True,
        capture_output=True,
        timeout=20,
    )
    return result


def main():
    probe = find_probe()
    server, port, thread = start()
    failures = []
    try:
        records["requests"] = []
        extra.clear()
        result = run(probe, "safe-get", port)
        if result.returncode != 0 or "status=200" not in result.stdout:
            failures.append("safe-get")
        if records["requests"] != [("/users/@me", "Bot proxy-token")]:
            failures.append("safe-get-upstream")
        if extra.get("accept") != "application/json":
            failures.append("safe-get-accept")

        records["requests"] = []
        extra.clear()
        result = run(probe, "write", port)
        if result.returncode != 0 or "status=200" not in result.stdout:
            failures.append("write")
        if records["requests"] != [("/channels/2/messages", "Bot proxy-token")]:
            failures.append("write-upstream")
        if extra.get("content_type") != "application/json":
            failures.append("write-content-type")
        if extra.get("reason") != "cleanup":
            failures.append("write-audit-reason")
        try:
            body = json.loads(extra.get("body") or b"{}")
        except ValueError:
            body = {}
        if body.get("content") != "hello":
            failures.append("write-body")

        records["requests"] = []
        extra.clear()
        result = run(probe, "ratelimit", port)
        if result.returncode != 0 or "status=429 retry=3" not in result.stdout:
            failures.append("ratelimit")
        if len(records["requests"]) != 1:
            failures.append("ratelimit-upstream")

        records["requests"] = []
        extra.clear()
        result = run(probe, "timeout", port)
        if result.returncode != 0 or "status=504" not in result.stdout:
            failures.append("timeout")
        if "timed out" not in result.stdout:
            failures.append("timeout-body")
        if len(records["requests"]) != 1:
            failures.append("timeout-upstream")

        records["requests"] = []
        extra.clear()
        result = run(probe, "negatives", port)
        if result.returncode != 0 or "negatives=ok" not in result.stdout:
            failures.append("negatives")
        if records["requests"]:
            failures.append("negatives-upstream")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)

    if failures:
        print("proxy fixture failures:", ", ".join(failures))
        return 1
    print("proxy fixture: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
