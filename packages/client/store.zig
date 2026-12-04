//! Backend-agnostic compare-and-swap storage contract.
//!
//! Callers supply the backend (database, KV store, file) and keep one shared
//! instance across workers. Records carry a monotonically increasing revision;
//! `compareAndSwap` succeeds only when the expected revision matches, so two
//! workers cannot both apply a lifecycle transition. A null expectation means
//! create-only.
//!
//! The bundled `MemoryStore` is bounded and single-process. It is a test and
//! single-worker convenience, not distributed locking: a file or memory backend
//! never provides cross-process transactions on its own.

const std = @import("std");

pub const Revision = u64;

pub const Error = error{
    Conflict,
    NotFound,
    OutOfSpace,
    KeyTooLong,
    ValueTooLarge,
};

pub const Record = struct {
    revision: Revision,
    value: []u8,

    pub fn deinit(self: *Record, allocator: std.mem.Allocator) void {
        allocator.free(self.value);
        self.* = undefined;
    }
};

/// Loads a record by key. Returns null when the key is absent. The backend
/// returns an owned value the caller frees with `Record.deinit`.
pub const LoadFn = *const fn (
    context: *anyopaque,
    allocator: std.mem.Allocator,
    key: []const u8,
) anyerror!?Record;

/// Writes a value when the stored revision equals `expected` (null means the
/// key must be absent). Returns the new revision.
pub const CompareAndSwapFn = *const fn (
    context: *anyopaque,
    key: []const u8,
    expected: ?Revision,
    value: []const u8,
) anyerror!Revision;

pub const EraseFn = *const fn (
    context: *anyopaque,
    key: []const u8,
    expected: ?Revision,
) anyerror!void;

pub const Backend = struct {
    context: *anyopaque,
    loadFn: LoadFn,
    compareAndSwapFn: CompareAndSwapFn,
    eraseFn: EraseFn,

    pub fn load(self: Backend, allocator: std.mem.Allocator, key: []const u8) !?Record {
        return self.loadFn(self.context, allocator, key);
    }

    pub fn compareAndSwap(self: Backend, key: []const u8, expected: ?Revision, value: []const u8) !Revision {
        return self.compareAndSwapFn(self.context, key, expected, value);
    }

    pub fn erase(self: Backend, key: []const u8, expected: ?Revision) !void {
        return self.eraseFn(self.context, key, expected);
    }
};

const Slot = struct {
    used: bool = false,
    key: []u8 = &.{},
    value: []u8 = &.{},
    revision: Revision = 0,
};

