//! Durable giveaway lifecycle with wall-clock deadlines.
//!
//! The caller stores the encoded record through `client.store.Backend`; the
//! compare-and-swap revision prevents two workers from applying the same
//! transition. Wall-clock milliseconds are durable; monotonic time is only for
//! local waits and must never be persisted.
//!
//! Transitions are explicit: `scheduled -> running -> paused -> running ->
//! ended`, with `canceled` reachable before `ended`. Invalid transitions return
//! an error and change nothing.

const std = @import("std");
const store = @import("store.zig");

pub const State = enum(u8) {
    scheduled = 0,
    running = 1,
    paused = 2,
    ended = 3,
    canceled = 4,
};

pub const max_winners = 25;

pub const Error = error{
    InvalidTransition,
    InvalidDuration,
    InvalidWinnerCount,
    NoSpaceForWinner,
    InvalidEncoding,
};

pub const Lifecycle = struct {
    state: State = .scheduled,
    ends_at_ms: i64 = 0,
    /// Remaining duration while paused; null while running.
    paused_remaining_ms: ?i64 = null,
    winner_count: u8 = 0,
    winners: [max_winners]u64 = undefined,
    /// Set once the end result has been announced, so a crash between ending
    /// and announcing is retried exactly once by the next owner.
    announced: bool = false,

    pub fn start(now_ms: i64, duration_ms: i64) Error!Lifecycle {
        if (duration_ms <= 0) return error.InvalidDuration;
        return .{
            .state = .running,
            .ends_at_ms = std.math.add(i64, now_ms, duration_ms) catch return error.InvalidDuration,
        };
    }

    pub fn pause(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state != .running) return error.InvalidTransition;
        self.paused_remaining_ms = @max(0, self.ends_at_ms - now_ms);
        self.state = .paused;
    }

    pub fn unpause(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state != .paused) return error.InvalidTransition;
        const remaining = self.paused_remaining_ms orelse 0;
        self.ends_at_ms = std.math.add(i64, now_ms, remaining) catch return error.InvalidDuration;
        self.paused_remaining_ms = null;
        self.state = .running;
    }

    pub fn cancel(self: *Lifecycle) Error!void {
        if (self.state == .ended or self.state == .canceled) return error.InvalidTransition;
        self.state = .canceled;
        self.paused_remaining_ms = null;
    }

    pub fn end(self: *Lifecycle) Error!void {
        if (self.state != .running and self.state != .paused) return error.InvalidTransition;
        self.state = .ended;
        self.paused_remaining_ms = null;
    }
    /// True when a running giveaway has reached its durable deadline.
    pub fn isDue(self: Lifecycle, now_ms: i64) bool {
        return self.state == .running and now_ms >= self.ends_at_ms;
    }

    pub fn remainingMs(self: Lifecycle, now_ms: i64) i64 {
        if (self.state == .paused) return self.paused_remaining_ms orelse 0;
        if (self.state != .running) return 0;
        return @max(0, self.ends_at_ms - now_ms);
    }

    pub fn addWinner(self: *Lifecycle, user_id: u64) Error!void {
        if (self.state != .ended) return error.InvalidTransition;
        if (self.winner_count >= max_winners) return error.NoSpaceForWinner;
        for (self.winners[0..self.winner_count]) |winner| {
            if (winner == user_id) return;
        }
        self.winners[self.winner_count] = user_id;
        self.winner_count += 1;
    }

    /// Marks the result announced so a repeated recovery does not announce it
    /// again.
    pub fn markAnnounced(self: *Lifecycle) Error!void {
        if (self.state != .ended) return error.InvalidTransition;
        self.announced = true;
    }

    /// Stable little-endian encoding for the CAS backend.
    pub fn encode(self: Lifecycle, buffer: []u8) Error![]const u8 {
        const size = 3 + 1 + 8 + 8 + 1 + @as(usize, self.winner_count) * 8;
        if (buffer.len < size) return error.InvalidEncoding;
        buffer[0] = 'G';
        buffer[1] = 'W';
        buffer[2] = '1';
        buffer[3] = @as(u8, @backingInt(self.state)) | @as(u8, if (self.announced) 0x80 else 0);
        std.mem.writeInt(i64, buffer[4..12], self.ends_at_ms, .little);
        std.mem.writeInt(i64, buffer[12..20], self.paused_remaining_ms orelse -1, .little);
        buffer[20] = self.winner_count;
        for (self.winners[0..self.winner_count], 0..) |winner, index| {
            std.mem.writeInt(u64, buffer[21 + index * 8 ..][0..8], winner, .little);
        }
        return buffer[0..size];
    }

    pub fn decode(bytes: []const u8) Error!Lifecycle {
        if (bytes.len < 21) return error.InvalidEncoding;
        if (bytes[0] != 'G' or bytes[1] != 'W' or bytes[2] != '1') return error.InvalidEncoding;
        const state_raw = bytes[3];
        const state = std.enums.fromInt(State, state_raw & 0x7F) orelse return error.InvalidEncoding;
        const ends_at = std.mem.readInt(i64, bytes[4..12], .little);
        const paused_raw = std.mem.readInt(i64, bytes[12..20], .little);
        const count = bytes[20];
        if (count > max_winners) return error.InvalidEncoding;
        const size = 21 + @as(usize, count) * 8;
        if (bytes.len != size) return error.InvalidEncoding;

        var value = Lifecycle{
            .state = state,
            .ends_at_ms = ends_at,
            .paused_remaining_ms = if (paused_raw < 0) null else paused_raw,
            .winner_count = count,
            .announced = (state_raw & 0x80) != 0,
        };
        for (0..count) |index| {
            value.winners[index] = std.mem.readInt(u64, bytes[21 + index * 8 ..][0..8], .little);
        }
        return value;
    }
};

