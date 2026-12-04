//! Bounded dispatch collector.
//!
//! A collector retains raw dispatch envelopes copied into the caller's
//! allocator until a filter, capacity, timeout, idle deadline or explicit stop
//! ends it. It is transport-agnostic: the owner feeds it the same name,
//! sequence and payload that `client.dispatch` sees, then parses retained
//! payloads when the collector closes.
//!
//! Copies are owned by the collector, so an event arena can be released
//! immediately after `push`. Every entry is bounded by `max_payload_bytes` and
//! the total count by `max_items`; overflow is explicit rather than silent.

const std = @import("std");
const gateway = @import("gateway");

pub const Error = error{
    InvalidOptions,
    PayloadTooLarge,
    /// The caller's drain buffer is smaller than `remaining()`.
    BufferTooSmall,
};

pub const PushResult = enum {
    collected,
    filtered,
    full,
    closed,
};

pub const Filter = *const fn (context: *const anyopaque, name: []const u8, payload: []const u8) bool;

pub const Options = struct {
    /// Hard cap on retained entries.
    max_items: usize = 100,
    /// Hard cap on one retained payload.
    max_payload_bytes: usize = 256 * 1024,
    /// Close after this many milliseconds from `init`.
    timeout_ms: ?u64 = null,
    /// Close after this many milliseconds without a retained event.
    idle_ms: ?u64 = null,
};

pub const Entry = struct {
    name: []u8,
    sequence: ?i64,
    payload: []u8,
    received_ms: u64,

    pub fn deinit(self: *Entry, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.payload);
        self.* = undefined;
    }
};

