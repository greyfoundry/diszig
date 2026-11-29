//! Hybrid cluster example: two workers, multiple shards, typed broadcast,
//! redacted health and graceful drain. Compiles and runs offline; the same
//! event handler is used by native and hybrid paths.

const std = @import("std");
const diszig = @import("diszig");
const cluster = diszig.sharding.cluster;

const State = struct { failed: ?usize = null, handled: usize = 0 };

fn handler(context: *anyopaque, worker: usize, message: cluster.CustomMessage) !void {
    const state: *State = @ptrCast(@alignCast(context));
    if (state.failed != null and state.failed.? == worker) return error.WorkerUnavailable;
    if (message.kind != .custom) return;
    state.handled += 1;
}

fn nativeEvent(state: *State, event: []const u8) void {
    _ = event;
    state.handled += 1;
}

pub fn main() !void {
    var slots: [4]cluster.WorkerSlot = undefined;
    var group = try cluster.Cluster.init(&slots, 1024, 2);

    const workers = [_]usize{
        try group.join(0, 1, 0),
        try group.join(1, 1, 0),
        try group.join(2, 2, 0),
        try group.join(3, 2, 0),
    };
    for (workers) |worker| try group.ready(worker);

    var state = State{ .failed = workers[3] };
    var results: [4]cluster.Result = undefined;
    const summary = try group.broadcast(
        &state,
        .{ .kind = .custom, .payload = "refresh", .deadline_ms = 5_000 },
        0,
        handler,
        &results,
    );

    nativeEvent(&state, "MESSAGE_CREATE");
    const health = group.health();
    std.debug.print("ok={d} failed={d} partial={any} ready={any} live={d} outstanding={d} handled={d}\n", .{
        summary.ok,
        summary.failed,
        summary.partial,
        health.ready,
        health.live,
        health.outstanding,
        state.handled,
    });

    _ = group.beginDrain();
    for (workers) |worker| group.completeDrain(worker) catch {};
    std.debug.print("drained={any}\n", .{group.drainComplete()});
}
