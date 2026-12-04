//! Sharding package entry point.

const std = @import("std");

pub const assignment = @import("assignment.zig");
pub const budgets = @import("budgets.zig");
pub const cluster = @import("cluster.zig");
pub const health = @import("health.zig");
pub const ipc = @import("ipc.zig");
pub const native = @import("native.zig");
pub const ownership = @import("ownership.zig");
pub const rest_coordinator = @import("rest_coordinator.zig");
pub const rest_sync = @import("rest_sync.zig");
pub const supervisor = @import("supervisor.zig");
pub const worker = @import("worker.zig");

pub const ShardId = assignment.ShardId;
pub const ShardSet = assignment.ShardSet;
pub const Native = native.Native;
pub const Fleet = health.Fleet;
pub const Overall = health.Overall;
pub const State = health.State;

test {
    std.testing.refAllDecls(@This());
}