pub const Collector = struct {
    allocator: std.mem.Allocator,
    options: Options,
    slots: []Entry,
    len: usize = 0,
    started_ms: u64,
    last_ms: u64,
    stopped: bool = false,
    filter: ?Filter = null,
    filter_context: ?*const anyopaque = null,

    pub fn init(allocator: std.mem.Allocator, options: Options, now_ms: u64) !Collector {
        if (options.max_items == 0) return error.InvalidOptions;
        const slots = try allocator.alloc(Entry, options.max_items);

        return .{
            .allocator = allocator,
            .options = options,
            .slots = slots,
            .started_ms = now_ms,
            .last_ms = now_ms,
        };
    }

    pub fn deinit(self: *Collector) void {
        self.clear();
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn setFilter(self: *Collector, filter: ?Filter, context: ?*const anyopaque) void {
        self.filter = filter;
        self.filter_context = context;
    }

    pub fn stop(self: *Collector) void {
        self.stopped = true;
    }

    pub fn isStopped(self: Collector) bool {
        return self.stopped;
    }

    pub fn isFull(self: Collector) bool {
        return self.len == self.slots.len;
    }

    /// True once the absolute timeout or the idle window has elapsed. A closed
    /// collector also reports expired so callers can use one check.
    pub fn isExpired(self: Collector, now_ms: u64) bool {
        if (self.stopped) return true;
        if (self.options.timeout_ms) |timeout| {
            if (now_ms >= self.started_ms and now_ms - self.started_ms >= timeout) return true;
        }
        if (self.options.idle_ms) |idle| {
            if (now_ms >= self.last_ms and now_ms - self.last_ms >= idle) return true;
        }
        return false;
    }

    /// Non-blocking predicate for a caller that polls `push` in its own loop:
    /// true when the collector itself has expired or the caller's absolute
    /// `deadline_ms` has been reached. A zero deadline means "no external
    /// deadline", so `expiredBy(now, 0)` is exactly `isExpired(now)`.
    pub fn expiredBy(self: Collector, now_ms: u64, deadline_ms: u64) bool {
        if (self.isExpired(now_ms)) return true;
        return deadline_ms != 0 and now_ms >= deadline_ms;
    }

    /// Retains one envelope when it passes the filter and the collector is
    /// open. Payloads over the bound are rejected with `error.PayloadTooLarge`
    /// instead of being truncated.
    pub fn push(
        self: *Collector,
        name: []const u8,
        sequence: ?i64,
        payload: []const u8,
        now_ms: u64,
    ) !PushResult {
        if (self.isExpired(now_ms)) {
            self.stopped = true;
            return .closed;
        }
        if (payload.len > self.options.max_payload_bytes) return error.PayloadTooLarge;
        if (self.filter) |filter| {
            const context = self.filter_context orelse @as(*const anyopaque, @ptrCast(self));
            if (!filter(context, name, payload)) return .filtered;
        }
        if (self.len == self.slots.len) return .full;

        const name_copy = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(name_copy);
        const payload_copy = try self.allocator.dupe(u8, payload);

        self.slots[self.len] = .{
            .name = name_copy,
            .sequence = sequence,
            .payload = payload_copy,
            .received_ms = now_ms,
        };
        self.len += 1;
        self.last_ms = now_ms;
        return .collected;
    }

    pub fn entries(self: Collector) []const Entry {
        return self.slots[0..self.len];
    }

    /// Number of retained entries not yet cleared or drained. This is the
    /// length `drain` needs to hand back everything.
    pub fn remaining(self: Collector) usize {
        return self.len;
    }

    /// Moves every retained entry into `out` and resets the collector without
    /// freeing anything, so ownership passes to the caller. Returns the
    /// populated prefix of `out`; each entry must be released with
    /// `Entry.deinit`. A buffer smaller than `remaining()` is rejected with
    /// `error.BufferTooSmall` and leaves the collector untouched, so no entry
    /// is silently dropped. The collector stays usable and collects again.
    pub fn drain(self: *Collector, out: []Entry) Error![]Entry {
        if (out.len < self.len) return error.BufferTooSmall;
        const count = self.len;
        @memcpy(out[0..count], self.slots[0..count]);
        self.len = 0;
        return out[0..count];
    }

    pub fn clear(self: *Collector) void {
        for (self.slots[0..self.len]) |*slot| {
            slot.deinit(self.allocator);
        }
        self.len = 0;
    }
};

fn acceptAll(_: *const anyopaque, _: []const u8, _: []const u8) bool {
    return true;
}

/// Decodes a retained entry through the same typed gateway decoder the
/// dispatcher uses. The returned event borrows `allocator` (use an arena) and
/// stays valid until that allocator is reset.
pub fn decodeEntry(
    allocator: std.mem.Allocator,
    entry: Entry,
    max_bytes: usize,
) !gateway.events.Event {
    return gateway.events.decode(allocator, entry.name, entry.sequence, entry.payload, max_bytes);
}

/// Decodes a retained message event, or null when the entry is a different
/// event. The result borrows `allocator` like `decodeEntry`.
pub fn decodeMessage(
    allocator: std.mem.Allocator,
    entry: Entry,
    max_bytes: usize,
) !?gateway.events.messages.Event {
    return gateway.events.messages.decode(allocator, entry.name, entry.payload, max_bytes);
}

/// Decodes a retained reaction event, or null when the entry is a different
/// event.
pub fn decodeReaction(
    allocator: std.mem.Allocator,
    entry: Entry,
    max_bytes: usize,
) !?gateway.events.reactions.Event {
    return gateway.events.reactions.decode(allocator, entry.name, entry.payload, max_bytes);
}

/// Decodes a retained interaction event, or null for other event names.
pub fn decodeInteraction(
    allocator: std.mem.Allocator,
    entry: Entry,
    max_bytes: usize,
) !?gateway.events.interactions.Event {
    return gateway.events.interactions.decode(allocator, entry.name, entry.payload, max_bytes);
}

fn onlyMessages(_: *const anyopaque, name: []const u8, _: []const u8) bool {
    return std.mem.startsWith(u8, name, "MESSAGE_");
}

const testing = std.testing;

test "collector retains copies and applies a name filter" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 4 }, 0);
    defer collector.deinit();
    collector.setFilter(onlyMessages, null);

    var payload = [_]u8{ 'a', 'b' };
    try testing.expectEqual(PushResult.filtered, try collector.push("READY", 1, &payload, 1));
    try testing.expectEqual(PushResult.collected, try collector.push("MESSAGE_CREATE", 2, &payload, 2));
    payload[0] = 'z';

    const entry = collector.entries()[0];
    try testing.expectEqualStrings("MESSAGE_CREATE", entry.name);
    try testing.expectEqual(@as(?i64, 2), entry.sequence);
    try testing.expectEqualStrings("ab", entry.payload);
    try testing.expectEqual(@as(usize, 1), collector.len);
}

