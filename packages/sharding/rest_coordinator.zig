//! Shared cross-worker REST and Identify coordination.
//!
//! This is the authoritative local-limiter option: one coordinator owns the
//! token-global bucket map, global pause, Identify budget and ambiguous-write
//! ledger. Callers must serialize access (one supervisor thread or a mutex).
//! When the coordinator is lost, every new governed request fails closed.
//!
//! Uploads are counted, never buffered: payload bytes stay on the caller's data
//! channel, so the control path never grows with attachment size.

const std = @import("std");
const budgets = @import("budgets.zig");

pub const Error = error{
    CoordinatorLost,
    BucketCapacityZero,
    BucketCapacityExhausted,
    IdentifyUnavailable,
    UploadCapacityZero,
    UploadSlotsExhausted,
    InvalidUploadTicket,
    InvalidWriteKey,
};

pub const default_limit: u32 = 1;
pub const default_window_ms: u64 = 1_000;

pub const Bucket = struct {
    used: bool = false,
    key: u64 = 0,
    limit: u32 = default_limit,
    remaining: u32 = default_limit,
    reset_at_ms: u64 = 0,
};

pub const RestDecision = union(enum) {
    granted,
    wait_ms: u64,
};

pub const UploadTicket = struct {
    id: u64,
};

pub const Options = struct {
    bucket_capacity: usize = 64,
    window_ms: u64 = default_window_ms,
    session_limit: budgets.SessionStartLimit,
    max_uploads: usize = 8,
};

/// A bounded ambiguous-write ledger. `ambiguous_overflow` fails closed: once the
/// ledger cannot remember a key, no retry is allowed until the coordinator is
/// replaced and reconciled.
pub const WriteLedger = struct {
    entries: []u64,
    count: usize = 0,
    ambiguous_overflow: bool = false,

    pub fn init(backing: []u64) !WriteLedger {
        if (backing.len == 0) return error.InvalidWriteKey;
        @memset(backing, 0);
        return .{ .entries = backing };
    }

    pub fn recordAmbiguous(self: *WriteLedger, key: u64) Error!void {
        if (key == 0) return error.InvalidWriteKey;
        for (self.entries) |entry| {
            if (entry == key) return;
        }
        if (self.count == self.entries.len) {
            self.ambiguous_overflow = true;
            return error.BucketCapacityExhausted;
        }
        self.entries[self.count] = key;
        self.count += 1;
    }

    pub fn mayRetry(self: *const WriteLedger, key: u64) bool {
        if (self.ambiguous_overflow) return false;
        for (self.entries[0..self.count]) |entry| {
            if (entry == key) return false;
        }
        return true;
    }

    /// Removes an ambiguous key only after the caller reconciles it against the
    /// server with an authoritative read.
    pub fn reconcile(self: *WriteLedger, key: u64) bool {
        for (self.entries[0..self.count], 0..) |entry, index| {
            if (entry != key) continue;
            self.entries[index] = self.entries[self.count - 1];
            self.count -= 1;
            return true;
        }
        return false;
    }
};

