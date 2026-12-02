//! Dispatch queue microbenchmark. Prints one machine-readable result line.
//! Run through `benchmarks/run.py`; this executable makes no network request.

const std = @import("std");
const diszig = @import("diszig");

const operations = 1_000_000;

pub fn main() !void {
    var queue = try diszig.gateway.dispatch.Queue.init(std.heap.page_allocator, .{ .capacity = 256 });
    defer queue.deinit();

    var checksum: u64 = 0;
    var index: usize = 0;
    while (index < operations) : (index += 1) {
        try queue.tryPush("BENCH_EVENT", @intCast(index), "{\"d\":{}}");
        if (queue.pending() == queue.capacity()) {
            const event = queue.pop().?;
            checksum +%= @intCast(event.sequence.?);
            queue.release();
        }
    }
    if (queue.pop()) |event| {
        checksum +%= @intCast(event.sequence.?);
        queue.release();
    }

    std.debug.print("ops={d} checksum={d} pending={d} dropped={d}\n", .{
        operations,
        checksum,
        queue.pending(),
        queue.droppedCount(),
    });
}