pub const Loaded = struct {
    lifecycle: Lifecycle,
    revision: store.Revision,
};

/// Loads and decodes a lifecycle record.
pub fn load(backend: store.Backend, allocator: std.mem.Allocator, key: []const u8) !?Loaded {
    var record = (try backend.load(allocator, key)) orelse return null;
    defer record.deinit(allocator);
    return .{ .lifecycle = try Lifecycle.decode(record.value), .revision = record.revision };
}

/// Encodes and stores a lifecycle with CAS. `expected` must match the revision
/// the caller loaded, so two workers cannot both apply a transition.
pub fn persist(
    backend: store.Backend,
    key: []const u8,
    lifecycle: Lifecycle,
    expected: ?store.Revision,
) !store.Revision {
    var buffer: [21 + max_winners * 8]u8 = undefined;
    const bytes = try lifecycle.encode(&buffer);
    return backend.compareAndSwap(key, expected, bytes);
}

pub const Recovery = struct {
    lifecycle: Lifecycle,
    revision: store.Revision,
    /// True when the lifecycle ended but the result was not announced.
    needs_announcement: bool,
};

/// Loads a persisted lifecycle for crash recovery. A caller that takes over a
/// due or ended record must retry the announcement exactly once and then
/// `markAnnounced`.
pub fn recover(backend: store.Backend, allocator: std.mem.Allocator, key: []const u8) !?Recovery {
    const loaded = (try load(backend, allocator, key)) orelse return null;
    return .{
        .lifecycle = loaded.lifecycle,
        .revision = loaded.revision,
        .needs_announcement = loaded.lifecycle.state == .ended and !loaded.lifecycle.announced,
    };
}

const testing = std.testing;

test "pause and resume preserve the remaining wall-clock duration" {
    var lifecycle = try Lifecycle.start(1_000, 60_000);
    try testing.expect(!lifecycle.isDue(60_999));
    try testing.expect(lifecycle.isDue(61_000));

    try lifecycle.pause(31_000);
    try testing.expectEqual(State.paused, lifecycle.state);
    try testing.expectEqual(@as(i64, 30_000), lifecycle.remainingMs(999_999));
    try testing.expect(!lifecycle.isDue(999_999));

    try lifecycle.unpause(100_000);
    try testing.expectEqual(@as(i64, 130_000), lifecycle.ends_at_ms);
    try testing.expectEqual(State.running, lifecycle.state);
}

