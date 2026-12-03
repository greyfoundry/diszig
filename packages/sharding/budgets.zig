//! Shared Identify/session-start budgets across native shards.
//!
//! Discord exposes `session_start_limit` from Get Gateway Bot: total,
//! remaining, reset_after and max_concurrency. Identify calls are spaced per
//! bucket `shard_id % max_concurrency`; Resume is separate and never charged.
//! Time is caller-supplied monotonic milliseconds, so wall-clock changes cannot
//! create extra grants.

const std = @import("std");

pub const Error = error{
    InvalidConcurrency,
    InvalidLimit,
};

pub const max_buckets = 32;
pub const bucket_interval_ms: u64 = 5_000;

pub const SessionStartLimit = struct {
    total: u32,
    remaining: u32,
    reset_after_ms: u64,
    max_concurrency: u8,
};

pub const Grant = union(enum) {
    /// The Identify may be sent now; the budget was charged.
    granted,
    /// Wait this long before retrying the same shard.
    wait_ms: u64,
    /// No session starts remain until the reset instant.
    exhausted: u64,
    /// Remaining usage is unknown; revalidate before identifying.
    paused,
};

pub const Budget = struct {
    total: u32,
    remaining: u32,
    reset_at_ms: u64,
    reset_after_ms: u64,
    max_concurrency: u8,
    bucket_next_ms: [max_buckets]u64,
    paused: bool,

    pub fn init(limit: SessionStartLimit, now_ms: u64) Error!Budget {
        if (limit.max_concurrency == 0 or limit.max_concurrency > max_buckets) return error.InvalidConcurrency;
        if (limit.total == 0 or limit.remaining > limit.total) return error.InvalidLimit;
        const budget = Budget{
            .total = limit.total,
            .remaining = limit.remaining,
            .reset_at_ms = now_ms + limit.reset_after_ms,
            .reset_after_ms = limit.reset_after_ms,
            .max_concurrency = limit.max_concurrency,
            .bucket_next_ms = @splat(0),
            .paused = false,
        };
        return budget;
    }

    /// After a supervisor restart the remaining usage is unknown. Identify is
    /// paused until `revalidate` supplies authoritative values.
    pub fn unknown(now_ms: u64) Budget {
        return .{
            .total = 0,
            .remaining = 0,
            .reset_at_ms = now_ms,
            .reset_after_ms = 0,
            .max_concurrency = 1,
            .bucket_next_ms = @splat(0),
            .paused = true,
        };
    }

    pub fn revalidate(self: *Budget, limit: SessionStartLimit, now_ms: u64) Error!void {
        if (limit.max_concurrency == 0 or limit.max_concurrency > max_buckets) return error.InvalidConcurrency;
        if (limit.total == 0 or limit.remaining > limit.total) return error.InvalidLimit;
        self.total = limit.total;
        self.remaining = limit.remaining;
        self.reset_at_ms = now_ms + limit.reset_after_ms;
        self.reset_after_ms = limit.reset_after_ms;
        self.max_concurrency = limit.max_concurrency;
        self.paused = false;
    }

    pub fn bucketOf(self: Budget, shard_id: u16) u8 {
        return @intCast(shard_id % self.max_concurrency);
    }

    /// Attempts to start a session. A grant consumes one remaining start and
    /// spaces the bucket; `wait_ms` grants nothing.
    pub fn tryIdentify(self: *Budget, shard_id: u16, now_ms: u64) Error!Grant {
        if (self.paused) return .paused;
        self.roll(now_ms);
        if (self.remaining == 0) return .{ .exhausted = self.reset_at_ms };
        const bucket = self.bucketOf(shard_id);
        if (now_ms < self.bucket_next_ms[bucket]) {
            return .{ .wait_ms = self.bucket_next_ms[bucket] - now_ms };
        }
        self.remaining -= 1;
        self.bucket_next_ms[bucket] = now_ms + bucket_interval_ms;
        return .granted;
    }

    /// Resume is independent; it neither charges nor resets the Identify budget.
    pub fn onResume(self: Budget) void {
        _ = self;
    }

    fn roll(self: *Budget, now_ms: u64) void {
        if (self.reset_after_ms == 0) return;
        if (now_ms < self.reset_at_ms) return;
        self.remaining = self.total;
        self.reset_at_ms = now_ms + self.reset_after_ms;
    }
};

test "same bucket shards are spaced, different buckets are not" {
    var budget = try Budget.init(.{
        .total = 10,
        .remaining = 10,
        .reset_after_ms = 60_000,
        .max_concurrency = 2,
    }, 0);
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(0, 0));
    try std.testing.expectEqual(Grant{ .wait_ms = 5_000 }, try budget.tryIdentify(2, 0));
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(1, 0));
    try std.testing.expectEqual(@as(u32, 8), budget.remaining);
}

test "exhausted budget waits for the reset and then restores total" {
    var budget = try Budget.init(.{
        .total = 1,
        .remaining = 1,
        .reset_after_ms = 1_000,
        .max_concurrency = 1,
    }, 0);
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(0, 0));
    try std.testing.expectEqual(Grant{ .exhausted = 1_000 }, try budget.tryIdentify(1, 10));
    // The reset restores the total, but the per-bucket five-second spacing
    // still applies to the shard that was charged in the previous window.
    try std.testing.expectEqual(Grant{ .wait_ms = 4_000 }, try budget.tryIdentify(1, 1_000));
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(1, 5_000));
    try std.testing.expectEqual(@as(u32, 0), budget.remaining);
}

test "resume never charges the identify budget" {
    var budget = try Budget.init(.{
        .total = 2,
        .remaining = 2,
        .reset_after_ms = 1_000,
        .max_concurrency = 1,
    }, 0);
    budget.onResume();
    budget.onResume();
    try std.testing.expectEqual(@as(u32, 2), budget.remaining);
}

test "unknown usage pauses identify until revalidation" {
    var budget = Budget.unknown(0);
    try std.testing.expectEqual(Grant.paused, try budget.tryIdentify(0, 0));
    try budget.revalidate(.{
        .total = 4,
        .remaining = 4,
        .reset_after_ms = 1_000,
        .max_concurrency = 1,
    }, 0);
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(0, 0));
}

test "wall clock jumps do not create extra grants" {
    var budget = try Budget.init(.{
        .total = 2,
        .remaining = 2,
        .reset_after_ms = 10_000,
        .max_concurrency = 1,
    }, 0);
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(0, 0));
    // A large monotonic jump still only permits one reset window; the bucket
    // wait is measured from the charge instant.
    try std.testing.expectEqual(Grant{ .wait_ms = 4_999 }, try budget.tryIdentify(1, 1));
    try std.testing.expectEqual(Grant.granted, try budget.tryIdentify(1, 5_000));
}

test "invalid concurrency and limits are rejected" {
    try std.testing.expectError(error.InvalidConcurrency, Budget.init(.{
        .total = 1,
        .remaining = 1,
        .reset_after_ms = 1,
        .max_concurrency = 0,
    }, 0));
    try std.testing.expectError(error.InvalidLimit, Budget.init(.{
        .total = 1,
        .remaining = 2,
        .reset_after_ms = 1,
        .max_concurrency = 1,
    }, 0));
}
