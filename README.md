# Diszig

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/greyfoundry/diszig/v0.1.0/docs/assets/brand/readme-banner-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/greyfoundry/diszig/v0.1.0/docs/assets/brand/readme-banner-light.png">
  <img alt="Diszig - native Zig library for Discord" src="https://raw.githubusercontent.com/greyfoundry/diszig/v0.1.0/docs/assets/brand/readme-banner-light.png" width="100%">
</picture>

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
![Language: Zig](https://img.shields.io/badge/Zig-native-F7A41D?logo=zig&logoColor=white)

**Discord, the Zig way.**

Diszig is a native Discord SDK for Zig. It gives you a REST client, a Gateway
session, typed events, builders for messages and components, signed interaction
handling, a client facade and sharding without a Node.js runtime, database or
hosted service.

The API follows Zig ownership rules: you pass an allocator and `std.Io`, you
choose when network work starts, and returned values tell you whether they are
borrowed or owned.

> **Diszig `0.1.0`.** Source archives and checksums are distributed through
> [GitHub releases](https://github.com/greyfoundry/diszig/releases). Zig 0.17.1
> is required. Voice is optional and partly verified. Read
> [Support and maturity](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/status.mdx) before
> depending on a feature.

## Install

Diszig requires Zig **0.17.1**. Fetch the release with its verified Zig package
hash written automatically to your manifest:

```bash
zig fetch --save=diszig https://github.com/greyfoundry/diszig/releases/download/v0.1.0/diszig-0.1.0.tar.gz
```

For local development, add the checkout as a path dependency:

```zon
.dependencies = .{
    .diszig = .{ .path = "../diszig" },
},
```

Then import the root module:

```zig
const diszig = @import("diszig");
```

See [Installation](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/installation.mdx) and
[Quickstart](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/quickstart.mdx) for complete
programs.

## What is included

- REST: bot/bearer auth, learned rate-limit admission, retries, multipart
  uploads, pagination, audit reasons and v10 route wrappers.
- Gateway: framing, `zlib-stream` compression, Identify/Resume, heartbeat, close
  classification, bounded dispatch and typed events.
- Interactions: command builders, sync preview, signed HTTP verification,
  lifecycle and argument accessors.
- Builders: messages, embeds, allowed mentions, legacy components, Components V2
  and modals.
- Client: REST-only or Gateway mode, bounded cache, fetch/mutation helpers,
  collectors, pagination, transcripts, snapshots, giveaways and queue/player
  state.
- Sharding: native shards and a local supervisor/worker topology with ownership
  fencing and shared REST/Identify budgets.
- Optional voice: control, UDP/RTP, DAVE, Opus and audio primitives. Off by
  default; no end-to-end player.

## Documentation

The full documentation lives in `docs/`. Start with:

- [Installation](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/installation.mdx)
- [Quickstart](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/quickstart.mdx)
- [First bot](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/guides/first-bot.mdx)
- [REST guide](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/guides/rest.mdx)
- [API overview](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/api.mdx)
- [Examples](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/examples.mdx)

## Development

```bash
git clone https://github.com/greyfoundry/diszig.git
cd diszig
zig build test
zig build check
zig build examples
```

`zig build check` runs the unit tests, repository and package checks, coverage
and drift checks, the external consumer and the documentation snippet checks.
`zig build docs` also needs the Mintlify CLI.

Repository layout:

```text
build.zig, build.zig.zon   Root package and module graph
src/root.zig               Public entrypoint
packages/protocol/         Snowflakes, models, intents, permissions and JSON
packages/rest/             HTTP transport, scheduler and endpoint wrappers
packages/gateway/          WebSocket, recovery, dispatch and typed events
packages/builders/         Message, embed and component builders
packages/interactions/     Commands, verification and lifecycle
packages/sharding/         Assignment, IPC, supervision and coordination
packages/client/           Facade, cache and optional client modules
packages/voice/            Optional voice components
examples/                  Compiled examples
docs/                      Mintlify documentation source
tests/                     Public and integration tests
tools/                     Maintenance checks
```

Platform status: Windows 11 x86-64 is tested natively; Ubuntu and Windows x86-64
run in CI. Other targets are compile-only unless
[Compatibility](https://github.com/greyfoundry/diszig/blob/v0.1.0/docs/compatibility.mdx) says
otherwise.

## Contributing

Issues, pull requests and design discussions are welcome. Discuss substantial
API, transport or sharding changes before implementing them. AI-assisted work is
welcome when disclosed and fully reviewed by a human.

See [CONTRIBUTING.md](CONTRIBUTING.md), [AI_POLICY.md](AI_POLICY.md) and
[AI_DISCLOSURE.md](AI_DISCLOSURE.md).

## Security

Report vulnerabilities privately using [SECURITY.md](SECURITY.md). Do not post
tokens, webhook URLs or private logs publicly.

## License

[Apache-2.0](LICENSE). Diszig is an independent Greyfoundry project and is not
affiliated with or endorsed by Discord.
