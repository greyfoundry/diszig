//! Compiled excerpt for `docs/installation.mdx`.
//!
//! The documentation snippet checker compares each fenced Zig block in the page
//! against this file. Keep the two in sync.

const std = @import("std");
const diszig = @import("diszig");

pub fn createClient(allocator: std.mem.Allocator, io: std.Io) !diszig.client.Client {
    return diszig.client.Client.init(allocator, io, .{});
}

pub fn main() void {}
