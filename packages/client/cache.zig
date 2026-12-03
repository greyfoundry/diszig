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

        /// Visits present/partial entries in slot order. The callback returns
        /// false to stop. Mutating the cache from the callback is not supported;
        /// use `snapshotAll` for a stable copy.
        pub fn forEach(
            self: *const Self,
            context: anytype,
            comptime callback: fn (@TypeOf(context), *const V) bool,
        ) usize {
            var visited: usize = 0;
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                if (!callback(context, &slot.value)) break;
                visited += 1;
            }
            return visited;
        }

        /// Returns the first present/partial entry matching `predicate`.
        pub fn find(
            self: *const Self,
            context: anytype,
            comptime predicate: fn (@TypeOf(context), *const V) bool,
        ) ?*const V {
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                if (predicate(context, &slot.value)) return &slot.value;
            }
            return null;
        }

        /// Removes every present/partial entry matching `predicate`. Returns the
        /// number removed.
        pub fn removeWhere(
            self: *Self,
            context: anytype,
            comptime predicate: fn (@TypeOf(context), *const V) bool,
        ) usize {
            var removed: usize = 0;
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (!predicate(context, &slot.value)) continue;
                slot.value.deinit(self.allocator);
                slot.used = false;
                self.len -= 1;
                removed += 1;
            }
            return removed;
        }

        /// Removes entries whose age exceeds `ttl_ms`. A backwards clock never
        /// sweeps. Returns the number removed.
        pub fn sweep(self: *Self, now_ms: u64, ttl_ms: u64) usize {
            var removed: usize = 0;
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (now_ms < slot.stored_ms) continue;
                if (now_ms - slot.stored_ms <= ttl_ms) continue;
                slot.value.deinit(self.allocator);
                slot.used = false;
                self.len -= 1;
                removed += 1;
            }
            return removed;
        }

        pub fn clear(self: *Self) void {
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                slot.value.deinit(self.allocator);
                slot.used = false;
            }
            self.len = 0;
        }

        pub fn countWhere(
            self: *const Self,
            context: anytype,
            comptime predicate: fn (@TypeOf(context), *const V) bool,
        ) usize {
            var matched: usize = 0;
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                if (predicate(context, &slot.value)) matched += 1;
            }
            return matched;
        }

        pub fn some(
            self: *const Self,
            context: anytype,
            comptime predicate: fn (@TypeOf(context), *const V) bool,
        ) bool {
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                if (predicate(context, &slot.value)) return true;
            }
            return false;
        }

        pub fn every(
            self: *const Self,
            context: anytype,
            comptime predicate: fn (@TypeOf(context), *const V) bool,
        ) bool {
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                if (!predicate(context, &slot.value)) return false;
            }
            return true;
        }

        /// Maps every present/partial value into a new caller-owned slice.
        pub fn map(
            self: *const Self,
            comptime T: type,
            allocator: std.mem.Allocator,
            context: anytype,
            comptime transform: fn (@TypeOf(context), *const V) T,
        ) ![]T {
            var values: std.ArrayList(T) = .empty;
            errdefer values.deinit(allocator);
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                try values.append(allocator, transform(context, &slot.value));
            }
            return values.toOwnedSlice(allocator);
        }

        pub fn reduce(
            self: *const Self,
            comptime Acc: type,
            initial: Acc,
            context: anytype,
            comptime combine: fn (@TypeOf(context), Acc, *const V) Acc,
        ) Acc {
            var accumulator = initial;
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                accumulator = combine(context, accumulator, &slot.value);
            }
            return accumulator;
        }

        pub const Partition = struct {
            matching: []V,
            rest: []V,
        };

        /// Clones present/partial values into two caller-owned slices.
        pub fn partition(
            self: *const Self,
            allocator: std.mem.Allocator,
            context: anytype,
            comptime predicate: fn (@TypeOf(context), *const V) bool,
        ) !Partition {
            var matching: std.ArrayList(V) = .empty;
            errdefer {
                for (matching.items) |*value| value.deinit(allocator);
                matching.deinit(allocator);
            }
            var rest: std.ArrayList(V) = .empty;
            errdefer {
                for (rest.items) |*value| value.deinit(allocator);
                rest.deinit(allocator);
            }
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                var copy = try slot.value.clone(allocator);
                if (predicate(context, &slot.value)) {
                    matching.append(allocator, copy) catch |err| {
                        copy.deinit(allocator);
                        return err;
                    };
                } else {
                    rest.append(allocator, copy) catch |err| {
                        copy.deinit(allocator);
                        return err;
                    };
                }
            }
            const matching_slice = try matching.toOwnedSlice(allocator);
            errdefer {
                for (matching_slice) |*value| value.deinit(allocator);
                allocator.free(matching_slice);
            }
            const rest_slice = try rest.toOwnedSlice(allocator);
            return .{ .matching = matching_slice, .rest = rest_slice };
        }

        /// Clones every present/partial value. The caller owns the slice and
        /// each value (call `deinit` then free). Mutating the cache afterwards
        /// does not invalidate the snapshot.
        pub fn snapshotAll(self: *const Self, allocator: std.mem.Allocator) ![]V {
            var values: std.ArrayList(V) = .empty;
            errdefer {
                for (values.items) |*value| value.deinit(allocator);
                values.deinit(allocator);
            }
            for (self.slots) |*slot| {
                if (!slot.used) continue;
                if (slot.state != .present and slot.state != .partial) continue;
                try values.append(allocator, try slot.value.clone(allocator));
            }
            return values.toOwnedSlice(allocator);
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

test "sweep, iteration and snapshotAll are bounded" {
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

    var cache = try Cache(Value).init(std.testing.allocator, 3);
    defer cache.deinit();
    cache.put(1, .{ .id = 1, .text = try std.testing.allocator.dupe(u8, "one") }, .present, 0);
    cache.put(2, .{ .id = 2, .text = try std.testing.allocator.dupe(u8, "two") }, .partial, 50);
    cache.put(3, .{ .id = 3, .text = try std.testing.allocator.dupe(u8, "three") }, .deleted, 100);

    const Counter = struct {
        count: usize = 0,
        fn visit(context: *@This(), _: *const Value) bool {
            context.count += 1;
            return true;
        }
        fn matchTwo(_: *@This(), value: *const Value) bool {
            return std.mem.eql(u8, value.text, "two");
        }
    };
    var counter = Counter{};
    try std.testing.expectEqual(@as(usize, 2), cache.forEach(&counter, Counter.visit));
    try std.testing.expectEqual(@as(usize, 2), counter.count);
    const found = cache.find(&counter, Counter.matchTwo);
    try std.testing.expect(found != null);
    try std.testing.expectEqual(@as(u128, 2), found.?.id);

    const snapshot = try cache.snapshotAll(std.testing.allocator);
    defer {
        for (snapshot) |*value| value.deinit(std.testing.allocator);
        std.testing.allocator.free(snapshot);
    }
    try std.testing.expectEqual(@as(usize, 2), snapshot.len);
    try std.testing.expectEqual(@as(usize, 1), cache.sweep(101, 100));
    try std.testing.expect(cache.get(1) == null);
    try std.testing.expect(cache.get(2) != null);
    cache.clear();
    try std.testing.expectEqual(@as(usize, 0), cache.count());
    try std.testing.expectEqualStrings("two", snapshot[1].text);
}

test "collection count, some, every, map and reduce are bounded" {
    const Value = struct {
        text: []u8,
        pub fn clone(self: @This(), allocator: std.mem.Allocator) !@This() {
            return .{ .text = try allocator.dupe(u8, self.text) };
        }
        pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
            allocator.free(self.text);
            self.* = undefined;
        }
    };
    var cache = try Cache(Value).init(std.testing.allocator, 3);
    defer cache.deinit();
    cache.put(1, .{ .text = try std.testing.allocator.dupe(u8, "one") }, .present, 0);
    cache.put(2, .{ .text = try std.testing.allocator.dupe(u8, "two") }, .partial, 0);
    cache.put(3, .{ .text = try std.testing.allocator.dupe(u8, "gone") }, .deleted, 0);

    const Ops = struct {
        fn isTwo(_: *@This(), value: *const Value) bool {
            return std.mem.eql(u8, value.text, "two");
        }
        fn nonEmpty(_: *@This(), value: *const Value) bool {
            return value.text.len > 0;
        }
        fn length(_: *@This(), value: *const Value) usize {
            return value.text.len;
        }
        fn sum(_: *@This(), accumulator: usize, value: *const Value) usize {
            return accumulator + value.text.len;
        }
    };
    var ops = Ops{};
    try std.testing.expectEqual(@as(usize, 1), cache.countWhere(&ops, Ops.isTwo));
    try std.testing.expect(cache.some(&ops, Ops.isTwo));
    try std.testing.expect(cache.every(&ops, Ops.nonEmpty));
    const lengths = try cache.map(usize, std.testing.allocator, &ops, Ops.length);
    defer std.testing.allocator.free(lengths);
    try std.testing.expectEqualSlices(usize, &.{ 3, 3 }, lengths);
    try std.testing.expectEqual(@as(usize, 6), cache.reduce(usize, 0, &ops, Ops.sum));
}

