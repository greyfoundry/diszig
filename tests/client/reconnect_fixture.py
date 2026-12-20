#!/usr/bin/env python3
"""Loopback evidence for managed recovery, using the existing runtime probe."""
import json
import pathlib
import socket
import struct
import subprocess
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'gateway'))
from ws_support import frame, handshake, read_frame


def accept(listener, interval=10000):
    conn, _ = listener.accept()
    conn.settimeout(8)
    handshake(conn)
    conn.sendall(frame(1, json.dumps({'op': 10, 'd': {'heartbeat_interval': interval}}).encode()))
    return conn


def authentication(conn):
    while True:
        opcode, data = read_frame(conn)
        if opcode == 1:
            payload = json.loads(data)
            if payload['op'] in (2, 6):
                return payload
            if payload['op'] == 1:
                conn.sendall(frame(1, b'{"op":11}'))


def run_case(exe, mode):
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        listener.listen(2)
        listener.settimeout(10)
        port = listener.getsockname()[1]
        process = subprocess.Popen([exe, str(port), mode], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        started = time.monotonic()
        try:
            with accept(listener, 200 if mode == 'zombie' else 10000) as first:
                assert authentication(first)['op'] == 2
                ready = {'op': 0, 't': 'READY', 's': 7, 'd': {
                    'session_id': 'fixture-session', 'resume_gateway_url': f'ws://127.0.0.1:{port}/',
                    'v': 10, 'user': {'id': '1', 'username': 'fixture'}, 'guilds': [], 'application': {'id': '2', 'flags': 0},
                }}
                first.sendall(frame(1, json.dumps(ready).encode()))
                if mode == 'fatal':
                    first.sendall(frame(8, struct.pack('!H', 4014)))
                elif mode in ('reidentify', 'deny'):
                    first.sendall(frame(1, b'{"op":9,"d":false}'))
                elif mode == 'resumable-invalid':
                    first.sendall(frame(1, b'{"op":9,"d":true}'))
                elif mode == 'zombie':
                    # Force an immediate heartbeat; deliberately do not acknowledge it.
                    first.sendall(frame(1, b'{"op":1}'))
                    while True:
                        opcode, _ = read_frame(first)
                        if opcode == 8:
                            break
                else:
                    first.sendall(frame(1, b'{"op":7}'))
                if mode == 'connect-fail':
                    listener.close()
                if mode in ('resume', 'reidentify', 'deny', 'zombie', 'resumable-invalid'):
                    with accept(listener) as second:
                        if mode != 'deny':
                            auth = authentication(second)
                            assert auth['op'] == (2 if mode == 'reidentify' else 6), auth
                            if auth['op'] == 6:
                                assert auth['d']['seq'] == 7 and auth['d']['session_id'] == 'fixture-session'
                            if mode == 'reidentify':
                                assert time.monotonic() - started >= 4.8, 'Identify spacing not enforced'
                            second.sendall(frame(8, struct.pack('!H', 1000)))
                        else:
                            # A refused grant must prevent Identify from reaching the wire.
                            try:
                                opcode, data = read_frame(second)
                            except ConnectionError:
                                pass
                            else:
                                assert opcode == 8, ('Identify sent after denied grant', opcode, data)
            out, err = process.communicate(timeout=15)
            expected = {'fatal': 'FatalGatewayClose', 'deny': 'IdentifyDenied', 'exhausted': 'RecoveryExhausted', 'connect-fail': 'RecoveryExhausted'}.get(mode, 'stopped')
            assert process.returncode == 0 and f'outcome={expected}' in out, (mode, out, err)
            count = 2 if mode in ('reidentify', 'deny') else 1
            assert f'identifies={count}' in out, (mode, out)
            if mode == 'cancel':
                assert time.monotonic() - started < 3, 'backoff cancellation was delayed'
            print(f'PASS: managed reconnect {mode}: {out.strip()}')
        except Exception:
            if process.poll() is None:
                process.kill()
            out, err = process.communicate(timeout=5)
            print(f'FAIL: managed reconnect {mode}: stdout={out!r} stderr={err!r}', flush=True)
            raise
        finally:
            if process.poll() is None:
                process.kill()
                process.communicate()


if __name__ == '__main__':
    for case in ('resume', 'reidentify', 'fatal', 'deny', 'cancel', 'exhausted', 'zombie', 'resumable-invalid', 'connect-fail'):
        run_case(sys.argv[1], case)
