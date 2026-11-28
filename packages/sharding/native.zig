//! Native sharding: one process owns a validated shard set and reuses the same
//! Gateway implementation for every shard. This module only defines ownership
//! and routing; starting sessions is the client/runtime layer's job.

const std = @import("std");
const assignment = @import("assignment.zig");
const health = @import("health.zig");
const Snowflake = @import("protocol").Snowflake;

pub const ShardId = assignment.ShardId;
pub const ShardSet = assignment.ShardSet;
pub const Error = assignment.Error;
pub const Fleet = health.Fleet;
pub const State = health.State;
pub const Overall = health.Overall;

pub const Native = struct {
    set: assignment.ShardSet,
    fleet: health.Fleet,

    pub fn init(set: assignment.ShardSet) Native {
        return .{ .set = set, .fleet = health.Fleet.init(set) };
    }

    pub fn markReady(self: *Native, id: u16) !void {
        try self.fleet.markReady(id);
    }

    pub fn markFailed(self: *Native, id: u16) !void {
        try self.fleet.markFailed(id);
    }

    pub fn markStopped(self: *Native, id: u16) !void {
        try self.fleet.setState(id, .stopped);
    }

    pub fn beginDrain(self: *Native) void {
        self.fleet.beginDrain();
    }

    pub fn drainComplete(self: *const Native) bool {
        return self.fleet.drainComplete();
    }

    pub fn stopAll(self: *Native) void {
        self.fleet.stopAll();
    }

    pub fn overall(self: *const Native) health.Overall {
        return self.fleet.overall();
    }

    pub fn shardState(self: *const Native, id: u16) health.State {
        return self.fleet.get(id);
    }

    pub fn shardCount(self: Native) u16 {
        return self.set.count;
    }

    pub fn totalShards(self: Native) u16 {
        return self.set.total;
    }

    pub fn ownsShard(self: Native, id: u16) bool {
        return self.set.owns(id);
    }

    /// Returns the shard id for a guild only when this process owns it.
    pub fn routeGuild(self: Native, guild_id: Snowflake) ?u16 {
        return self.set.routeOwned(guild_id);
    }

    /// DM/subscription/entitlement events always belong to shard 0.
    pub fn routeUnguilded(self: Native) ?u16 {
        if (!self.set.owns(0)) return null;
        return 0;
    }
};

test "native wrapper reports ownership without starting sessions" {
    const set = try assignment.ShardSet.subset(2, &.{0});
    const native = Native.init(set);
    try std.testing.expectEqual(@as(u16, 1), native.shardCount());
    try std.testing.expectEqual(@as(u16, 2), native.totalShards());
    try std.testing.expect(native.ownsShard(0));
    try std.testing.expect(!native.ownsShard(1));
    try std.testing.expectEqual(@as(?u16, 0), native.routeUnguilded());
}
