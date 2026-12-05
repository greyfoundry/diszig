//! Compiled excerpt for `docs/ownership.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn openClient(init: std.process.Init) !void {
    var client = try diszig.client.Client.init(init.gpa, init.io, .{});
    defer client.deinit();
}

pub fn main() void {
    std.debug.print("ownership example compiles\n", .{});
}
