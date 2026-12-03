# Compatibility policy

The research baseline and currently tested compiler is Zig 0.17.1, listed as stable on the [official download page](https://ziglang.org/download/) when checked on 2026-11-26. There is no promised minimum/maximum compiler range beyond the tested baseline; a previous stable or newer release is unsupported until tested and recorded. No released SDK platform support is claimed. Hosted CI runs on Ubuntu and Windows x86-64; local native tests run on Windows 11 x86-64. macOS and ARM64 remain compile-only checks.

Compiler checks are enforced by `python tools/check_compiler.py`; `--advisory` reports a candidate without expanding support. The migration process is documented in `docs/migrations.mdx`.

## Verified compiler facts

The official x86-64 Windows archive for 0.17.1 was checked against the SHA-256 in the download index and its minisign signature was verified. A focused probe using the installed standard library passes in Debug and `-Doptimize=safe` on Windows 11 x86-64. The root package and its protocol module also build and pass `zig build test` in both modes on that host, and an external package consumer imports the root module.

This establishes compiler usability for the first implementation slice. It does not establish a supported compiler range, Linux or macOS runtime support, ARM64 support, CI coverage or live Discord behaviour.

## Evidence matrix

| Target | Evidence |
| --- | --- |
| Windows 11 x86-64 | Native Debug/`safe` tests, package fetch, HTTP transport fixture, benchmarks |
| Ubuntu x86-64 | Hosted CI tests, fixtures, package/transport gates |
| Windows x86-64 (CI) | Hosted CI tests, fixtures, package/transport gates |
| Linux x86-64/aarch64, macOS x86-64/aarch64, Windows aarch64 | Compile-only `cross-check` of protocol and REST modules |
| Live Discord REST/Gateway | Not tested |
| Live voice/DAVE/Opus | Not tested; requires explicit authorization |

Compile-only targets are not runtime support claims. No macOS or ARM64 native run has been made.

Target operating systems are Linux, Windows and macOS; target architectures x86-64 and ARM64 where available. Distinguish compilation from native runtime tests. Required CI covers the declared current stable compiler; previous stable support is added only when tested and maintainable. Development compiler checks are advisory until explicitly supported. Zig's API is evolving; isolate actual version-sensitive boundaries and migrate deliberately towards Zig 1.0. No promise about unreleased compiler versions.

Discord REST v10 is the default and full implementation target. All reviewed endpoint groups have v10 route/path/query wrappers through the shared scheduler; live verification is still absent. REST v9 is an explicit transport option while Discord lists it as available, but endpoint-level v9 coverage is not claimed until tested. v8 and older are unsupported, and v11+ is a future target only after a reviewed baseline and deliberate migration. Selecting a REST version does not select Gateway, Voice, DAVE, OpenAPI or Diszig versions, and there is no silent downgrade or fallback.

Initial Discord target: documented v10 REST and Gateway; additional versions only when explicitly supported. Track operation/event coverage, raw vs typed functionality, gated/experimental features, deprecations and optional voice separately. Discord OpenAPI preview is an inventory aid, not a production contract. Official docs and verified protocol behaviour govern.

Diszig uses independent semantic versioning. Pre-1.0 APIs may change; record breaking changes and migration instructions. A stable Diszig API is declared only after its own release gates are met. Dependencies, optional features and platform limits must be published by release.
