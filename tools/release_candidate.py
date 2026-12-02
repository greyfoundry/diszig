#!/usr/bin/env python3
"""Build a deterministic source candidate from the build.zig.zon allowlist.

The archive is written under `dist/` with normalized metadata, a SHA-256 sidecar
and the exact Git revision. A dirty tree is rejected by default so a release
candidate always maps to one commit. This script never publishes or tags.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import pathlib
import re
import subprocess
import sys
import tarfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from check_package import collect_from_paths, read_paths  # noqa: E402


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def version() -> str:
    text = (ROOT / "build.zig.zon").read_text(encoding="utf-8")
    match = re.search(r'\.version = "([^"]+)"', text)
    if not match:
        raise SystemExit("build.zig.zon has no version")
    return match.group(1)


def archive_bytes(names: list[str]) -> bytes:
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w") as tar:
        for name in sorted(names):
            path = ROOT / name
            info = tarfile.TarInfo(f"diszig/{name}")
            data = path.read_bytes()
            info.size = len(data)
            info.mtime = 0
            info.uid = 0
            info.gid = 0
            info.uname = ""
            info.gname = ""
            info.mode = 0o644
            tar.addfile(info, io.BytesIO(data))
    compressed = io.BytesIO()
    with gzip.GzipFile(fileobj=compressed, mode="wb", mtime=0) as gz:
        gz.write(raw.getvalue())
    return compressed.getvalue()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=pathlib.Path, default=ROOT / "dist")
    parser.add_argument("--allow-dirty", action="store_true")
    args = parser.parse_args()

    dirty = git("status", "--porcelain")
    if dirty and not args.allow_dirty:
        print("working tree is dirty; commit first or pass --allow-dirty", file=sys.stderr)
        return 1

    names = collect_from_paths(ROOT, read_paths(ROOT / "build.zig.zon"))
    payload = archive_bytes(names)
    digest = hashlib.sha256(payload).hexdigest()
    args.output.mkdir(parents=True, exist_ok=True)
    archive = args.output / f"diszig-{version()}.tar.gz"
    archive.write_bytes(payload)
    sidecar = archive.with_suffix(archive.suffix + ".sha256")
    sidecar.write_text(f"{digest}  {archive.name}\n", encoding="utf-8")

    checked = subprocess.run(
        [sys.executable, "tools/check_package.py", "--archive", str(archive)],
        cwd=ROOT,
        text=True,
        capture_output=True,
    )
    print(checked.stdout.strip())
    if checked.returncode != 0:
        print(checked.stderr.strip(), file=sys.stderr)
        return checked.returncode

    print(
        json.dumps(
            {
                "archive": str(archive),
                "sha256": digest,
                "files": len(names),
                "commit": git("rev-parse", "HEAD"),
                "dirty": bool(dirty),
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
