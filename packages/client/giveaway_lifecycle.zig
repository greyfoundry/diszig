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
//!
//! Every successful transition appends to a bounded in-record audit trail
//! (`max_audit` entries, oldest dropped first). Records encode as "GW2" with
//! the trail and still decode "GW1" records, which carry no trail.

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
pub const max_audit = 32;

/// Transitions that the audit trail records.
pub const Transition = enum(u8) {
    start = 0,
    pause = 1,
    unpause = 2,
    cancel = 3,
    end = 4,
    announce = 5,
};

pub const AuditEntry = struct {
    kind: Transition,
    at_ms: i64,
};

/// Encoded size of the largest legal record: GW2 header, winners, audit count
/// and a full audit trail.
pub const max_encoded_bytes: usize =
    21 + max_winners * 8 + 1 + max_audit * 9;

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
    /// Newest transitions last. Bounded: once `max_audit` entries exist the
    /// oldest is dropped so the most recent history survives.
    audit: [max_audit]AuditEntry = undefined,
    audit_count: u8 = 0,

    pub fn start(now_ms: i64, duration_ms: i64) Error!Lifecycle {
        if (duration_ms <= 0) return error.InvalidDuration;
        var lifecycle = Lifecycle{
            .state = .running,
            .ends_at_ms = std.math.add(i64, now_ms, duration_ms) catch return error.InvalidDuration,
        };
        lifecycle.record(.start, now_ms);
        return lifecycle;
    }

    /// Appends a transition to the bounded trail, dropping the oldest entry
    /// when the trail is full.
    fn record(self: *Lifecycle, kind: Transition, at_ms: i64) void {
        if (self.audit_count >= max_audit) {
            std.mem.copyForwards(
                AuditEntry,
                self.audit[0 .. max_audit - 1],
                self.audit[1..max_audit],
            );
            self.audit_count = max_audit - 1;
        }
        self.audit[self.audit_count] = .{ .kind = kind, .at_ms = at_ms };
        self.audit_count += 1;
    }

    pub fn auditEntries(self: Lifecycle) []const AuditEntry {
        return self.audit[0..self.audit_count];
    }

    pub fn pause(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state != .running) return error.InvalidTransition;
        self.paused_remaining_ms = @max(0, self.ends_at_ms - now_ms);
        self.state = .paused;
        self.record(.pause, now_ms);
    }

    pub fn unpause(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state != .paused) return error.InvalidTransition;
        const remaining = self.paused_remaining_ms orelse 0;
        self.ends_at_ms = std.math.add(i64, now_ms, remaining) catch return error.InvalidDuration;
        self.paused_remaining_ms = null;
        self.state = .running;
        self.record(.unpause, now_ms);
    }

    pub fn cancel(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state == .ended or self.state == .canceled) return error.InvalidTransition;
        self.state = .canceled;
        self.paused_remaining_ms = null;
        self.record(.cancel, now_ms);
    }

    pub fn end(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state != .running and self.state != .paused) return error.InvalidTransition;
        self.state = .ended;
        self.paused_remaining_ms = null;
        self.record(.end, now_ms);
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
    pub fn markAnnounced(self: *Lifecycle, now_ms: i64) Error!void {
        if (self.state != .ended) return error.InvalidTransition;
        self.announced = true;
        self.record(.announce, now_ms);
    }

    /// Stable little-endian encoding for the CAS backend. Always emits "GW2";
    /// `decode` accepts both "GW2" and the audit-free "GW1".
    pub fn encode(self: Lifecycle, buffer: []u8) Error![]const u8 {
        if (self.winner_count > max_winners or self.audit_count > max_audit) {
            return error.InvalidEncoding;
        }
        const winners_bytes = @as(usize, self.winner_count) * 8;
        const audit_bytes = @as(usize, self.audit_count) * 9;
        const size = 22 + winners_bytes + audit_bytes;
        if (buffer.len < size) return error.InvalidEncoding;
        buffer[0] = 'G';
        buffer[1] = 'W';
        buffer[2] = '2';
        buffer[3] = @as(u8, @backingInt(self.state)) | @as(u8, if (self.announced) 0x80 else 0);
        std.mem.writeInt(i64, buffer[4..12], self.ends_at_ms, .little);
        std.mem.writeInt(i64, buffer[12..20], self.paused_remaining_ms orelse -1, .little);
        buffer[20] = self.winner_count;
        for (self.winners[0..self.winner_count], 0..) |winner, index| {
            std.mem.writeInt(u64, buffer[21 + index * 8 ..][0..8], winner, .little);
        }
        buffer[21 + winners_bytes] = self.audit_count;
        var offset = 22 + winners_bytes;
        for (self.audit[0..self.audit_count]) |entry| {
            buffer[offset] = @backingInt(entry.kind);
            std.mem.writeInt(i64, buffer[offset + 1 ..][0..8], entry.at_ms, .little);
            offset += 9;
        }
        return buffer[0..size];
    }

    pub fn decode(bytes: []const u8) Error!Lifecycle {
        if (bytes.len < 21) return error.InvalidEncoding;
        if (bytes[0] != 'G' or bytes[1] != 'W') return error.InvalidEncoding;
        const version = bytes[2];
        if (version != '1' and version != '2') return error.InvalidEncoding;
        const state_raw = bytes[3];
        const state = std.enums.fromInt(State, state_raw & 0x7F) orelse return error.InvalidEncoding;
        const ends_at = std.mem.readInt(i64, bytes[4..12], .little);
        const paused_raw = std.mem.readInt(i64, bytes[12..20], .little);
        const count = bytes[20];
        if (count > max_winners) return error.InvalidEncoding;
        const winners_bytes = @as(usize, count) * 8;
        const winners_end = 21 + winners_bytes;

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

        if (version == '1') {
            if (bytes.len != winners_end) return error.InvalidEncoding;
            return value;
        }

        if (bytes.len < winners_end + 1) return error.InvalidEncoding;
        const audit_count = bytes[winners_end];
        if (audit_count > max_audit) return error.InvalidEncoding;
        const size = winners_end + 1 + @as(usize, audit_count) * 9;
        if (bytes.len != size) return error.InvalidEncoding;
        var offset = winners_end + 1;
        for (0..audit_count) |index| {
            const kind = std.enums.fromInt(Transition, bytes[offset]) orelse return error.InvalidEncoding;
            const at_ms = std.mem.readInt(i64, bytes[offset + 1 ..][0..8], .little);
            value.audit[index] = .{ .kind = kind, .at_ms = at_ms };
            offset += 9;
        }
        value.audit_count = audit_count;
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
    var buffer: [max_encoded_bytes]u8 = undefined;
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
    try lifecycle.cancel(10);
    try testing.expectError(error.InvalidTransition, lifecycle.end(20));
    try testing.expectError(error.InvalidTransition, lifecycle.pause(0));

    var scheduled: Lifecycle = .{};
    try testing.expectError(error.InvalidTransition, scheduled.pause(0));
    try testing.expectError(error.InvalidDuration, Lifecycle.start(0, 0));
}

