#!/usr/bin/env python3
"""Loopback saturation fixture for the owned Client dispatch worker.

The probe handles a 150ms dispatch on its worker while continuing to pump the
Gateway. The server sends Hello, identifies, sends the slow dispatch and counts
heartbeats. A passing run proves heartbeats continue while a handler is slow and
the worker eventually finishes the handler.
"""

from __future__ import annotations

import json
import pathlib
import socket
import subprocess
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "gateway"))
from ws_support import frame, handshake, read_frame  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXE = ROOT / "zig-out" / "bin" / (
    "client_runtime_probe.exe" if sys.platform == "win32" else "client_runtime_probe"
)


def main() -> int:
    if not EXE.is_file():
        print(f"FAIL: missing probe {EXE}")
        return 1
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    listener.settimeout(5)
    port = listener.getsockname()[1]
    process = subprocess.Popen(
        [str(EXE), str(port)],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    heartbeats = 0
    seen = []
    try:
        conn, _ = listener.accept()
        conn.settimeout(1)
        try:
            handshake(conn)
            conn.sendall(frame(1, json.dumps({"op": 10, "d": {"heartbeat_interval": 200}}).encode()))
            while True:
                opcode, data = read_frame(conn)
                seen.append((opcode, data[:80]))
                if opcode == 1 and b'"op":2' in data:
                    break
            conn.sendall(frame(1, b'{"op":0,"t":"SLOW","s":1,"d":{}}'))
            deadline = time.monotonic() + 1.5
            while time.monotonic() < deadline:
                try:
                    opcode, data = read_frame(conn)
                except socket.timeout:
                    continue
                except ConnectionError:
                    break
                seen.append((opcode, data[:80]))
                if opcode == 1 and b'"op":1' in data:
                    heartbeats += 1
                    conn.sendall(frame(1, b'{"op":11}'))
        except (ConnectionError, socket.timeout, ValueError) as exc:
            process.kill()
            out, err = process.communicate(timeout=5)
            print(f"FAIL: fixture error: {exc}; out={out.strip()} err={err.strip()}")
            return 1
        finally:
            conn.close()
    finally:
        listener.close()
    try:
        out, err = process.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        process.kill()
        out, err = process.communicate()
        print(f"FAIL: probe timed out; out={out.strip()} err={err.strip()}")
        return 1
    print(out.strip())
    if process.returncode != 0:
        print(f"FAIL: probe exit {process.returncode}: {err.strip()}")
        return 1
    if "finished=yes" not in out:
        print("FAIL: slow handler did not finish")
        return 1
    if heartbeats < 2:
        print(f"FAIL: only {heartbeats} heartbeats while the handler was slow; seen={seen}")
        return 1
    print("PASS: heartbeats continued during a slow handler")
    return 0


if __name__ == "__main__":
    sys.exit(main())
