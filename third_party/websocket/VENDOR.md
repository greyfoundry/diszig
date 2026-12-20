# Vendored websocket.zig (client)

Upstream: https://tangled.org/zzstoatzz.io/websocket.zig
Upstream project: a Zig 0.17 fork of https://github.com/karlseguin/websocket.zig
Revision: tag `v0.3.1`, commit `34e98f7ee276f94837e6b14e2e291f9db87ba016`
Licence: MIT (`LICENSE` in this directory)
Selected: 2026-11-26 after licence, provenance and dependency review.

## Why this is vendored

The upstream `build.zig.zon` declares a lazy `zlib` dependency pinned to a
GitHub **auto-generated** archive (`archive/refs/tags/v1.3.2.tar.gz`). GitHub
regenerated that archive, so the declared package hash no longer matches what
is served. Zig verifies the full dependency graph, so any project that adds
`websocket` as a dependency now fails during `zig build` with a hash mismatch
for a dependency it never uses. Pinning a broken third-party manifest is not
reproducible for consumers or CI, so the reviewed source is vendored here and
the unused dependency entry is simply absent.

## What is copied

Only the client path plus what it imports:

```text
src/websocket.zig          replacement root (client-only, written for Diszig)
src/proto.zig
src/buffer.zig
src/net_io.zig
src/shutdown.zig
src/trust.zig
src/t.zig                   test helper used by copied tests
src/deflate.zig
src/deflate_zlib.zig
src/zlib.zig                hand-written C bindings (deflate side)
src/client/client.zig
src/server/handshake.zig    only for the client handshake's extension parser
```

The server, thread pool, fallback allocator, examples, benchmarks, test runner
and the 52 DER trust fixtures are not copied.

## Local modifications

1. `src/websocket.zig` is a Diszig-written client-only root. Upstream's root
   also exported the server and called `std.testing.refAllDecls`, which forces
   the whole server into every consumer.
2. `src/trust.zig` drops the test-only `@import("trust_test.zig")`, because the
   DER fixtures are not vendored. The `distrust` function is unchanged.
3. The module always builds with `build.zlib = true`. `deflate.zig` therefore
   imports only `deflate_zlib.zig` and links the same zlib as the Gateway
   transport. This removes the pmdeflate dependency and its import entirely;
   Diszig never negotiates `permessage-deflate` (the upstream client disables
   it too).
4. The client handshake in `src/client/client.zig` was corrected after live
   verification: it now sends the mandatory `Host` header, appends
   `HandshakeOpts.headers` before the terminating CRLF instead of after it,
   keeps the generated base64 key alive for the response check, and lowercases
   only header names (not case-sensitive `Sec-WebSocket-Accept` values).
   These are protocol fixes, not feature changes.
5. The upstream test blocks are not wired into `zig build test`: they target
   the unmodified upstream client/server and do not compile against Diszig's
   required `Host` header and current Zig version. The vendored client is
   exercised through Gateway/voice integration tests and local transport
   fixtures. Porting the vendored unit tests requires a separate, reviewed
   change.

6. Managed-recovery regression tests exposed a Windows close deadlock with a
   pending read and an unresponsive peer. Windows reads now use one owned
   `Io.concurrent` task, cancelled and joined when the atomic close flag is set.
   The abort path acquires reader/writer locks and closes the native AFD handle
   after that read completes. It avoids blocking AFD shutdown and the pinned
   stdlib's unreachable branch on externally cancelled reads. POSIX reads and
   shutdown, framing, and TLS validation are unchanged. The loopback heartbeat
   and reconnect fixtures cover the teardown. Windows I/O providers must support
   concurrent tasks; unsupported providers return an explicit error.

Client framing, masking and fragmentation retain the upstream implementation.

A mechanical replacement of Unicode em dashes with plain hyphens was applied to
comments in `client.zig` and `server/handshake.zig` to satisfy the repository's
staged-content check. No code, string literal or behaviour changed.

## Updating

Re-apply the copy from the pinned commit, re-check the three modifications
above, and run `zig build check`. A new revision must be recorded here and in
`THIRD_PARTY_NOTICES.md`, and the decision record updated. Do not add upstream
dependencies to `build.zig.zon` without verifying their pins are reproducible.