test "winners are distinct and bounded" {
    var lifecycle = try Lifecycle.start(0, 1_000);
    try testing.expectError(error.InvalidTransition, lifecycle.addWinner(1));
    try lifecycle.end(1_000);
    try lifecycle.addWinner(7);
    try lifecycle.addWinner(7);
    try testing.expectEqual(@as(u8, 1), lifecycle.winner_count);
    try lifecycle.addWinner(std.math.maxInt(u64));
    try testing.expectEqual(@as(u8, 2), lifecycle.winner_count);
}

test "encoding round-trips and rejects corruption" {
    var lifecycle = try Lifecycle.start(5_000, 10_000);
    try lifecycle.end(6_000);
    try lifecycle.addWinner(42);
    var buffer: [max_encoded_bytes]u8 = undefined;
    const bytes = try lifecycle.encode(&buffer);

    const decoded = try Lifecycle.decode(bytes);
    try testing.expectEqual(State.ended, decoded.state);
    try testing.expectEqual(@as(u8, 1), decoded.winner_count);
    try testing.expectEqual(@as(u64, 42), decoded.winners[0]);

    var corrupt: [max_encoded_bytes]u8 = undefined;
    @memcpy(corrupt[0..bytes.len], bytes);
    corrupt[0] = 'X';
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(corrupt[0..bytes.len]));
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(bytes[0 .. bytes.len - 1]));

    // An unknown record version is rejected rather than guessed.
    corrupt[0] = 'G';
    corrupt[2] = '9';
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(corrupt[0..bytes.len]));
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
    try lifecycle.end(1_000);
    try lifecycle.addWinner(7);
    _ = try persist(backend, "giveaway:2", lifecycle, null);

    const first = (try recover(backend, testing.allocator, "giveaway:2")).?;
    try testing.expect(first.needs_announcement);
    try testing.expectEqual(@as(u8, 1), first.lifecycle.winner_count);

    var announced = first.lifecycle;
    try announced.markAnnounced(1_001);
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
    try ended_first.end(1_000);
    _ = try persist(backend, "giveaway:3", ended_first, first.revision);

    var ended_second = second.lifecycle;
    try ended_second.end(1_000);
    try testing.expectError(
        error.Conflict,
        persist(backend, "giveaway:3", ended_second, second.revision),
    );
}

