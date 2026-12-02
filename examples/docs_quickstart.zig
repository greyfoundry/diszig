//! Compiled excerpt for `docs/quickstart.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn createClient(allocator: std.mem.Allocator, io: std.Io) !diszig.client.Client {
    return diszig.client.Client.init(allocator, io, .{});
}

pub fn main() void {}
