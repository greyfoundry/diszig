//! Client-only tests for the vendored websocket module.
//!
//! `third_party/websocket/src/websocket.zig` deliberately exposes only the
//! client so consumers never pull in the upstream server. Referencing that
//! root here collects the buffer, frame and client tests without the server.

const std = @import("std");
const websocket = @import("websocket");

test {
    std.testing.refAllDecls(websocket);
}