test "invalid transitions change nothing" {
    var lifecycle = try Lifecycle.start(0, 1_000);
    try testing.expectError(error.InvalidTransition, lifecycle.unpause(0));
    try lifecycle.cancel();
    try testing.expectError(error.InvalidTransition, lifecycle.end());
    try testing.expectError(error.InvalidTransition, lifecycle.pause(0));

    var scheduled: Lifecycle = .{};
    try testing.expectError(error.InvalidTransition, scheduled.pause(0));
    try testing.expectError(error.InvalidDuration, Lifecycle.start(0, 0));
}

test "winners are distinct and bounded" {
    var lifecycle = try Lifecycle.start(0, 1_000);
    try testing.expectError(error.InvalidTransition, lifecycle.addWinner(1));
    try lifecycle.end();
    try lifecycle.addWinner(7);
    try lifecycle.addWinner(7);
    try testing.expectEqual(@as(u8, 1), lifecycle.winner_count);
    try lifecycle.addWinner(std.math.maxInt(u64));
    try testing.expectEqual(@as(u8, 2), lifecycle.winner_count);
}

test "encoding round-trips and rejects corruption" {
    var lifecycle = try Lifecycle.start(5_000, 10_000);
    try lifecycle.end();
    try lifecycle.addWinner(42);
    var buffer: [21 + max_winners * 8]u8 = undefined;
    const bytes = try lifecycle.encode(&buffer);

    const decoded = try Lifecycle.decode(bytes);
    try testing.expectEqual(State.ended, decoded.state);
    try testing.expectEqual(@as(u8, 1), decoded.winner_count);
    try testing.expectEqual(@as(u64, 42), decoded.winners[0]);

    var corrupt: [21 + max_winners * 8]u8 = undefined;
    @memcpy(corrupt[0..bytes.len], bytes);
    corrupt[0] = 'X';
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(corrupt[0..bytes.len]));
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(bytes[0 .. bytes.len - 1]));
}

test "CAS storage serializes competing transitions" {
    var memory = try store.MemoryStore.init(testing.allocator, 4, 64, 512);
    defer memory.deinit();
    const backend = memory.backend();

    const lifecycle = try Lifecycle.start(0, 1_000);
    const revision = try persist(backend, "giveaway:1", lifecycle, null);
    const loaded = (try load(backend, testing.allocator, "giveaway:1")).?;
    try testing.expectEqual(revision, loaded.revision);

    var paused = loaded.lifecycle;
    try paused.pause(500);
    _ = try persist(backend, "giveaway:1", paused, loaded.revision);
    try testing.expectError(error.Conflict, persist(backend, "giveaway:1", loaded.lifecycle, loaded.revision));
}

test "recovery reports exactly one pending announcement" {
    var memory = try store.MemoryStore.init(testing.allocator, 4, 64, 512);
    defer memory.deinit();
    const backend = memory.backend();

    var lifecycle = try Lifecycle.start(0, 1_000);
    try lifecycle.end();
    try lifecycle.addWinner(7);
    _ = try persist(backend, "giveaway:2", lifecycle, null);

    const first = (try recover(backend, testing.allocator, "giveaway:2")).?;
    try testing.expect(first.needs_announcement);
    try testing.expectEqual(@as(u8, 1), first.lifecycle.winner_count);

    var announced = first.lifecycle;
    try announced.markAnnounced();
    _ = try persist(backend, "giveaway:2", announced, first.revision);

    const second = (try recover(backend, testing.allocator, "giveaway:2")).?;
    try testing.expect(!second.needs_announcement);
    try testing.expectEqual(@as(u8, 1), second.lifecycle.winner_count);
}
test "two workers cannot both end the same giveaway" {
    var memory = try store.MemoryStore.init(testing.allocator, 4, 64, 512);
    defer memory.deinit();
    const backend = memory.backend();

    _ = try persist(backend, "giveaway:3", try Lifecycle.start(0, 1_000), null);
    const first = (try load(backend, testing.allocator, "giveaway:3")).?;
    const second = (try load(backend, testing.allocator, "giveaway:3")).?;
    try testing.expectEqual(first.revision, second.revision);

    var ended_first = first.lifecycle;
    try ended_first.end();
    _ = try persist(backend, "giveaway:3", ended_first, first.revision);

    var ended_second = second.lifecycle;
    try ended_second.end();
    try testing.expectError(
        error.Conflict,
        persist(backend, "giveaway:3", ended_second, second.revision),
    );
}