test "collector capacity and payload bounds are explicit" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 2, .max_payload_bytes = 4 }, 0);
    defer collector.deinit();
    collector.setFilter(acceptAll, null);

    try testing.expectEqual(PushResult.collected, try collector.push("A", 1, "aa", 0));
    try testing.expectEqual(PushResult.collected, try collector.push("B", 2, "bb", 0));
    try testing.expectEqual(PushResult.full, try collector.push("C", 3, "cc", 0));
    try testing.expectError(error.PayloadTooLarge, collector.push("D", 4, "toolong", 0));
    try testing.expect(collector.isFull());
}

test "collector timeout and idle windows close it" {
    var by_timeout = try Collector.init(testing.allocator, .{ .max_items = 2, .timeout_ms = 100 }, 1000);
    defer by_timeout.deinit();
    try testing.expect(!by_timeout.isExpired(1099));
    try testing.expectEqual(PushResult.closed, try by_timeout.push("A", 1, "x", 1100));
    try testing.expect(by_timeout.isStopped());

    var by_idle = try Collector.init(testing.allocator, .{ .max_items = 2, .idle_ms = 50 }, 0);
    defer by_idle.deinit();
    try testing.expectEqual(PushResult.collected, try by_idle.push("A", 1, "x", 10));
    try testing.expect(!by_idle.isExpired(59));
    try testing.expectEqual(PushResult.closed, try by_idle.push("B", 2, "y", 60));
}

test "collector stop is one way and allocation failures keep the length" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 2 }, 0);
    defer collector.deinit();
    collector.setFilter(acceptAll, null);

    try testing.expectEqual(PushResult.collected, try collector.push("A", 1, "x", 0));
    collector.stop();
    try testing.expectEqual(PushResult.closed, try collector.push("B", 2, "y", 1));
    try testing.expectEqual(@as(usize, 1), collector.len);

    var failing = Collector{
        .allocator = testing.failing_allocator,
        .options = .{ .max_items = 2 },
        .slots = try testing.allocator.alloc(Entry, 2),
        .started_ms = 0,
        .last_ms = 0,
    };

    defer testing.allocator.free(failing.slots);
    failing.setFilter(acceptAll, null);
    try testing.expectError(error.OutOfMemory, failing.push("A", 1, "x", 0));
    try testing.expectEqual(@as(usize, 0), failing.len);
}

test "collector entries decode through the gateway event surface" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 1 }, 0);
    defer collector.deinit();
    collector.setFilter(acceptAll, null);
    try testing.expectEqual(PushResult.collected, try collector.push("RESUMED", 7, "", 0));

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const event = try decodeEntry(arena.allocator(), collector.entries()[0], 4096);
    try testing.expect(event == .resumed);
}

test "collector message and reaction adapters decode retained entries" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 2 }, 0);
    defer collector.deinit();
    collector.setFilter(acceptAll, null);

    try testing.expectEqual(
        PushResult.collected,
        try collector.push(
            "MESSAGE_CREATE",
            9,
            "{\"op\":0,\"t\":\"MESSAGE_CREATE\",\"s\":9,\"d\":{\"id\":\"5\",\"channel_id\":\"2\",\"content\":\"hi\"}}",
            0,
        ),
    );
    try testing.expectEqual(
        PushResult.collected,
        try collector.push(
            "MESSAGE_REACTION_ADD",
            10,
            "{\"op\":0,\"t\":\"MESSAGE_REACTION_ADD\",\"s\":10,\"d\":{\"user_id\":\"1\",\"channel_id\":\"2\",\"message_id\":\"5\",\"guild_id\":\"3\",\"emoji\":{\"id\":null,\"name\":\"x\"},\"burst\":false,\"type\":0}}",
            0,
        ),
    );

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const message = (try decodeMessage(arena.allocator(), collector.entries()[0], 4096)) orelse return error.MissingMessageEvent;
    try testing.expectEqualStrings("hi", message.create.content.get().?);
    const reaction = (try decodeReaction(arena.allocator(), collector.entries()[1], 4096)) orelse return error.MissingReactionEvent;
    try testing.expectEqualStrings("x", reaction.add.emoji.name.?);
}

