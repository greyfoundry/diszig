#!/usr/bin/env python3
"""Run the local Diszig benchmarks with warmup, repetitions and correctness checks.

This script never contacts Discord. It expects `zig build bench` first, then
executes each `zig-out/bin/*_bench` with a wall clock. Results are reported as
median nanoseconds per declared operation; a nonzero exit, missing result line or
zero checksum fails the run.
"""
from __future__ import annotations

import argparse
import json
import os
import platform
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BENCHMARKS = ("dispatch", "rest", "sharding")
REPETITIONS = 3


def executable(name: str) -> Path:
    suffix = ".exe" if os.name == "nt" else ""
    path = ROOT / "zig-out" / "bin" / f"{name}_bench{suffix}"
    if not path.is_file():
        raise SystemExit(f"missing {path}; run `zig build bench` first")
    return path


def run_once(name: str) -> dict[str, float | int]:
    path = executable(name)
    start = time.perf_counter_ns()
    result = subprocess.run([str(path)], capture_output=True, text=True)
    elapsed = time.perf_counter_ns() - start
    if result.returncode != 0:
        raise SystemExit(f"{name} failed: {result.stderr.strip()}")
    line = ""
    for candidate in (result.stderr + result.stdout).splitlines():
        if "ops=" in candidate:
            line = candidate
    if not line:
        raise SystemExit(f"{name} printed no result line")
    fields = {}
    for token in line.split():
        if "=" in token:
            key, value = token.split("=", 1)
            fields[key] = int(value)
    if "ops" not in fields or fields["ops"] <= 0:
        raise SystemExit(f"{name} reported invalid operations: {line}")
    if fields.get("checksum", 0) == 0:
        raise SystemExit(f"{name} correctness checksum is zero: {line}")
    return {
        "ops": fields["ops"],
        "checksum": fields["checksum"],
        "pending": fields.get("pending", 0),
        "dropped": fields.get("dropped", 0),
        "elapsed_ns": elapsed,
        "ns_per_op": elapsed / fields["ops"],
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--json", type=Path, help="write raw results to this path")
    args = parser.parse_args()

    print(f"host={platform.platform()} machine={platform.machine()} cpu={platform.processor() or 'unknown'}")
    print(f"python={platform.python_version()} repetitions={REPETITIONS} (median reported)")
    results = {}
    for name in BENCHMARKS:
        run_once(name)
        runs = [run_once(name) for _ in range(REPETITIONS)]
        medians = {
            key: statistics.median(run[key] for run in runs)
            for key in ("elapsed_ns", "ns_per_op")
        }
        results[name] = {
            "declared_ops": runs[0]["ops"],
            "checksum": runs[0]["checksum"],
            "pending": runs[0]["pending"],
            "dropped": runs[0]["dropped"],
            "runs_ns": [run["elapsed_ns"] for run in runs],
            "median_elapsed_ns": medians["elapsed_ns"],
            "median_ns_per_op": medians["ns_per_op"],
        }
        print(
            f"{name}: ops={runs[0]['ops']} median={medians['elapsed_ns']/1e6:.2f} ms "
            f"ns/op={medians['ns_per_op']:.2f} checksum={runs[0]['checksum']}"
        )

    if args.json:
        args.json.write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
        print(f"raw results written to {args.json}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
