# Roadmap

This is a direction, not a release schedule. For what works today, see
[docs/status.mdx](docs/status.mdx).

## Now

- Finish first-class voice support: receive/decrypt, move/rejoin, non-Windows
  packaging and end-to-end player/resource APIs.
- Add a media playback path from queue/player state to the voice transport.
- Expand typed event and REST model coverage where responses are still raw.
- Improve command deployment: REST apply for sync plans and a scoped
  preview/apply workflow.
- Add a REST-facing snapshot restore built on `apply_runner`.

## Next

- More platform coverage: native Linux and macOS runs, ARM64 builds.
- Automatic Gateway reconnect policy as an opt-in helper, keeping the current
  caller-owned default.
- Further Zig compiler upgrades, tracked as deliberate migrations.
- Continue protocol drift review against official Discord documentation.

## Not planned

- User-account automation, self-bots or undocumented user-client routes.
- Rate-limit bypass.
- A hosted multi-tenant proxy or credential broker.
- Full 1:1 discord.js member parity.
- Multi-host shard coordination without a reviewed ownership model.
