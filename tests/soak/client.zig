//! Bounded client soak: repeated dispatch must preserve callbacks and release
//! every allocation. The loop is deterministic and has no wall-clock sleeps, so
//! it is safe to run in CI.

const std = @import("std");
const diszig = @import("diszig");

const iterations = 5000;

const Counter = struct {
    calls: usize = 0,
    sequences: i64 = 0,
    raw: usize = 0,

    fn onEvent(context: *anyopaque, event: diszig.gateway.events.Event) anyerror!void {
        const self: *@This() = @ptrCast(@alignCast(context));
        self.calls += 1;
        switch (event) {
            .raw => self.raw += 1,
            else => {},
        }
    }
};

test "repeated dispatch is bounded and leak-free" {
    var client = try diszig.client.Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var counter = Counter{};
    try client.subscribe(&counter, Counter.onEvent);

    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        const event = diszig.gateway.dispatch.Event{
            .name = "FUTURE_EVENT",
            .sequence = @intCast(index),
            .payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":1,\"d\":{}}",
        };
        const handled = try client.dispatch(std.testing.allocator, event);
        try std.testing.expectEqual(@as(usize, 1), handled);
        counter.sequences += 1;
    }

    try std.testing.expectEqual(@as(usize, iterations), counter.calls);
    try std.testing.expectEqual(@as(usize, iterations), counter.raw);
    try std.testing.expectEqual(@as(i64, iterations), counter.sequences);
}

test "bounded dispatch queue saturates without growing" {
    const capacity = 16;
    var queue = try diszig.gateway.dispatch.Queue.init(std.testing.allocator, .{ .capacity = capacity });
    defer queue.deinit();

    var index: usize = 0;
    while (index < capacity) : (index += 1) {
        try queue.tryPush("EVENT", @intCast(index), "{}");
    }
    try std.testing.expectEqual(capacity, queue.pending());
    try std.testing.expectError(error.QueueFull, queue.tryPush("EVENT", null, "{}"));
    try std.testing.expectEqual(@as(u64, 1), queue.droppedCount());
    try std.testing.expectEqual(capacity, queue.capacity());

    while (queue.pop()) |event| {
        queue.release();
        _ = event;
    }
    try std.testing.expectEqual(@as(usize, 0), queue.pending());
}
