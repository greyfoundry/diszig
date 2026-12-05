#!/usr/bin/env python3
"""Loopback Gateway cleanup fixture for Client.init voice failures.

The probe connects to this server, receives Hello, sends Identify and starts the
heartbeat thread. The probe then calls `Client.init` with a failing allocator.
When the failure happens after Identify, the owned Gateway session must join the
heartbeat thread and close the socket. The server verifies Identify was seen and
then EOF; the probe's debug allocator verifies no leak.
"""

from __future__ import annotations

import json
import pathlib
import socket
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "gateway"))
from ws_support import frame, handshake, read_frame  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXE = ROOT / "zig-out" / "bin" / (
    "client_init_probe.exe" if sys.platform == "win32" else "client_init_probe"
)


def listen() -> socket.socket:
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    listener.settimeout(3)
    return listener


def one_case(fail_index: int) -> dict:
    listener = listen()
    port = listener.getsockname()[1]
    process = subprocess.Popen(
        [str(EXE), str(fail_index), str(port)],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    identified = False
    closed = False
    try:
        try:
            conn, _ = listener.accept()
        except socket.timeout:
            process.kill()
            out, err = process.communicate(timeout=5)
            return {"fail": fail_index, "identified": False, "closed": False, "out": out.strip(), "err": err.strip(), "rc": process.returncode}
        conn.settimeout(5)
        try:
            try:
                handshake(conn)
            except (ConnectionError, ValueError):
                out, err = process.communicate(timeout=10)
                return {"fail": fail_index, "identified": False, "closed": False, "out": out.strip(), "err": err.strip(), "rc": process.returncode}
            conn.sendall(frame(1, json.dumps({"op": 10, "d": {"heartbeat_interval": 1000}}).encode()))
            try:
                while True:
                    opcode, data = read_frame(conn)
                    if opcode == 1 and b'"op":2' in data:
                        identified = True
                        break
            except (socket.timeout, ConnectionError):
                # No identify frame arrived within the fixture window.
                identified = False
            if identified:
                try:
                    while True:
                        chunk = conn.recv(4096)
                        if not chunk:
                            closed = True
                            break
                except socket.timeout:
                    closed = False
                except ConnectionError:
                    closed = True
        finally:
            conn.close()
    finally:
        listener.close()
    try:
        out, err = process.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        process.kill()
        out, err = process.communicate()
        return {"fail": fail_index, "identified": identified, "closed": closed, "out": out.strip(), "err": err.strip(), "rc": -1, "timeout": True}
    return {"fail": fail_index, "identified": identified, "closed": closed, "out": out.strip(), "err": err.strip(), "rc": process.returncode}


def main() -> int:
    if not EXE.is_file():
        print(f"FAIL: missing probe {EXE}")
        return 1
    post_identify = 0
    for fail_index in range(1, 401):
        result = one_case(fail_index)
        if not result["identified"]:
            continue
        post_identify += 1
        if result.get("timeout"):
            print(f"FAIL: probe timed out after Identify at fail_index={fail_index}")
            return 1
        if result["out"] == "init-ok":
            # The fail index is beyond every allocation. No further post-
            # Identify OOM cases exist.
            break
        if result["out"] == "oom":
            if result["rc"] != 0:
                print(f"FAIL: leak or nonzero exit at fail_index={fail_index}: rc={result['rc']} err={result['err']}")
                return 1
            if not result["closed"]:
                print(f"FAIL: socket stayed open after post-Identify OOM at fail_index={fail_index}")
                return 1
            print(f"PASS: post-Identify OOM cleaned up at fail_index={fail_index}")
            return 0
    print(f"FAIL: no post-Identify OOM case found ({post_identify} identified cases)")
    return 1


if __name__ == "__main__":
    sys.exit(main())
