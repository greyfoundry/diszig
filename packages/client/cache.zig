//! Explicit bounded caches for client resource managers.
//!
//! Keys are 128-bit so composite resources (guild member) fit without hashing.
//! Values must provide `clone(allocator)` and `deinit(allocator)`. The cache is
//! fixed-capacity, never allocates during a lookup, evicts the least-recently
//! used entry on insert, and never performs a network request.
//!
//! Borrowed pointers remain valid until the next mutation (`put`, `remove`,
//! `mark`, eviction) or `deinit`. Use `snapshot` to retain a value.

const std = @import("std");

pub const State = enum { present, partial, deleted, unavailable };

pub const Lookup = enum {
    miss,
    present,
    partial,
    deleted,
    unavailable,
    stale,
};

pub const Error = error{ CapacityZero, OutOfMemory };

pub fn Cache(comptime V: type) type {
    return struct {
        const Self = @This();

        const Slot = struct {
            used: bool = false,
            key: u128 = 0,
            value: V = undefined,
            state: State = .present,
            stored_ms: u64 = 0,
            last_used: u64 = 0,
        };

        allocator: std.mem.Allocator,
        slots: []Slot,
        len: usize = 0,
        clock: u64 = 0,

        pub fn init(allocator: std.mem.Allocator, slot_count: usize) Error!Self {
            if (slot_count == 0) return error.CapacityZero;
            const slots = try allocator.alloc(Slot, slot_count);
            for (slots) |*slot| slot.* = .{};
            return .{ .allocator = allocator, .slots = slots };
        }

        pub fn deinit(self: *Self) void {
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                slot.value.deinit(self.allocator);
                slot.used = false;
            }
            self.allocator.free(self.slots);
            self.* = undefined;
        }

        pub fn capacity(self: *const Self) usize {
            return self.slots.len;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        fn indexOf(self: *const Self, key: u128) ?usize {
            for (self.slots, 0..) |slot, index| {
                if (slot.used and slot.key == key) return index;
            }
            return null;
        }

        /// Takes ownership of `value`.
        pub fn put(self: *Self, key: u128, value: V, state: State, now_ms: u64) void {
            self.clock +%= 1;
            if (self.indexOf(key)) |index| {
                var slot = &self.slots[index];
                slot.value.deinit(self.allocator);
                slot.* = .{
                    .used = true,
                    .key = key,
                    .value = value,
                    .state = state,
                    .stored_ms = now_ms,
                    .last_used = self.clock,
                };
                return;
            }

            const index = self.freeOrEvict();
            if (!self.slots[index].used) self.len += 1;
            self.slots[index] = .{
                .used = true,
                .key = key,
                .value = value,
                .state = state,
                .stored_ms = now_ms,
                .last_used = self.clock,
            };
        }

        fn freeOrEvict(self: *Self) usize {
            for (self.slots, 0..) |slot, index| {
                if (!slot.used) return index;
            }
            var oldest: usize = 0;
            var oldest_clock: u64 = self.slots[0].last_used;
            for (self.slots[1..], 1..) |slot, index| {
                if (slot.last_used < oldest_clock) {
                    oldest = index;
                    oldest_clock = slot.last_used;
                }
            }
            self.slots[oldest].value.deinit(self.allocator);
            self.slots[oldest].used = false;
            self.len -= 1;
            return oldest;
        }

        /// Null for miss, deleted, unavailable or another caller's tombstone.
        pub fn get(self: *Self, key: u128) ?*const V {
            const index = self.indexOf(key) orelse return null;
            var slot = &self.slots[index];
            if (slot.state != .present and slot.state != .partial) return null;
            self.clock +%= 1;
            slot.last_used = self.clock;
            return &slot.value;
        }

        pub fn status(self: *const Self, key: u128, now_ms: u64, ttl_ms: ?u64) Lookup {
            const index = self.indexOf(key) orelse return .miss;
            const slot = self.slots[index];
            if (ttl_ms) |ttl| {
                if (now_ms >= slot.stored_ms and now_ms - slot.stored_ms > ttl) return .stale;
            }
            return switch (slot.state) {
                .present => .present,
                .partial => .partial,
                .deleted => .deleted,
                .unavailable => .unavailable,
            };
        }

        pub fn mark(self: *Self, key: u128, state: State) bool {
            const index = self.indexOf(key) orelse return false;
            self.slots[index].state = state;
            return true;
        }

        pub fn remove(self: *Self, key: u128) bool {
            const index = self.indexOf(key) orelse return false;
            self.slots[index].value.deinit(self.allocator);
            self.slots[index].used = false;
            self.len -= 1;
            return true;
        }

        /// Clones a value for retention beyond the next cache mutation.
        pub fn snapshot(self: *const Self, key: u128, allocator: std.mem.Allocator) !?V {
            const index = self.indexOf(key) orelse return null;
            const slot = self.slots[index];
            if (slot.state != .present and slot.state != .partial) return null;
            return try slot.value.clone(allocator);
        }
    };
}

test "cache distinguishes miss, present, deleted and stale" {
    const Value = struct {
        id: u128,
        text: []u8,
        pub fn clone(self: @This(), allocator: std.mem.Allocator) !@This() {
            return .{ .id = self.id, .text = try allocator.dupe(u8, self.text) };
        }
        pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
            allocator.free(self.text);
            self.* = undefined;
        }
    };

    var cache = try Cache(Value).init(std.testing.allocator, 2);
    defer cache.deinit();

    try std.testing.expectEqual(Lookup.miss, cache.status(1, 0, null));
    cache.put(1, .{ .id = 1, .text = try std.testing.allocator.dupe(u8, "one") }, .present, 0);
    try std.testing.expectEqual(Lookup.present, cache.status(1, 10, 100));
    try std.testing.expectEqual(Lookup.stale, cache.status(1, 101, 100));

    var copy = (try cache.snapshot(1, std.testing.allocator)).?;
    defer copy.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("one", copy.text);

    _ = cache.mark(1, .deleted);
    try std.testing.expectEqual(Lookup.deleted, cache.status(1, 10, null));
    try std.testing.expect(cache.get(1) == null);
}

test "least-recently-used eviction is bounded" {
    const Value = struct {
        id: u128,
        pub fn clone(self: @This(), allocator: std.mem.Allocator) !@This() {
            _ = allocator;
            return self;
        }
        pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
            _ = allocator;
            self.* = undefined;
        }
    };

    var cache = try Cache(Value).init(std.testing.allocator, 2);
    defer cache.deinit();
    cache.put(1, .{ .id = 1 }, .present, 0);
    cache.put(2, .{ .id = 2 }, .present, 0);
    _ = cache.get(1);
    cache.put(3, .{ .id = 3 }, .present, 0);

    try std.testing.expectEqual(Lookup.present, cache.status(1, 0, null));
    try std.testing.expectEqual(Lookup.miss, cache.status(2, 0, null));
    try std.testing.expectEqual(Lookup.present, cache.status(3, 0, null));
    try std.testing.expectEqual(@as(usize, 2), cache.count());
    try std.testing.expectError(error.CapacityZero, Cache(Value).init(std.testing.allocator, 0));
}
