//! Native multi-shard lifecycle example. No Gateway connection is opened.
//! Compile with `zig build examples`.

const std = @import("std");
const diszig = @import("diszig");
const sharding = diszig.sharding;

pub fn main() !void {
    var native = sharding.Native.init(try sharding.ShardSet.all(2));
    try native.markReady(0);
    try native.markReady(1);
    std.debug.print("fleet ready: shards={d} overall={s}\n", .{
        native.shardCount(),
        @tagName(native.overall()),
    });

    try native.markFailed(1);
    std.debug.print("after shard 1 failure: overall={s} shard0={s}\n", .{
        @tagName(native.overall()),
        @tagName(native.shardState(0)),
    });

    native.beginDrain();
    try native.markStopped(0);
    try native.markStopped(1);
    std.debug.print("drained={any} overall={s}\n", .{
        native.drainComplete(),
        @tagName(native.overall()),
    });
}
