//! Per-shard lifecycle state for the native fleet.

const std = @import("std");
const assignment = @import("assignment.zig");

pub const State = enum {
    stopped,
    starting,
    ready,
    draining,
    failed,
};

pub const Overall = enum {
    stopped,
    partial,
    ready,
    draining,
};

pub const Error = error{
    NotOwned,
};

/// Owned-shard states. Unowned entries stay `stopped` and are ignored by the
/// overall classification.
pub const Fleet = struct {
    owned: assignment.ShardSet,
    states: [@as(usize, assignment.max_shards) + 1]State,

    pub fn init(set: assignment.ShardSet) Fleet {
        var fleet = Fleet{
            .owned = set,
            .states = @splat(.stopped),
        };
        var id: u16 = 0;
        while (id < set.total) : (id += 1) {
            if (set.owns(id)) fleet.states[id] = .starting;
        }
        return fleet;
    }

    pub fn get(self: *const Fleet, id: u16) State {
        if (id >= self.owned.total) return .stopped;
        return self.states[id];
    }

    pub fn setState(self: *Fleet, id: u16, state: State) Error!void {
        if (!self.owned.owns(id)) return error.NotOwned;
        self.states[id] = state;
    }

    pub fn markReady(self: *Fleet, id: u16) Error!void {
        try self.setState(id, .ready);
    }

    pub fn markFailed(self: *Fleet, id: u16) Error!void {
        try self.setState(id, .failed);
    }

    /// Ready and starting shards begin draining; failed shards stop immediately
    /// because they own no live session to join.
    pub fn beginDrain(self: *Fleet) void {
        var id: u16 = 0;
        while (id < self.owned.total) : (id += 1) {
            if (!self.owned.owns(id)) continue;
            self.states[id] = switch (self.states[id]) {
                .ready, .starting => .draining,
                .failed => .stopped,
                .draining, .stopped => self.states[id],
            };
        }
    }

    /// A drain is complete when no owned shard is starting, ready or draining.
    pub fn drainComplete(self: *const Fleet) bool {
        var id: u16 = 0;
        while (id < self.owned.total) : (id += 1) {
            if (!self.owned.owns(id)) continue;
            switch (self.states[id]) {
                .starting, .ready, .draining => return false,
                .stopped, .failed => {},
            }
        }
        return true;
    }

    pub fn stopAll(self: *Fleet) void {
        var id: u16 = 0;
        while (id < self.owned.total) : (id += 1) {
            if (self.owned.owns(id)) self.states[id] = .stopped;
        }
    }

    pub fn overall(self: *const Fleet) Overall {
        var ready: usize = 0;
        var starting: usize = 0;
        var draining: usize = 0;
        var total: usize = 0;
        var id: u16 = 0;
        while (id < self.owned.total) : (id += 1) {
            if (!self.owned.owns(id)) continue;
            total += 1;
            switch (self.states[id]) {
                .ready => ready += 1,
                .starting => starting += 1,
                .draining => draining += 1,
                .failed, .stopped => {},
            }
        }
        if (total == 0 or (ready == 0 and starting == 0 and draining == 0)) return .stopped;
        if (draining > 0) return .draining;
        if (ready == total) return .ready;
        return .partial;
    }
};

test "fleet transitions from starting to ready to partial on failure" {
    const set = try assignment.ShardSet.all(2);
    var fleet = Fleet.init(set);
    try std.testing.expectEqual(Overall.partial, fleet.overall());
    try fleet.markReady(0);
    try std.testing.expectEqual(Overall.partial, fleet.overall());
    try fleet.markReady(1);
    try std.testing.expectEqual(Overall.ready, fleet.overall());
    try fleet.markFailed(1);
    try std.testing.expectEqual(Overall.partial, fleet.overall());
    try std.testing.expectEqual(State.failed, fleet.get(1));
    try std.testing.expectEqual(State.ready, fleet.get(0));
}

test "drain stops failed shards and completes when live shards stop" {
    const set = try assignment.ShardSet.subset(3, &.{ 0, 1 });
    var fleet = Fleet.init(set);
    try fleet.markReady(0);
    try fleet.markFailed(1);
    fleet.beginDrain();
    try std.testing.expectEqual(State.draining, fleet.get(0));
    try std.testing.expectEqual(State.stopped, fleet.get(1));
    try std.testing.expect(!fleet.drainComplete());
    try fleet.setState(0, .stopped);
    try std.testing.expect(fleet.drainComplete());
    try std.testing.expectEqual(Overall.stopped, fleet.overall());
}

test "unowned shards cannot be mutated" {
    const set = try assignment.ShardSet.subset(2, &.{1});
    var fleet = Fleet.init(set);
    try std.testing.expectError(error.NotOwned, fleet.markReady(0));
    try std.testing.expectEqual(State.stopped, fleet.get(0));
}
