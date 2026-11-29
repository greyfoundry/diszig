//! Ownership fencing, crash budgets and coordinated shard reassignment.
//!
//! A generation is a label, not a lock. A slot grants ownership only through
//! `beginStart` -> `confirmReady`, and replacement requires an explicit drain
//! followed by confirmed exit (or an externally confirmed exit for an uncertain
//! worker). Stale ready frames from retired generations are rejected.

const std = @import("std");

pub const Error = error{
    InvalidShard,
    AlreadyOwned,
    NotStarting,
    NotDraining,
    StaleGeneration,
    GenerationReused,
    OwnershipUncertain,
    RestartBudgetExhausted,
    BackoffActive,
    DrainIncomplete,
    InvalidRollingChange,
};

pub const State = enum { absent, starting, live, draining, retired, uncertain };

pub const Policy = struct {
    max_restarts: u32 = 5,
    base_backoff_ms: u64 = 100,
    max_backoff_ms: u64 = 30_000,
    stable_reset_ms: u64 = 60_000,
};

pub const Slot = struct {
    state: State = .absent,
    generation: u32 = 0,
    /// Monotonic time the current live owner became ready.
    live_since_ms: ?u64 = null,
    restarts: u32 = 0,
    next_attempt_ms: u64 = 0,
};

pub const Fence = struct {
    slots: []Slot,
    policy: Policy,

    pub fn init(backing: []Slot, policy: Policy) Error!Fence {
        if (backing.len == 0) return error.InvalidShard;
        for (backing) |*slot| slot.* = .{};
        return .{ .slots = backing, .policy = policy };
    }

    fn slotFor(self: *Fence, shard: u16) Error!*Slot {
        if (shard >= self.slots.len) return error.InvalidShard;
        return &self.slots[shard];
    }

    /// Grants the starting state. A live or starting owner always wins; an
    /// uncertain owner must be externally confirmed before replacement.
    pub fn beginStart(self: *Fence, shard: u16, generation: u32, now_ms: u64) Error!void {
        const slot = try self.slotFor(shard);
        switch (slot.state) {
            .live, .starting => return error.AlreadyOwned,
            .uncertain => return error.OwnershipUncertain,
            .draining => return error.DrainIncomplete,
            .absent, .retired => {},
        }
        if (slot.restarts >= self.policy.max_restarts) return error.RestartBudgetExhausted;
        if (now_ms < slot.next_attempt_ms) return error.BackoffActive;
        if (slot.generation != 0 and generation <= slot.generation) return error.GenerationReused;
        slot.state = .starting;
        slot.generation = generation;
        slot.live_since_ms = null;
    }

    /// Accepts a ready only from the current starting generation. A ready from a
    /// retired or older generation is stale and never transfers ownership.
    pub fn confirmReady(self: *Fence, shard: u16, generation: u32, now_ms: u64) Error!void {
        const slot = try self.slotFor(shard);
        if (generation != slot.generation) return error.StaleGeneration;
        if (slot.state == .retired or slot.state == .uncertain) return error.StaleGeneration;
        if (slot.state != .starting) return error.AlreadyOwned;
        slot.state = .live;
        slot.live_since_ms = now_ms;
    }

    pub fn beginDrain(self: *Fence, shard: u16) Error!void {
        const slot = try self.slotFor(shard);
        switch (slot.state) {
            .starting, .live => slot.state = .draining,
            .draining => {},
            else => return error.NotDraining,
        }
    }

    /// Confirms a normal drained exit. Uncertain workers cannot use this path.
    pub fn confirmExit(self: *Fence, shard: u16, generation: u32, now_ms: u64) Error!void {
        _ = now_ms;
        const slot = try self.slotFor(shard);
        if (slot.state != .draining) return error.NotDraining;
        if (slot.generation != generation) return error.StaleGeneration;
        slot.state = .retired;
        slot.live_since_ms = null;
    }

    pub fn markUncertain(self: *Fence, shard: u16) Error!void {
        const slot = try self.slotFor(shard);
        if (slot.state == .retired) return error.NotStarting;
        slot.state = .uncertain;
        slot.live_since_ms = null;
    }

    /// The only path out of `uncertain`: an operator or OS-level check proves the
    /// exact generation exited. Until then no replacement may start.
    pub fn confirmExternalExit(self: *Fence, shard: u16, generation: u32) Error!void {
        const slot = try self.slotFor(shard);
        if (slot.state != .uncertain) return error.NotDraining;
        if (slot.generation != generation) return error.StaleGeneration;
        slot.state = .retired;
    }

    /// Records a crash or failed start, charges the bounded restart budget and
    /// schedules exponential backoff.
    pub fn recordCrash(self: *Fence, shard: u16, now_ms: u64) Error!u64 {
        const slot = try self.slotFor(shard);
        switch (slot.state) {
            .starting, .live => {},
            else => return error.NotStarting,
        }
        slot.state = .retired;
        slot.live_since_ms = null;
        slot.restarts += 1;
        if (slot.restarts >= self.policy.max_restarts) return error.RestartBudgetExhausted;
        const delay = backoffDelay(self.policy, slot.restarts);
        slot.next_attempt_ms = now_ms +| delay;
        return slot.next_attempt_ms;
    }

    /// Resets the crash budget after a stable live period. Call periodically.
    pub fn tick(self: *Fence, shard: u16, now_ms: u64) Error!void {
        const slot = try self.slotFor(shard);
        if (slot.state != .live) return;
        if (slot.live_since_ms) |since| {
            if (now_ms >= since and now_ms - since >= self.policy.stable_reset_ms) {
                slot.restarts = 0;
                slot.next_attempt_ms = 0;
            }
        }
    }

    pub fn canActivateRolling(self: *const Fence) bool {
        for (self.slots) |slot| {
            switch (slot.state) {
                .absent, .retired => {},
                else => return false,
            }
        }
        return true;
    }
};

