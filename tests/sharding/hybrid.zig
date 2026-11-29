//! Hybrid broadcast, health and drain contracts.

const std = @import("std");
const diszig = @import("diszig");
const cluster = diszig.sharding.cluster;

fn sender(context: *anyopaque, worker: usize, message: cluster.CustomMessage) anyerror!void {
    const fail_at: *?usize = @ptrCast(@alignCast(context));
    if (fail_at.* != null and fail_at.*.? == worker) return error.Rejected;
    try std.testing.expectEqual(cluster.Kind.custom, message.kind);
}

test "two workers with multiple shards broadcast with one isolated failure" {
    var slots: [4]cluster.WorkerSlot = undefined;
    var group = try cluster.Cluster.init(&slots, 64, 2);
    const workers = [_]usize{
        try group.join(0, 1, 0),
        try group.join(1, 1, 0),
        try group.join(2, 1, 0),
        try group.join(3, 1, 0),
    };
    for (workers) |worker| try group.ready(worker);
    try std.testing.expect(group.health().ready);

    var fail_at: ?usize = workers[2];
    var results: [4]cluster.Result = undefined;
    const summary = try group.broadcast(&fail_at, .{ .kind = .custom, .payload = "health" }, 0, sender, &results);
    try std.testing.expectEqual(@as(usize, 3), summary.ok);
    try std.testing.expectEqual(@as(usize, 1), summary.failed);
    try std.testing.expect(summary.partial);
}

test "drain and health are redacted counts" {
    var slots: [2]cluster.WorkerSlot = undefined;
    var group = try cluster.Cluster.init(&slots, 64, 1);
    const first = try group.join(0, 1, 0);
    try group.ready(first);
    const request = try group.beginRequest(first, 0, 0);

    const health = group.health();
    try std.testing.expectEqual(@as(usize, 1), health.live);
    try std.testing.expectEqual(@as(usize, 1), health.outstanding);
    try std.testing.expectEqual(@as(usize, 1), group.beginDrain());
    try group.completeDrain(first);
    try std.testing.expect(group.drainComplete());
    _ = request;
}