test "ttl and sweep boundaries are monotonic and inclusive" {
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
    var cache = try Cache(Value).init(std.testing.allocator, 1);
    defer cache.deinit();
    cache.put(1, .{ .id = 1 }, .present, 100);
    try std.testing.expectEqual(Lookup.present, cache.status(1, 100, 100));
    try std.testing.expectEqual(Lookup.present, cache.status(1, 200, 100));
    try std.testing.expectEqual(Lookup.stale, cache.status(1, 201, 100));
    try std.testing.expectEqual(Lookup.present, cache.status(1, 99, 100));
    try std.testing.expectEqual(@as(usize, 0), cache.sweep(200, 100));
    try std.testing.expectEqual(@as(usize, 1), cache.sweep(201, 100));
}

test "partition clones matching and non-matching values" {
    const Value = struct {
        text: []u8,
        pub fn clone(self: @This(), allocator: std.mem.Allocator) !@This() {
            return .{ .text = try allocator.dupe(u8, self.text) };
        }
        pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
            allocator.free(self.text);
            self.* = undefined;
        }
    };
    var cache = try Cache(Value).init(std.testing.allocator, 3);
    defer cache.deinit();
    cache.put(1, .{ .text = try std.testing.allocator.dupe(u8, "one") }, .present, 0);
    cache.put(2, .{ .text = try std.testing.allocator.dupe(u8, "two") }, .partial, 0);
    cache.put(3, .{ .text = try std.testing.allocator.dupe(u8, "gone") }, .deleted, 0);

    const Ops = struct {
        fn isTwo(_: *@This(), value: *const Value) bool {
            return std.mem.eql(u8, value.text, "two");
        }
    };
    var ops = Ops{};
    const parts = try cache.partition(std.testing.allocator, &ops, Ops.isTwo);
    defer {
        for (parts.matching) |*value| value.deinit(std.testing.allocator);
        std.testing.allocator.free(parts.matching);
        for (parts.rest) |*value| value.deinit(std.testing.allocator);
        std.testing.allocator.free(parts.rest);
    }
    try std.testing.expectEqual(@as(usize, 1), parts.matching.len);
    try std.testing.expectEqualStrings("two", parts.matching[0].text);
    try std.testing.expectEqual(@as(usize, 1), parts.rest.len);
    try std.testing.expectEqualStrings("one", parts.rest[0].text);
}
