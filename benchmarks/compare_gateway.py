#!/usr/bin/env python3
"""Hosted, offline-workload comparison; only downloads pinned public source.

The peer's Gateway source and MIT licence stay in temporary storage. No peer
build script is executed. Timing includes parsing, fallback and cleanup under
the same compiler, allocator, payloads and optimization mode. A semantic
difference is reported, never hidden to make timing look comparable.
"""
import hashlib
import json
import os
import pathlib
import platform
import statistics
import subprocess
import tempfile
import urllib.request

REVISION = "76f3db93248e886fffadff99fe5967d54fb9f059"
FILES = {
    "src/gateway.zig": "b60fc97318ed6604de3039412e62283ad9ae50c7fcd3162b976f12f343a32bdd",
    "LICENSE": "89e551c32deed063bc78f48054d1f578ee70c5a3de6dff9dbaa2c45e9546aeda",
}


def main():
    if os.environ.get("CI") != "true":
        raise SystemExit("Run this comparison in hosted CI; no local compiler/cache work is needed.")
    with tempfile.TemporaryDirectory(prefix="diszig-parser-", dir=os.environ.get("RUNNER_TEMP")) as temporary:
        root = pathlib.Path(temporary)
        for name, expected in FILES.items():
            url = f"https://raw.githubusercontent.com/luas10c/discord-zig/{REVISION}/{name}"
            with urllib.request.urlopen(url, timeout=30) as response:
                data = response.read(2 * 1024 * 1024 + 1)
            if len(data) > 2 * 1024 * 1024 or hashlib.sha256(data).hexdigest() != expected:
                raise SystemExit(f"Unverified peer input: {name}")
            (root / pathlib.Path(name).name).write_bytes(data)
        result = subprocess.run(["zig", "build", "parser-bench", "-Doptimize=fast", f"-Dparser-peer={root / 'gateway.zig'}", "-j2"], capture_output=True, text=True, timeout=600)
        print(result.stdout, end="")
        print(result.stderr, end="")
        result.check_returncode()
    groups = {}
    for line in (result.stdout + result.stderr).splitlines():
        if not line.startswith("parser="):
            continue
        fields = dict(token.split("=", 1) for token in line.split())
        key = f"{fields['parser']}/case{fields['case']}"
        groups.setdefault(key, []).append({k: int(v) for k, v in fields.items() if k != "parser"})
    if len(groups) != 10 or any(len(trials) != 5 for trials in groups.values()):
        raise SystemExit("Missing comparison trials")
    report = {"host": platform.platform(), "machine": platform.machine(), "cpu": platform.processor(),
              "compiler": subprocess.check_output(["zig", "version"], text=True).strip(), "mode": "ReleaseFast",
              "peer_revision": REVISION, "cases": ["ordinary", "escaped-event", "64KiB-payload", "malformed-json", "trailing-json"], "results": {}}
    for key, trials in groups.items():
        samples = [trial["elapsed_ns"] / trial["ops"] for trial in trials]
        report["results"][key] = {"median_ns_per_op": statistics.median(samples), "min_ns_per_op": min(samples), "max_ns_per_op": max(samples),
                                  "stdev_ns_per_op": statistics.pstdev(samples), "trials": trials}
    print(json.dumps(report, indent=2))
    print("Compare acceptance and fallback semantics before interpreting timing; this is not an end-to-end SDK performance ranking.")


if __name__ == "__main__":
    main()