test "collector interaction adapter decodes retained interactions" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 1 }, 0);
    defer collector.deinit();
    collector.setFilter(acceptAll, null);
    try testing.expectEqual(
        PushResult.collected,
        try collector.push(
            "INTERACTION_CREATE",
            11,
            "{\"op\":0,\"t\":\"INTERACTION_CREATE\",\"s\":11,\"d\":{\"id\":\"1\",\"application_id\":\"2\",\"type\":2,\"token\":\"t\",\"version\":1,\"data\":{\"name\":\"ping\"}}}",
            0,
        ),
    );

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const event = (try decodeInteraction(arena.allocator(), collector.entries()[0], 4096)) orelse return error.MissingInteraction;
    try testing.expectEqual(@as(u8, 2), @backingInt(event.create.type.known().?));
}

test "collector drain transfers owned entries and resets the collector" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 2 }, 0);
    defer collector.deinit();
    collector.setFilter(acceptAll, null);

    try testing.expectEqual(PushResult.collected, try collector.push("A", 1, "alpha", 10));
    try testing.expectEqual(PushResult.collected, try collector.push("B", 2, "beta", 20));
    try testing.expectEqual(@as(usize, 2), collector.remaining());
    try testing.expect(collector.isFull());

    var short: [1]Entry = undefined;
    try testing.expectError(error.BufferTooSmall, collector.drain(&short));
    try testing.expectEqual(@as(usize, 2), collector.remaining());

    var buffer: [2]Entry = undefined;
    const taken = try collector.drain(&buffer);
    defer for (taken) |*entry| entry.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 2), taken.len);
    try testing.expectEqualStrings("A", taken[0].name);
    try testing.expectEqual(@as(?i64, 1), taken[0].sequence);
    try testing.expectEqualStrings("alpha", taken[0].payload);
    try testing.expectEqual(@as(u64, 10), taken[0].received_ms);
    try testing.expectEqualStrings("B", taken[1].name);
    try testing.expectEqualStrings("beta", taken[1].payload);
    try testing.expectEqual(@as(u64, 20), taken[1].received_ms);

    try testing.expectEqual(@as(usize, 0), collector.remaining());
    try testing.expectEqual(@as(usize, 0), collector.entries().len);
    try testing.expect(!collector.isFull());

    // An empty drain is a no-op, not an error.
    const none = try collector.drain(buffer[0..0]);
    try testing.expectEqual(@as(usize, 0), none.len);

    // Ownership moved out, so the collector can collect again into the same
    // slots without touching the caller's entries.
    try testing.expectEqual(PushResult.collected, try collector.push("C", 3, "gamma", 30));
    try testing.expectEqual(@as(usize, 1), collector.remaining());
}

test "collector expiredBy combines collector state with a caller deadline" {
    var collector = try Collector.init(testing.allocator, .{ .max_items = 2, .timeout_ms = 100 }, 1000);
    defer collector.deinit();

    // A zero deadline disables the external check.
    try testing.expect(!collector.expiredBy(1050, 0));
    try testing.expect(!collector.expiredBy(1050, 2000));
    try testing.expect(collector.expiredBy(1050, 1000));
    try testing.expect(collector.expiredBy(1100, 5000));

    collector.stop();
    try testing.expect(collector.expiredBy(1200, 0));
}
