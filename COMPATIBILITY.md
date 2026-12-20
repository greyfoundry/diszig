# Compatibility

Diszig is tested with Zig **0.17.1**. Other compiler versions are unsupported
until they are tested and recorded. The compiler pin is checked by
`python tools/check_compiler.py`; `--advisory` reports a candidate without
expanding support.

The hosted advisory check evaluates pinned Zig
`0.18.0-dev.1873+bcde4971f` separately. It currently fails at the changed
`std.Build.addTranslateC` API; no 0.18 support or migration is claimed.

## Platforms

| Target | Status |
| --- | --- |
| Windows 11 x86-64 | Tested natively in Debug and `safe` modes |
| Ubuntu x86-64 | Tested in hosted CI |
| Windows x86-64 (CI) | Tested in hosted CI |
| Linux x86-64/ARM64, macOS x86-64/ARM64, Windows ARM64 | Compile-only checks; not run |

Compile-only checks cover the protocol and REST modules. A successful
cross-compile is not a runtime support claim.

## Discord versions

REST and Gateway **v10** are the supported versions. REST v9 is an explicit
transport option, but endpoint-level v9 coverage is not claimed. v8 and older are
unsupported. v11 and later will be evaluated when Discord publishes a stable
version and a reviewed baseline.

Selecting a REST version does not select Gateway, voice, DAVE, OpenAPI or Diszig
SDK versions. There is no silent downgrade or fallback.

## Voice

Voice is optional and off by default. A limited Windows x64 live join and
encrypted Opus send were recorded. Receive/decrypt, move/rejoin, non-zero media
paths and non-Windows packaging are not verified. See
[docs/voice.mdx](docs/voice.mdx).

## SDK versioning

Diszig uses independent semantic versioning. Pre-1.0 APIs may change between
minor releases. Breaking changes and migration notes are recorded in
[CHANGELOG.md](CHANGELOG.md) and [docs/migrations.mdx](docs/migrations.mdx).

The full platform and protocol policy is in
[docs/compatibility.mdx](docs/compatibility.mdx).
