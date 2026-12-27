# Changelog

## Unreleased

## 0.1.1 - 2026-12-27

- Include and validate PKCE verifiers for confidential and public OAuth2 code
  exchanges; reject restricted scope combinations and omit verifiers on refresh.
- Decode successful webhook message responses even when `wait=false`, while
  retaining 204 handling and non-idempotent transport protections.
- Document contextual webhook mention defaults and verify explicit suppression
  through message creation, edits and Components V2 serialization.
- Add opt-in animated WebP/AVIF CDN options and avatar-decoration URLs without
  changing existing helper output.
- Add bounded website component-embed JSON using the existing component builders.
- Enrich member/user caches from voice states without erasing fuller cache data.
- Pin current official protocol references, compare discord.js 14.29.0 against
  the unchanged 14.28.0 baseline, and refresh unsupported compiler advisory CI.
- Add hosted Gateway parsing comparison and grouped non-major Renovate updates
  gated by required CI. Major upgrades and native/compiler pins remain manual.
- Use bounded stack-first scratch storage for Gateway envelope parsing while
  retaining complete-input validation, owned names and allocator fallback.

## 0.1.0 - 2026-12-20

First stable source release. Zig 0.17.1 and Discord REST/Gateway v10 remain the
supported baseline; optional voice and media retain their documented limits.

- Added overflow menus and menu actions, mixed action rows, collapsibles,
  thumbnail sizing and modal color pickers, with whole-message component and
  identifier validation.
- Added AVIF CDN URLs, Gateway shared-theme models and poll-result typing while retaining unknown
  inbound values and original poll references.
- Added opt-in managed Gateway reconnect with bounded attempts, cancellation
  during backoff and shared Identify coordination.
- Fix Windows WebSocket abort waiting behind a blocked read after a missed
  heartbeat; cancel pending I/O before joining and closing the socket.
- Preserve omitted member nicknames and distinguish omitted/null member avatar
  decorations. See migration notes for new union cases and presence handling.
- Run heavy verification in hosted CI, including a pinned advisory development
  compiler; Zig 0.17.1 remains the supported baseline.

- Preserve Gateway channel obfuscation in partial cache entries, omit redacted
  metadata, and refresh partial or stale channels through REST.
- Restrict typed application webhook updates to developer-writable statuses
  and serialize them as numbers; server-disabled status remains readable.

- Added optional `diszig.rest.proxy` host-integrated handler for one configured
  REST owner, with fixed-origin validation, bounded forwarding and explicit
  429/502/503/504 mapping.
- Added `diszig.rest.typed` bounded response decoding for Gateway-free REST
  consumers.
- Reworked the public documentation around installation, first bot, REST,
  Gateway, interactions, builders, sharding, voice and a REST endpoint index.
- Added compiled examples for the documented snippets and a feature-off external
  consumer.

## 0.1.0-beta.1 - 2026-12-04

First public beta.

- Native Zig 0.17.1 Discord SDK with REST transport, v10 endpoint wrappers,
  shared protocol models, Gateway transport and recovery, typed events,
  builders, signed interactions, a client facade and native/hybrid sharding.
- Bounded caches, collectors, pagination, transcripts, snapshots and plans,
  giveaways and queue/player state.
- Optional voice control, UDP/RTP, DAVE, Opus and audio primitives. Off by
  default; receive/decrypt, move/rejoin and non-Windows packaging are not
  verified.
- Offline tests and fixtures for allocation failure, JSON/compression bounds,
  IPC, dispatch and coordinator behavior.
- Release archive and SHA-256 checksum attached to the tag. No package-registry
  entry.

## Project history

- Initial repository layout, engineering instructions, shared workflows,
  contribution and AI policies, issue/PR templates, documentation starter and
  repository metadata checker.
