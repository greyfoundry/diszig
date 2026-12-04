//! Bounded music queue core.
//!
//! One queue owns its track metadata; callers create one per guild and keep the
//! total queue count bounded. Tracks are pushed/popped in order, removal by id
//! preserves the remaining order, and a full queue returns `error.QueueFull`
//! rather than dropping. Nothing here downloads media, shells out or starts a
//! player.

const std = @import("std");

pub const Error = error{
    QueueFull,
    QueueEmpty,
    CapacityZero,
    OutOfMemory,
};

pub const Track = struct {
    /// Stable identifier chosen by the caller (message id, provider id, ...).
    id: u64,
    title: []u8,
    source: []u8,
    duration_ms: i64 = 0,

    pub fn deinit(self: *Track, allocator: std.mem.Allocator) void {
        allocator.free(self.title);
        allocator.free(self.source);
        self.* = undefined;
    }
};

pub const Queue = struct {
    allocator: std.mem.Allocator,
    slots: []?Track,
    head: usize = 0,
    len: usize = 0,

    pub fn init(allocator: std.mem.Allocator, max_tracks: usize) Error!Queue {
        if (max_tracks == 0) return error.CapacityZero;
        const slots = try allocator.alloc(?Track, max_tracks);
        @memset(slots, null);
        return .{ .allocator = allocator, .slots = slots };
    }

    pub fn deinit(self: *Queue) void {
        self.clear();
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn capacity(self: Queue) usize {
        return self.slots.len;
    }

    pub fn isFull(self: Queue) bool {
        return self.len == self.slots.len;
    }

    pub fn isEmpty(self: Queue) bool {
        return self.len == 0;
    }

    /// Appends a track. The queue takes ownership of its strings.
    pub fn push(self: *Queue, track: Track) Error!void {
        if (self.isFull()) return error.QueueFull;
        const index = (self.head + self.len) % self.slots.len;
        self.slots[index] = track;
        self.len += 1;
    }

    /// Removes and returns the next track. The caller owns the result.
    pub fn pop(self: *Queue) Error!Track {
        if (self.isEmpty()) return error.QueueEmpty;
        const track = self.slots[self.head].?;
        self.slots[self.head] = null;
        self.head = (self.head + 1) % self.slots.len;
        self.len -= 1;
        return track;
    }

    /// Removes a queued track by id, preserving the order of the rest.
    pub fn remove(self: *Queue, id: u64) bool {
        var found: ?usize = null;
        for (0..self.len) |offset| {
            const index = (self.head + offset) % self.slots.len;
            const track = self.slots[index].?;
            if (track.id == id) {
                found = offset;
                break;
            }
        }
        const offset = found orelse return false;
        const removed_index = (self.head + offset) % self.slots.len;
        self.slots[removed_index].?.deinit(self.allocator);
        self.slots[removed_index] = null;

        // Shift the following entries back one slot in logical order.
        var position = offset;
        while (position + 1 < self.len) : (position += 1) {
            const from = (self.head + position + 1) % self.slots.len;
            const to = (self.head + position) % self.slots.len;
            self.slots[to] = self.slots[from];
            self.slots[from] = null;
        }
        self.len -= 1;
        return true;
    }

    /// Copies the id order without removing anything.
    pub fn ids(self: Queue, out: []u64) usize {
        const count = @min(out.len, self.len);
        for (0..count) |offset| {
            const index = (self.head + offset) % self.slots.len;
            out[offset] = self.slots[index].?.id;
        }
        return count;
    }

    pub fn clear(self: *Queue) void {
        for (0..self.len) |offset| {
            const index = (self.head + offset) % self.slots.len;
            if (self.slots[index]) |*track| track.deinit(self.allocator);
            self.slots[index] = null;
        }
        self.head = 0;
        self.len = 0;
    }
};

const testing = std.testing;

fn sampleTrack(allocator: std.mem.Allocator, id: u64) !Track {
    return .{
        .id = id,
        .title = try std.fmt.allocPrint(allocator, "track-{d}", .{id}),
        .source = try allocator.dupe(u8, "https://example.invalid/audio"),
    };
}

test "queue preserves order and refuses overflow" {
    var queue = try Queue.init(testing.allocator, 3);
    defer queue.deinit();

    try queue.push(try sampleTrack(testing.allocator, 1));
    try queue.push(try sampleTrack(testing.allocator, 2));
    try queue.push(try sampleTrack(testing.allocator, 3));
    var extra = try sampleTrack(testing.allocator, 4);
    defer extra.deinit(testing.allocator);
    try testing.expectError(error.QueueFull, queue.push(extra));

    var first = try queue.pop();
    defer first.deinit(testing.allocator);
    try testing.expectEqual(@as(u64, 1), first.id);
    var second = try queue.pop();
    defer second.deinit(testing.allocator);
    try testing.expectEqual(@as(u64, 2), second.id);
}

test "removal keeps the remaining order" {
    var queue = try Queue.init(testing.allocator, 4);
    defer queue.deinit();
    for (1..4) |id| try queue.push(try sampleTrack(testing.allocator, id));

    try testing.expect(queue.remove(2));
    try testing.expect(!queue.remove(9));
    var ids: [3]u64 = undefined;
    try testing.expectEqual(@as(usize, 2), queue.ids(&ids));
    try testing.expectEqual(@as(u64, 1), ids[0]);
    try testing.expectEqual(@as(u64, 3), ids[1]);

    try testing.expectError(error.CapacityZero, Queue.init(testing.allocator, 0));
}

test "clear releases owned tracks" {
    var queue = try Queue.init(testing.allocator, 2);
    defer queue.deinit();
    try queue.push(try sampleTrack(testing.allocator, 7));
    queue.clear();
    try testing.expect(queue.isEmpty());
}
