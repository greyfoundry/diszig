//! Compiled excerpt for `docs/proxy.mdx`.
//!
//! The documentation snippet checker compares each fenced Zig block in the page
//! against this file. Keep the two in sync. This example constructs the handler
//! and response shape only; it never starts a listener or forwards a request.

const std = @import("std");
const diszig = @import("diszig");

pub fn forwardSnippet(allocator: std.mem.Allocator, io: std.Io) !void {
    var rest_owner = try diszig.rest.Client.init(allocator, io, .{
        .api_version = .v10,
        .auth = .{ .bot = "example-token" },
    });
    defer rest_owner.deinit();

    const proxy = diszig.rest.proxy;

    var handler = try proxy.Handler.init(&rest_owner, .{});

    const response = try handler.handle(.{
        .method = .GET,
        .target = "/api/v10/users/1",
        .headers = &.{},
        .body = "",
    });
    defer response.deinit();
    // The handler owns no state and needs no deinit; rest_owner must outlive it.

    _ = response.status;
    _ = response.body;
}

pub fn main() void {}
