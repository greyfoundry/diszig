//! Compile-checked sharding excerpt for `docs/sharding.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn startFleet() !void {
    const sharding = diszig.sharding;
    var native = sharding.Native.init(try sharding.ShardSet.all(2));
    try native.markReady(0);
    try native.markReady(1);
    std.debug.print("ready={any}\n", .{native.overall() == .ready});
}

pub fn main() void {
    std.debug.print("sharding example compiles\n", .{});
}