fn backoffDelay(policy: Policy, attempt: u32) u64 {
    const shift: u6 = @intCast(@min(attempt, 20));
    const scaled = policy.base_backoff_ms << shift;
    return @min(scaled, policy.max_backoff_ms);
}

/// Coordinated shard-count change. New shards may not spawn until every old
/// owner has drained and exited; `Fence.canActivateRolling` proves the fence is
/// empty before activation.
pub const Rolling = struct {
    from_total: u16,
    to_total: u16,
    phase: Phase = .draining,

    pub const Phase = enum { draining, ready, active };

    pub fn plan(from_total: u16, to_total: u16) Error!Rolling {
        if (from_total == 0 or to_total == 0 or from_total == to_total) {
            return error.InvalidRollingChange;
        }
        return .{ .from_total = from_total, .to_total = to_total };
    }

    pub fn drainComplete(self: *Rolling) Error!void {
        if (self.phase != .draining) return error.DrainIncomplete;
        self.phase = .ready;
    }

    pub fn activate(self: *Rolling, fence: *const Fence) Error!void {
        if (self.phase != .ready) return error.DrainIncomplete;
        if (!fence.canActivateRolling()) return error.DrainIncomplete;
        self.phase = .active;
    }

    pub fn canSpawn(self: *const Rolling) bool {
        return self.phase == .active;
    }
};

test "one live owner and stale ready rejection" {
    var slots: [2]Slot = undefined;
    var fence = try Fence.init(&slots, .{});
    try fence.beginStart(0, 1, 0);
    try fence.confirmReady(0, 1, 10);
    try std.testing.expectError(error.AlreadyOwned, fence.beginStart(0, 2, 20));
    try std.testing.expectError(error.StaleGeneration, fence.confirmReady(0, 0, 20));
    try std.testing.expectError(error.AlreadyOwned, fence.confirmReady(0, 1, 20));

    try fence.beginDrain(0);
    try fence.confirmExit(0, 1, 30);
    try fence.beginStart(0, 2, 40);
}

test "uncertain workers fail closed until external exit confirmation" {
    var slots: [1]Slot = undefined;
    var fence = try Fence.init(&slots, .{});
    try fence.beginStart(0, 5, 0);
    try fence.markUncertain(0);
    try std.testing.expectError(error.OwnershipUncertain, fence.beginStart(0, 6, 10));
    try std.testing.expectError(error.NotDraining, fence.confirmExit(0, 5, 10));
    try std.testing.expectError(error.StaleGeneration, fence.confirmExternalExit(0, 4));
    try fence.confirmExternalExit(0, 5);
    try fence.beginStart(0, 6, 20);
}

test "crash budget backs off and exhausts" {
    var slots: [1]Slot = undefined;
    var fence = try Fence.init(&slots, .{ .max_restarts = 2, .base_backoff_ms = 100, .max_backoff_ms = 250 });
    try fence.beginStart(0, 1, 0);
    const first = try fence.recordCrash(0, 0);
    try std.testing.expectEqual(@as(u64, 200), first);
    try std.testing.expectError(error.BackoffActive, fence.beginStart(0, 2, 100));
    try fence.beginStart(0, 2, 200);
    try std.testing.expectError(error.RestartBudgetExhausted, fence.recordCrash(0, 200));
    try std.testing.expectError(error.RestartBudgetExhausted, fence.beginStart(0, 3, 1000));
}

test "rolling shard change waits for drain and empty fence" {
    var rolling = try Rolling.plan(4, 6);
    try std.testing.expect(!rolling.canSpawn());
    try rolling.drainComplete();

    var slots: [2]Slot = undefined;
    var fence = try Fence.init(&slots, .{});
    try fence.beginStart(0, 1, 0);
    try std.testing.expectError(error.DrainIncomplete, rolling.activate(&fence));
    try fence.markUncertain(0);
    try std.testing.expect(!rolling.canSpawn());
}
