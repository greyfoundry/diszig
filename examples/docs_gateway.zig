//! Compiled excerpt for `docs/gateway.mdx`.
//!
//! The documentation snippet checker compares each fenced Zig block in the page
//! against this file. Keep the two in sync.

const std = @import("std");
const diszig = @import("diszig");

pub fn connectSnippet(allocator: std.mem.Allocator, io: std.Io) !void {
    const url = try diszig.gateway.Url.parse("wss://gateway.discord.gg/?v=10&encoding=json");

    var connection = try diszig.gateway.Connection.connect(allocator, io, .{
        .url = url,
        .compression = .zlib_stream,
        .max_message_bytes = 16 * 1024 * 1024,
    });
    defer connection.deinit();
}

pub fn managedRecovery(client: *diszig.client.Client, allocator: std.mem.Allocator) !void {
    try client.runManaged(allocator, .{ .max_attempts = 8, .base_ms = 1000, .max_ms = 60_000 });
}

pub fn main() void {
    std.mem.doNotOptimizeAway(&connectSnippet);
    std.mem.doNotOptimizeAway(&managedRecovery);
}