/// Bounded in-memory backend. Usable only from one process; the contract does
/// not make it safe for multiple workers.
pub const MemoryStore = struct {
    allocator: std.mem.Allocator,
    slots: []Slot,
    max_key_bytes: usize,
    max_value_bytes: usize,

    pub fn init(
        allocator: std.mem.Allocator,
        capacity: usize,
        max_key_bytes: usize,
        max_value_bytes: usize,
    ) !MemoryStore {
        if (capacity == 0 or max_key_bytes == 0 or max_value_bytes == 0) return error.OutOfSpace;
        const slots = try allocator.alloc(Slot, capacity);
        for (slots) |*slot| slot.* = .{};
        return .{
            .allocator = allocator,
            .slots = slots,
            .max_key_bytes = max_key_bytes,
            .max_value_bytes = max_value_bytes,
        };
    }

    pub fn deinit(self: *MemoryStore) void {
        for (self.slots) |*slot| {
            if (!slot.used) continue;
            self.allocator.free(slot.key);
            self.allocator.free(slot.value);
            slot.* = .{};
        }
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn backend(self: *MemoryStore) Backend {
        return .{
            .context = self,
            .loadFn = loadImpl,
            .compareAndSwapFn = casImpl,
            .eraseFn = eraseImpl,
        };
    }

    fn find(self: *MemoryStore, key: []const u8) ?usize {
        for (self.slots, 0..) |slot, index| {
            if (slot.used and std.mem.eql(u8, slot.key, key)) return index;
        }
        return null;
    }

    fn freeIndex(self: *MemoryStore) ?usize {
        for (self.slots, 0..) |slot, index| {
            if (!slot.used) return index;
        }
        return null;
    }

    fn loadImpl(context: *anyopaque, allocator: std.mem.Allocator, key: []const u8) !?Record {
        const self: *MemoryStore = @ptrCast(@alignCast(context));
        const index = self.find(key) orelse return null;
        const slot = &self.slots[index];
        return .{
            .revision = slot.revision,
            .value = try allocator.dupe(u8, slot.value),
        };
    }

    fn casImpl(context: *anyopaque, key: []const u8, expected: ?Revision, value: []const u8) !Revision {
        const self: *MemoryStore = @ptrCast(@alignCast(context));
        if (key.len > self.max_key_bytes) return error.KeyTooLong;
        if (value.len > self.max_value_bytes) return error.ValueTooLarge;

        if (self.find(key)) |index| {
            const slot = &self.slots[index];
            if (expected == null or expected.? != slot.revision) return error.Conflict;
            const copy = try self.allocator.dupe(u8, value);
            self.allocator.free(slot.value);
            slot.value = copy;
            slot.revision +%= 1;
            if (slot.revision == 0) slot.revision = 1;
            return slot.revision;
        }

        if (expected != null) return error.NotFound;
        const index = self.freeIndex() orelse return error.OutOfSpace;
        const key_copy = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(key_copy);
        const value_copy = try self.allocator.dupe(u8, value);
        self.slots[index] = .{
            .used = true,
            .key = key_copy,
            .value = value_copy,
            .revision = 1,
        };
        return 1;
    }

    fn eraseImpl(context: *anyopaque, key: []const u8, expected: ?Revision) !void {
        const self: *MemoryStore = @ptrCast(@alignCast(context));
        const index = self.find(key) orelse return error.NotFound;
        const slot = &self.slots[index];
        if (expected) |revision| {
            if (revision != slot.revision) return error.Conflict;
        }
        self.allocator.free(slot.key);
        self.allocator.free(slot.value);
        slot.* = .{};
    }
};

const testing = std.testing;

test "create-only and revision-checked writes" {
    var store = try MemoryStore.init(testing.allocator, 4, 32, 64);
    defer store.deinit();
    const backend = store.backend();

    const first = try backend.compareAndSwap("giveaway:1", null, "v1");
    try testing.expectEqual(@as(Revision, 1), first);
    try testing.expectError(error.Conflict, backend.compareAndSwap("giveaway:1", null, "again"));

    const second = try backend.compareAndSwap("giveaway:1", first, "v2");
    try testing.expectEqual(@as(Revision, 2), second);
    try testing.expectError(error.Conflict, backend.compareAndSwap("giveaway:1", first, "stale"));

    var record = (try backend.load(testing.allocator, "giveaway:1")).?;
    defer record.deinit(testing.allocator);
    try testing.expectEqual(second, record.revision);
    try testing.expectEqualStrings("v2", record.value);

    try testing.expectError(error.Conflict, backend.erase("giveaway:1", first));
    try backend.erase("giveaway:1", second);
    try testing.expect((try backend.load(testing.allocator, "giveaway:1")) == null);
}

test "bounds are explicit and copies are owned" {
    var store = try MemoryStore.init(testing.allocator, 1, 8, 8);
    defer store.deinit();
    const backend = store.backend();

    try testing.expectError(error.KeyTooLong, backend.compareAndSwap("toolongkey", null, "v"));
    try testing.expectError(error.ValueTooLarge, backend.compareAndSwap("k", null, "toolongvalue"));
    _ = try backend.compareAndSwap("k", null, "v");
    try testing.expectError(error.OutOfSpace, backend.compareAndSwap("other", null, "v"));

    var record = (try backend.load(testing.allocator, "k")).?;
    defer record.deinit(testing.allocator);
    record.value[0] = 'x';
    var again = (try backend.load(testing.allocator, "k")).?;
    defer again.deinit(testing.allocator);
    try testing.expectEqualStrings("v", again.value);
}
