# Diszig

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/readme-banner-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/brand/readme-banner-light.png">
  <img alt="Diszig - native Zig library for Discord" src="docs/assets/brand/readme-banner-light.png" width="100%">
</picture>

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
![Language: Zig](https://img.shields.io/badge/Zig-native-F7A41D?logo=zig&logoColor=white)

**Discord, the Zig way.**

Diszig is a native Discord SDK for Zig. We're building the kind of library Zig developers should be able to reach for when they want to write a Discord bot: a client that handles the connection, typed events, builders for the things you send to Discord, and direct access to the API when you need it.

> **Candidate status (2026-12-02).** Diszig now has a native REST transport with documented endpoint wrappers, shared protocol models, Gateway transport/recovery, typed events, message/embed/component builders, signed interactions, a client facade, and native/hybrid sharding. Optional voice has a real WebSocket/UDP/DAVE send path with an authorized live join and encrypted Opus send; receive/decrypt, move/rejoin and non-Windows packaging remain unverified. There is still no published release: a source candidate exists, but publication needs human review and explicit authorization. See [Project status](docs/status.mdx) and [Coverage](docs/coverage.mdx) for the exact boundary.

## Why Diszig?

Discord has a well-established library ecosystem in JavaScript, Rust and Go. Zig has had several interesting implementations too, but we want to build one that stays maintained as both Discord and Zig change.

The public interface takes inspiration from discord.js. Underneath, it's Zig: explicit allocation and ownership, errors that callers can handle, and a build that doesn't need another language runtime.

## What we're building

- REST and Gateway support, with typed requests and events and direct access to documented APIs.
- Application commands, interactions, embeds, legacy message components and Components V2.
- Native sharding for a single process and hybrid sharding for bots that need several workers, without requiring Redis.
- Configurable caching, predictable resource lifetimes and documented recovery behaviour.
- Optional voice support, including modern Discord voice encryption.
- A compatibility and coverage matrix that tells you what actually works.

See [ROADMAP.md](ROADMAP.md) and [COMPATIBILITY.md](COMPATIBILITY.md) for scope and status. The [handbook](docs/index.mdx) covers the project design and current limitations. [Protocol references](docs/references.mdx) records the pinned official Discord documentation baseline.

## Development

The SDK uses Zig's native build and package system. The current package targets Zig 0.17.1 and exposes a `diszig` module plus a lower-level `protocol` module. Run:

```bash
zig build test
```

Tests pass in Debug and `-Doptimize=safe` on Windows x86-64. Linux, macOS and ARM64 remain unverified targets. `zig build check` runs the unit tests, package allowlist gate and archive consumer. `zig build docs` validates the handbook when Mintlify is installed. The CI workflow adds a format check and a `safe` run on Linux and Windows; hosted results are independent evidence, not a release claim. Examples are compiled rather than maintained as disconnected snippets.

The current repository contains:

```text
build.zig, build.zig.zon  Root package and module graph
src/root.zig              Public entrypoint
packages/protocol/        Snowflake, error context and JSON helpers
.agents/skills/          Shared project workflows
.claude/skills/          Claude pointers to the shared workflows
.cursor/rules/          Cursor pointer to AGENTS.md
.github/                Issue/PR templates and Copilot instructions
.vscode/                Editor settings and extension recommendation
docs/                   Mintlify handbook source
tools/                  Repository metadata check
AGENTS.md               Canonical engineering instructions
```

The root Markdown files cover licensing, contribution, security, AI assistance, compatibility and the roadmap. See [architecture](docs/architecture.mdx) for the package layout and implemented surfaces and [gateway](docs/gateway.mdx) for the transport, heartbeat, recovery and dispatch boundary. REST endpoints, automatic Gateway reconnect orchestration, typed event payloads, client and examples will be added with tested implementation.

With Python 3.10+ and Git available, run `python tools/check_repository.py` to check tracked-path exclusions, documentation navigation and skill metadata. This checks repository metadata only. Python is for maintenance tooling; it is not an SDK runtime requirement. The handbook validates locally with `mint validate` and `mint broken-links` in `docs/`.

## Contributing

Issues, pull requests and design discussions are welcome. If you're planning a substantial change, open a discussion first; it's easier to agree on the design before either of us spends a weekend implementing it.

AI-assisted contributions are welcome. Read, understand and test the changes before submitting them, and disclose material AI involvement. See [CONTRIBUTING.md](CONTRIBUTING.md), [AI_POLICY.md](AI_POLICY.md) and [AI_DISCLOSURE.md](AI_DISCLOSURE.md).

## Security

Please report vulnerabilities privately using the process in [SECURITY.md](SECURITY.md).

## License

[Apache-2.0](LICENSE). Diszig is an independent Greyfoundry project and is not affiliated with or endorsed by Discord.




