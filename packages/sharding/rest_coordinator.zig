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
    UploadCapacityTooLarge,
    UploadSlotsExhausted,
    InvalidUploadTicket,
    InvalidWriteKey,
};

pub const default_limit: u32 = 1;
pub const default_window_ms: u64 = 1_000;
/// Upper bound for live upload permits. Discord's practical concurrency is far
/// below this; the fixed array keeps permit identity allocation-free.
pub const max_uploads_bound: usize = 64;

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
    upload_slots: [max_uploads_bound]u64 = @splat(0),
    writes: WriteLedger,

    pub fn init(backing: []Bucket, write_backing: []u64, options: Options, now_ms: u64) !Coordinator {
        if (backing.len == 0) return error.BucketCapacityZero;
        if (options.max_uploads == 0) return error.UploadCapacityZero;
        if (options.max_uploads > max_uploads_bound) return error.UploadCapacityTooLarge;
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
        @memset(self.upload_slots[0..self.upload_capacity], 0);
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
        var free_index: ?usize = null;
        for (self.upload_slots[0..self.upload_capacity], 0..) |slot, index| {
            if (slot == 0) {
                free_index = index;
                break;
            }
        }
        const index = free_index orelse return error.UploadSlotsExhausted;
        const id = self.nextUniqueUploadId();
        self.upload_slots[index] = id;
        self.active_uploads += 1;
        return .{ .id = id };
    }

    /// Completion or cancellation both reclaim the slot; no payload is stored.
    /// The ticket must match a live permit. A duplicate, stale or forged finish
    /// cannot release another upload's capacity.
    pub fn finishUpload(self: *Coordinator, ticket: UploadTicket) Error!void {
        if (ticket.id == 0) return error.InvalidUploadTicket;
        for (self.upload_slots[0..self.upload_capacity], 0..) |slot, index| {
            if (slot != ticket.id) continue;
            self.upload_slots[index] = 0;
            self.active_uploads -= 1;
            return;
        }
        return error.InvalidUploadTicket;
    }

    fn nextUniqueUploadId(self: *Coordinator) u64 {
        var id = self.next_upload_id;
        while (true) {
            if (id == 0) {
                id = 1;
                continue;
            }
            var live = false;
            for (self.upload_slots[0..self.upload_capacity]) |slot| {
                if (slot == id) {
                    live = true;
                    break;
                }
            }
            if (!live) break;
            id +%= 1;
        }
        self.next_upload_id = id +% 1;
        if (self.next_upload_id == 0) self.next_upload_id = 1;
        return id;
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

test "duplicate and forged upload finishes cannot release another permit" {
    var buckets: [1]Bucket = undefined;
    var writes: [1]u64 = undefined;
    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
        .max_uploads = 2,
    }, 0);

    const first = try coordinator.beginUpload();
    const second = try coordinator.beginUpload();
    try std.testing.expect(first.id != second.id);
    try std.testing.expectEqual(@as(usize, 2), coordinator.activeUploads());

    try coordinator.finishUpload(first);
    try std.testing.expectEqual(@as(usize, 1), coordinator.activeUploads());
    try std.testing.expectError(error.InvalidUploadTicket, coordinator.finishUpload(first));
    try std.testing.expectEqual(@as(usize, 1), coordinator.activeUploads());
    try std.testing.expectError(error.InvalidUploadTicket, coordinator.finishUpload(.{ .id = 0 }));
    try std.testing.expectError(error.InvalidUploadTicket, coordinator.finishUpload(.{ .id = 999_999 }));
    try std.testing.expectEqual(@as(usize, 1), coordinator.activeUploads());

    try coordinator.finishUpload(second);
    try std.testing.expectEqual(@as(usize, 0), coordinator.activeUploads());
}

test "upload ids wrap without colliding with live permits" {
    var buckets: [1]Bucket = undefined;
    var writes: [1]u64 = undefined;
    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
        .max_uploads = 3,
    }, 0);

    coordinator.next_upload_id = std.math.maxInt(u64);
    const last = try coordinator.beginUpload();
    try std.testing.expectEqual(std.math.maxInt(u64), last.id);
    const wrapped = try coordinator.beginUpload();
    try std.testing.expectEqual(@as(u64, 1), wrapped.id);

    coordinator.next_upload_id = last.id;
    const skipped = try coordinator.beginUpload();
    try std.testing.expect(skipped.id != last.id);
    try std.testing.expectEqual(@as(u64, 2), skipped.id);
}

test "upload capacity is bounded and close invalidates live tickets" {
    var buckets: [1]Bucket = undefined;
    var writes: [1]u64 = undefined;
    try std.testing.expectError(
        error.UploadCapacityTooLarge,
        Coordinator.init(&buckets, &writes, .{
            .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
            .max_uploads = max_uploads_bound + 1,
        }, 0),
    );

    var coordinator = try Coordinator.init(&buckets, &writes, .{
        .session_limit = .{ .total = 1, .remaining = 1, .reset_after_ms = 1_000, .max_concurrency = 1 },
        .max_uploads = 2,
    }, 0);
    const ticket = try coordinator.beginUpload();
    coordinator.close();
    try std.testing.expectError(error.InvalidUploadTicket, coordinator.finishUpload(ticket));
    try std.testing.expectError(error.CoordinatorLost, coordinator.beginUpload());
}
