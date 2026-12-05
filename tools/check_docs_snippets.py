#!/usr/bin/env python3
"""Check that fenced Zig blocks in the handbook match compiled example files.

Each page with Zig snippets maps to `examples/docs_<page>.zig`, with explicit
overrides for guide pages that already have a named example. Whitespace is
normalized before comparison so indentation and blank lines may differ, but any
token or statement change fails the gate. `--self-test` exercises the checker
against synthetic pages without touching the repository.
"""
from __future__ import annotations

import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BLOCK = re.compile(r"```zig\n(.*?)```", re.S)
EXPLICIT_EXAMPLES = {
    "guides/first-bot.mdx": "first_bot.zig",
    "guides/rest.mdx": "docs_rest.zig",
}


def example_path(root: Path, page: Path) -> Path:
    relative = page.relative_to(root / "docs").as_posix()
    name = EXPLICIT_EXAMPLES.get(relative)
    if name is None:
        name = f"docs_{page.stem}.zig"
    return root / "examples" / name


def normalize(text: str) -> str:
    return " ".join(text.split())


def page_blocks(text: str) -> list[str]:
    return [normalize(block) for block in BLOCK.findall(text)]


def check(root: Path) -> list[str]:
    problems: list[str] = []
    for page in sorted((root / "docs").rglob("*.mdx")):
        blocks = page_blocks(page.read_text(encoding="utf-8"))
        if not blocks:
            continue
        example = example_path(root, page)
        if not example.is_file():
            problems.append(f"{page.relative_to(root)}: missing compiled example {example.relative_to(root)}")
            continue
        source = normalize(example.read_text(encoding="utf-8"))
        for index, block in enumerate(blocks, start=1):
            if block not in source:
                problems.append(
                    f"{page.relative_to(root)}: Zig block {index} differs from {example.relative_to(root)}"
                )
    return problems


def self_test() -> int:
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        (root / "docs").mkdir()
        (root / "examples").mkdir()
        (root / "docs" / "page.mdx").write_text("```zig\nconst x = 1;\n```\n", encoding="utf-8")
        (root / "examples" / "docs_page.zig").write_text("pub fn f() void {\n    const x = 1;\n}\n", encoding="utf-8")
        (root / "docs" / "guides").mkdir()
        (root / "docs" / "guides" / "nested.mdx").write_text("```zig\nconst y = 1;\n```\n", encoding="utf-8")
        (root / "examples" / "docs_nested.zig").write_text("pub fn g() void {\n    const y = 1;\n}\n", encoding="utf-8")
        if check(root):
            print("self-test: matching snippet was rejected", file=sys.stderr)
            return 1
        (root / "docs" / "page.mdx").write_text("```zig\nconst x = 2;\n```\n", encoding="utf-8")
        if not check(root):
            print("self-test: changed snippet was accepted", file=sys.stderr)
            return 1
        (root / "docs" / "page.mdx").write_text("```zig\nconst x = 1;\n```\n", encoding="utf-8")
        (root / "examples" / "docs_page.zig").unlink()
        if not check(root):
            print("self-test: missing example was accepted", file=sys.stderr)
            return 1
    print("PASS: docs snippet checker self-test")
    return 0


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    problems = check(ROOT)
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        return 1
    print("PASS: documentation Zig snippets match compiled examples")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
