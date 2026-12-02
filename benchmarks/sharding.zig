//! Sharding coordinator and IPC mailbox microbenchmark. Uses logical time and
//! prints one machine-readable result line. No process is spawned.

const std = @import("std");
const diszig = @import("diszig");
const coordinator_mod = diszig.sharding.rest_coordinator;
const ipc = diszig.sharding.ipc;

const operations = 1_000_000;

pub fn main() !void {
    var backing: [64]coordinator_mod.Bucket = undefined;
    var writes: [8]u64 = undefined;
    var state = try coordinator_mod.Coordinator.init(&backing, &writes, .{
        .session_limit = .{
            .total = 1000,
            .remaining = 1000,
            .reset_after_ms = 60_000,
            .max_concurrency = 8,
        },
    }, 0);
    defer state.close();

    var checksum: u64 = 0;
    var index: usize = 0;
    while (index < operations) : (index += 1) {
        const decision = try state.grantRest(@intCast(index % 32 + 1), @intCast(index));
        switch (decision) {
            .granted => checksum +%= 1,
            .wait_ms => |value| checksum +%= value,
        }
    }

    var mailbox = try ipc.Mailbox.init(std.heap.page_allocator, 64, 4096);
    defer mailbox.deinit();
    index = 0;
    while (index < operations / 4) : (index += 1) {
        try mailbox.push(.{ .kind = .event, .correlation = index }, "benchmark-payload");
        if (mailbox.count == mailbox.slots.len) {
            if (mailbox.pop()) |*owned| {
                var value = owned.*;
                checksum +%= value.payload.len;
                value.deinit();
            }
        }
    }

    std.debug.print("ops={d} checksum={d} pending={d}\n", .{ operations, checksum, mailbox.count });
}
