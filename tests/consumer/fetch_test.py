#!/usr/bin/env python3
"""Fetch the package as an archive and build a fresh external consumer.

This exercises the real Zig package fetch and hash check without using a path
dependency. No repository-relative imports are available to the consumer.
"""
from __future__ import annotations

import functools
import argparse
import hashlib
import http.server
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
ZIG = shutil.which("zig")
if ZIG is None:
    raise SystemExit("FAIL: zig executable not found on PATH")

sys.path.insert(0, str(ROOT / "tools"))
from check_package import collect_from_paths, read_paths, check_archive  # noqa: E402


def make_archive(dest: pathlib.Path) -> pathlib.Path:
    paths = read_paths(ROOT / "build.zig.zon")
    names = collect_from_paths(ROOT, paths)
    archive = dest / "diszig.tar.gz"
    with tarfile.open(archive, "w:gz") as tar:
        for name in names:
            tar.add(ROOT / name, arcname=f"diszig/{name}")
    return archive


def serve(directory: pathlib.Path):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(directory))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, server.server_address[1], thread


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=pathlib.Path, help='Validate these exact release archive bytes')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        if args.archive:
            errors, _ = check_archive(args.archive)
            if errors:
                print('FAIL:', errors)
                return 1
            archive = work / 'diszig.tar.gz'
            shutil.copyfile(args.archive, archive)
            print('release archive sha256:', hashlib.sha256(archive.read_bytes()).hexdigest())
        else:
            archive = make_archive(work)
        server, port, thread = serve(work)
        try:
            url = f"http://127.0.0.1:{port}/{archive.name}"

            consumer = work / "consumer"
            shutil.copytree(HERE / "src", consumer / "src")
            shutil.copy2(HERE / "build.zig", consumer / "build.zig")

            # Feature-off fixture: imports only diszig.module("rest") and
            # diszig.module("protocol"), never the root module. Zig caches build
            # steps per build root, so the two scripts need separate directories
            # while sharing the same fetched package archive.
            rest_consumer = work / "consumer-rest"
            shutil.copytree(HERE / "rest_src", rest_consumer / "rest_src")
            shutil.copy2(HERE / "rest_build.zig", rest_consumer / "rest_build.zig")
            zon = """.{
    .name = .diszig_consumer,
    .version = "0.0.0",
    .fingerprint = 0x5469fb8cf749a056,
    .minimum_zig_version = "0.17.1",
    .dependencies = .{},
    .paths = .{
        "build.zig",
        "build.zig.zon",
        "src",
    },
}
"""
            (consumer / "build.zig.zon").write_text(zon, encoding="utf-8")

            fetched = subprocess.run(
                [ZIG, "fetch", "--save=diszig", url],
                cwd=consumer, text=True, capture_output=True,
            )
            print("fetch --save stdout:", fetched.stdout.strip())
            print("fetch --save stderr:", fetched.stderr.strip())
            if fetched.returncode != 0:
                print("FAIL: package fetch failed")
                return 1
            print("consumer zon:\n" + (consumer / "build.zig.zon").read_text(encoding="utf-8"))

            # Reuse the exact fetched URL and hash for the feature-off consumer.
            saved = (consumer / "build.zig.zon").read_text(encoding="utf-8")
            dependency = re.search(r"\.diszig\s*=\s*\.\{[^}]*\},", saved)
            if dependency is None:
                print("FAIL: fetched zon has no diszig dependency entry")
                return 1
            rest_zon = f""".{{
    .name = .diszig_consumer,
    .version = "0.0.0",
    .fingerprint = 0x5469fb8cf749a056,
    .minimum_zig_version = "0.17.1",
    .dependencies = .{{
        {dependency.group(0)}
    }},
    .paths = .{{
        "rest_build.zig",
        "build.zig.zon",
        "rest_src",
    }},
}}
"""
            (rest_consumer / "build.zig.zon").write_text(rest_zon, encoding="utf-8")

            built = subprocess.run(
                [ZIG, "build", "run"], cwd=consumer, text=True, capture_output=True
            )
            print("consumer stdout:", built.stdout.strip())
            print("consumer stderr:", built.stderr.strip())
            if built.returncode != 0 or "18446744073709551615 5818116911103" not in built.stdout:
                print("FAIL: external archive consumer")
                return 1

            # Feature-off consumer: build and run a second executable whose
            # only package imports are `rest` and `protocol`.
            rest_build = (rest_consumer / "rest_build.zig").read_text(encoding="utf-8")
            rest_main = (rest_consumer / "rest_src" / "main.zig").read_text(encoding="utf-8")
            if '.module("rest")' not in rest_build or '.module("protocol")' not in rest_build:
                print("FAIL: feature-off build does not import rest and protocol modules")
                return 1
            if '.module("diszig")' in rest_build or '@import("diszig")' in rest_main:
                print("FAIL: feature-off consumer still depends on the root module")
                return 1

            rest_run = subprocess.run(
                [ZIG, "build", "--build-file", "rest_build.zig", "rest-run"],
                cwd=rest_consumer, text=True, capture_output=True,
            )
            print("rest consumer stdout:", rest_run.stdout.strip())
            print("rest consumer stderr:", rest_run.stderr.strip())
            expected_rest = "rest-typed /users/1 consumer http://127.0.0.1:1"
            if rest_run.returncode != 0 or expected_rest not in rest_run.stdout:
                print("FAIL: feature-off REST/protocol external consumer")
                return 1
            print("feature-off consumer built without the root module")

            saved = (consumer / "build.zig.zon").read_text(encoding="utf-8")
            hash_line = next(line for line in saved.splitlines() if ".hash =" in line)
            hash_value = hash_line.split('"')[1]
            name, version, _ = hash_value.split("-", 2)
            digest_start = len(name) + 1 + len(version) + 1
            index = digest_start + 4
            replacement = "A" if hash_value[index] != "A" else "B"
            tampered_value = hash_value[:index] + replacement + hash_value[index + 1 :]
            (consumer / "build.zig.zon").write_text(
                saved.replace(hash_value, tampered_value), encoding="utf-8"
            )
            bad = subprocess.run(
                [ZIG, "build", "--fetch"], cwd=consumer, text=True, capture_output=True
            )
            if bad.returncode == 0 or "hash mismatch" not in (bad.stdout + bad.stderr):
                print("FAIL: wrong archive hash was not rejected")
                return 1
            print("wrong hash rejected")
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)

    print("PASS: external archive consumer")
    return 0


if __name__ == "__main__":
    sys.exit(main())