test "audit trail records every transition and round-trips" {
    var lifecycle = try Lifecycle.start(1_000, 60_000);
    try lifecycle.pause(2_000);
    try lifecycle.unpause(3_000);
    try lifecycle.end(4_000);
    try lifecycle.markAnnounced(5_000);

    var buffer: [max_encoded_bytes]u8 = undefined;
    const bytes = try lifecycle.encode(&buffer);
    try testing.expectEqualStrings("GW2", bytes[0..3]);

    const decoded = try Lifecycle.decode(bytes);
    const audit = decoded.auditEntries();
    try testing.expectEqual(@as(usize, 5), audit.len);
    try testing.expectEqual(Transition.start, audit[0].kind);
    try testing.expectEqual(@as(i64, 1_000), audit[0].at_ms);
    try testing.expectEqual(Transition.pause, audit[1].kind);
    try testing.expectEqual(@as(i64, 2_000), audit[1].at_ms);
    try testing.expectEqual(Transition.unpause, audit[2].kind);
    try testing.expectEqual(@as(i64, 3_000), audit[2].at_ms);
    try testing.expectEqual(Transition.end, audit[3].kind);
    try testing.expectEqual(@as(i64, 4_000), audit[3].at_ms);
    try testing.expectEqual(Transition.announce, audit[4].kind);
    try testing.expectEqual(@as(i64, 5_000), audit[4].at_ms);
}

test "audit trail keeps the newest entries at its bound" {
    var lifecycle = try Lifecycle.start(0, 1_000);
    var step: i64 = 0;
    while (step < max_audit + 5) : (step += 1) {
        lifecycle.record(.pause, step);
    }

    var buffer: [max_encoded_bytes]u8 = undefined;
    const bytes = try lifecycle.encode(&buffer);
    const decoded = try Lifecycle.decode(bytes);
    const audit = decoded.auditEntries();
    try testing.expectEqual(@as(usize, max_audit), audit.len);
    try testing.expectEqual(@as(i64, 5), audit[0].at_ms);

    // A corrupt audit count or kind is rejected, not clamped.
    const count_offset = 21 + @as(usize, decoded.winner_count) * 8;
    var corrupt: [max_encoded_bytes]u8 = undefined;
    @memcpy(corrupt[0..bytes.len], bytes);
    corrupt[count_offset] = max_audit + 1;
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(corrupt[0..bytes.len]));

    @memcpy(corrupt[0..bytes.len], bytes);
    corrupt[count_offset + 1] = 0x7F;
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(corrupt[0..bytes.len]));
}

test "GW1 records decode with an empty audit trail" {
    var bytes: [21 + 8]u8 = undefined;
    bytes[0] = 'G';
    bytes[1] = 'W';
    bytes[2] = '1';
    bytes[3] = @as(u8, @backingInt(State.ended)) | 0x80;
    std.mem.writeInt(i64, bytes[4..12], 9_000, .little);
    std.mem.writeInt(i64, bytes[12..20], -1, .little);
    bytes[20] = 1;
    std.mem.writeInt(u64, bytes[21..29], 77, .little);

    const decoded = try Lifecycle.decode(&bytes);
    try testing.expectEqual(State.ended, decoded.state);
    try testing.expect(decoded.announced);
    try testing.expectEqual(@as(i64, 9_000), decoded.ends_at_ms);
    try testing.expectEqual(@as(?i64, null), decoded.paused_remaining_ms);
    try testing.expectEqual(@as(u64, 77), decoded.winners[0]);
    try testing.expectEqual(@as(usize, 0), decoded.auditEntries().len);

    // GW1 is a closed length: an appended audit section is not guessed at.
    var extended: [21 + 8 + 1]u8 = undefined;
    @memcpy(extended[0..29], bytes[0..29]);
    extended[29] = 0;
    try testing.expectError(error.InvalidEncoding, Lifecycle.decode(&extended));

    // Re-encoding an old record upgrades it to GW2 without inventing entries.
    var buffer: [max_encoded_bytes]u8 = undefined;
    const encoded = try decoded.encode(&buffer);
    try testing.expectEqualStrings("GW2", encoded[0..3]);
    const again = try Lifecycle.decode(encoded);
    try testing.expectEqual(@as(usize, 0), again.auditEntries().len);
    try testing.expectEqual(@as(u64, 77), again.winners[0]);
}
