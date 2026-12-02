//! Bounded sharding soak: coordinator partitions, global pauses, exhausted
//! Identify budgets, mailbox saturation and repeated restart must fail closed
//! without leaking memory or growing queues.

const std = @import("std");
const diszig = @import("diszig");
const coordinator_mod = diszig.sharding.rest_coordinator;
const ipc = diszig.sharding.ipc;

const iterations = 1000;

fn coordinator(backing: *[4]coordinator_mod.Bucket, writes: *[4]u64) !coordinator_mod.Coordinator {
    return coordinator_mod.Coordinator.init(backing, writes, .{
        .session_limit = .{
            .total = 2,
            .remaining = 2,
            .reset_after_ms = 10_000,
            .max_concurrency = 2,
        },
    }, 0);
}

test "coordinator survives repeated initialize and close cycles" {
    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        var backing: [4]coordinator_mod.Bucket = undefined;
        var writes: [4]u64 = undefined;
        var state = try coordinator(&backing, &writes);
        try std.testing.expect(!state.isClosed());
        state.close();
        try std.testing.expect(state.isClosed());
        try std.testing.expectError(error.CoordinatorLost, state.grantRest(1, 0));
        try std.testing.expectError(error.CoordinatorLost, state.grantIdentify(0, 0));
    }
}

test "global 429 pauses REST without charging a bucket" {
    var backing: [4]coordinator_mod.Bucket = undefined;
    var writes: [4]u64 = undefined;
    var state = try coordinator(&backing, &writes);
    defer state.close();

    state.reportGlobal429(1500, 1000);
    const paused = try state.grantRest(42, 1000);
    switch (paused) {
        .wait_ms => |value| try std.testing.expectEqual(@as(u64, 1500), value),
        else => return error.ExpectedPause,
    }
    try std.testing.expectEqual(@as(u64, 1500), state.globalPauseRemaining(1000));
    const granted = try state.grantRest(42, 2500);
    try std.testing.expect(granted == .granted);
}

test "identify budget exhausts and recovers only after reset" {
    var backing: [4]coordinator_mod.Bucket = undefined;
    var writes: [4]u64 = undefined;
    var state = try coordinator(&backing, &writes);
    defer state.close();

    try std.testing.expect((try state.grantIdentify(0, 0)) == .granted);
    try std.testing.expect((try state.grantIdentify(1, 0)) == .granted);
    const exhausted = try state.grantIdentify(1, 1);
    switch (exhausted) {
        .exhausted => |value| try std.testing.expectEqual(@as(u64, 10_000), value),
        else => return error.ExpectedExhaustion,
    }
    const reset = try state.grantIdentify(1, 10_000);
    try std.testing.expect(reset == .granted);
}

test "ambiguous write ledger fails closed on overflow" {
    var backing: [4]coordinator_mod.Bucket = undefined;
    var writes: [4]u64 = undefined;
    var state = try coordinator(&backing, &writes);
    defer state.close();

    try state.recordAmbiguousWrite(1);
    try state.recordAmbiguousWrite(2);
    try std.testing.expect(!state.mayRetryWrite(1));
    try std.testing.expect(state.reconcileWrite(1));
    try std.testing.expect(state.mayRetryWrite(1));

    try state.recordAmbiguousWrite(1);
    try state.recordAmbiguousWrite(3);
    try state.recordAmbiguousWrite(4);
    try std.testing.expectError(error.BucketCapacityExhausted, state.recordAmbiguousWrite(5));
    try std.testing.expect(!state.mayRetryWrite(1));
}

test "IPC mailbox saturates and drains without leaks" {
    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        var mailbox = try ipc.Mailbox.init(std.testing.allocator, 4, 1024);
        var pushed: usize = 0;
        while (pushed < 4) : (pushed += 1) {
            try mailbox.push(.{ .kind = .event, .correlation = pushed }, "payload");
        }
        try std.testing.expectError(
            error.QueueFull,
            mailbox.push(.{ .kind = .event }, "payload"),
        );
        while (mailbox.pop()) |*owned| {
            var value = owned.*;
            value.deinit();
        }
        mailbox.deinit();
    }
}