pub const Coordinator = struct {
    buckets: []Bucket,
    window_ms: u64,
    global_pause_until_ms: u64 = 0,
    closed: bool = false,
    identify: budgets.Budget,
    upload_capacity: usize,
    active_uploads: usize = 0,
    next_upload_id: u64 = 1,
    writes: WriteLedger,

    pub fn init(backing: []Bucket, write_backing: []u64, options: Options, now_ms: u64) !Coordinator {
        if (backing.len == 0) return error.BucketCapacityZero;
        if (options.max_uploads == 0) return error.UploadCapacityZero;
        for (backing) |*bucket| bucket.* = .{};
        return .{
            .buckets = backing,
            .window_ms = options.window_ms,
            .identify = try budgets.Budget.init(options.session_limit, now_ms),
            .upload_capacity = options.max_uploads,
            .writes = try WriteLedger.init(write_backing),
        };
    }

    /// Coordinator loss is terminal for this instance: every governed request
    /// fails until a supervisor installs a revalidated replacement.
    pub fn close(self: *Coordinator) void {
        self.closed = true;
        self.active_uploads = 0;
    }

    pub fn isClosed(self: *const Coordinator) bool {
        return self.closed;
    }

    pub fn globalPauseRemaining(self: *const Coordinator, now_ms: u64) u64 {
        if (self.closed or now_ms >= self.global_pause_until_ms) return 0;
        return self.global_pause_until_ms - now_ms;
    }

    /// Applies a global 429 to every bucket. Local bucket state is retained.
    pub fn reportGlobal429(self: *Coordinator, retry_after_ms: u64, now_ms: u64) void {
        self.global_pause_until_ms = now_ms +| retry_after_ms;
    }

    /// Learns the server's bucket for a route key.
    pub fn reportBucket(
        self: *Coordinator,
        key: u64,
        limit: u32,
        remaining: u32,
        reset_after_ms: u64,
        now_ms: u64,
    ) Error!void {
        if (self.closed) return error.CoordinatorLost;
        if (key == 0 or limit == 0) return error.BucketCapacityExhausted;
        const bucket = try self.bucketFor(key, now_ms);
        bucket.limit = limit;
        bucket.remaining = @min(remaining, limit);
        bucket.reset_at_ms = now_ms +| reset_after_ms;
    }

    /// Acquires one REST permission for a route key.
    pub fn grantRest(self: *Coordinator, key: u64, now_ms: u64) Error!RestDecision {
        if (self.closed) return error.CoordinatorLost;
        if (key == 0) return error.InvalidWriteKey;
        if (now_ms < self.global_pause_until_ms) {
            return .{ .wait_ms = self.global_pause_until_ms - now_ms };
        }
        const bucket = try self.bucketFor(key, now_ms);
        if (now_ms >= bucket.reset_at_ms) {
            bucket.remaining = bucket.limit;
            bucket.reset_at_ms = now_ms +| self.window_ms;
        }
        if (bucket.remaining == 0) {
            return .{ .wait_ms = bucket.reset_at_ms -| now_ms };
        }
        bucket.remaining -= 1;
        return .granted;
    }

    /// Shares the one token-global Identify budget across workers.
    pub fn grantIdentify(self: *Coordinator, shard_id: u16, now_ms: u64) Error!budgets.Grant {
        if (self.closed) return error.CoordinatorLost;
        return self.identify.tryIdentify(shard_id, now_ms) catch return error.IdentifyUnavailable;
    }

    pub fn revalidateIdentify(
        self: *Coordinator,
        limit: budgets.SessionStartLimit,
        now_ms: u64,
    ) Error!void {
        if (self.closed) return error.CoordinatorLost;
        self.identify.revalidate(limit, now_ms) catch return error.IdentifyUnavailable;
    }

    pub fn beginUpload(self: *Coordinator) Error!UploadTicket {
        if (self.closed) return error.CoordinatorLost;
        if (self.active_uploads >= self.upload_capacity) return error.UploadSlotsExhausted;
        const ticket = UploadTicket{ .id = self.next_upload_id };
        self.next_upload_id +%= 1;
        if (self.next_upload_id == 0) self.next_upload_id = 1;
        self.active_uploads += 1;
        return ticket;
    }

    /// Completion or cancellation both reclaim the slot; no payload is stored.
    pub fn finishUpload(self: *Coordinator, ticket: UploadTicket) Error!void {
        if (self.active_uploads == 0) return error.InvalidUploadTicket;
        // Tickets are opaque; only the coordinator's live count is authoritative.
        _ = ticket;
        self.active_uploads -= 1;
    }

    pub fn activeUploads(self: *const Coordinator) usize {
        return self.active_uploads;
    }

    pub fn recordAmbiguousWrite(self: *Coordinator, key: u64) Error!void {
        if (self.closed) return error.CoordinatorLost;
        return self.writes.recordAmbiguous(key);
    }

    pub fn mayRetryWrite(self: *const Coordinator, key: u64) bool {
        if (self.closed) return false;
        return self.writes.mayRetry(key);
    }

    pub fn reconcileWrite(self: *Coordinator, key: u64) bool {
        return self.writes.reconcile(key);
    }

    fn bucketFor(self: *Coordinator, key: u64, now_ms: u64) Error!*Bucket {
        for (self.buckets) |*bucket| {
            if (bucket.used and bucket.key == key) return bucket;
        }
        for (self.buckets) |*bucket| {
            if (!bucket.used) {
                bucket.* = .{
                    .used = true,
                    .key = key,
                    .limit = default_limit,
                    .remaining = default_limit,
                    .reset_at_ms = now_ms +| self.window_ms,
                };
                return bucket;
            }
        }
        return error.BucketCapacityExhausted;
    }
};

test "two workers share bucket exhaustion and global pause" {
    var buckets: [2]Bucket = undefined;
    var writes: [4]u64 = undefined;
    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
    }, 0);

    try coordinator.reportBucket(7, 1, 1, 1_000, 0);
    const first = try coordinator.grantRest(7, 10);
    switch (first) {
        .granted => {},
        .wait_ms => return error.UnexpectedWait,
    }
    const wait = try coordinator.grantRest(7, 20);
    try std.testing.expect(wait.wait_ms > 0);

    coordinator.reportGlobal429(5_000, 20);
    try std.testing.expectEqual(@as(u64, 5_000), coordinator.globalPauseRemaining(20));
    const paused = try coordinator.grantRest(8, 20);
    try std.testing.expectEqual(@as(u64, 5_000), paused.wait_ms);
}

test "coordinator loss fails closed" {
    var buckets: [1]Bucket = undefined;
    var writes: [1]u64 = undefined;
    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
    }, 0);
    coordinator.close();
    try std.testing.expectError(error.CoordinatorLost, coordinator.grantRest(1, 0));
    try std.testing.expectError(error.CoordinatorLost, coordinator.grantIdentify(0, 0));
    try std.testing.expectError(error.CoordinatorLost, coordinator.beginUpload());
    try std.testing.expect(!coordinator.mayRetryWrite(1));
}

test "ambiguous writes are not retried until reconciled" {
    var buckets: [1]Bucket = undefined;
    var writes: [1]u64 = undefined;
    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
    }, 0);
    try coordinator.recordAmbiguousWrite(9);
    try std.testing.expect(!coordinator.mayRetryWrite(9));
    try std.testing.expect(coordinator.mayRetryWrite(10));
    try std.testing.expect(coordinator.reconcileWrite(9));
    try std.testing.expect(coordinator.mayRetryWrite(9));
}

test "upload slots reclaim on cancellation and never store payloads" {
    var buckets: [1]Bucket = undefined;
    var writes: [1]u64 = undefined;
    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
        .max_uploads = 1,
    }, 0);
    const ticket = try coordinator.beginUpload();
    try std.testing.expectError(error.UploadSlotsExhausted, coordinator.beginUpload());
    try coordinator.finishUpload(ticket);
    try std.testing.expectEqual(@as(usize, 0), coordinator.activeUploads());
    _ = try coordinator.beginUpload();
}
