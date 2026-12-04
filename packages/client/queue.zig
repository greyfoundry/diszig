//! Bounded music queue core and player state machine.
//!
//! One queue owns its track metadata; callers create one per guild and keep the
//! total queue count bounded. Tracks are pushed/popped in order, removal by id
//! preserves the remaining order, and a full queue returns `error.QueueFull`
//! rather than dropping.
//!
//! `Player` layers current track, bounded history, loop mode, shuffle and seek
//! bookkeeping over two such queues. Every transition is bounded and every
//! track is owned by exactly one of current, up-next or history; `deinit` frees
//! each track once. Nothing here downloads media, shells out, starts audio I/O
//! or performs network calls.

const std = @import("std");

pub const Error = error{
    QueueFull,
    QueueEmpty,
    CapacityZero,
    IndexOutOfRange,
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

    /// Removes and returns the track at logical offset `offset` (0 is the head).
    /// The caller owns the result and the remaining order is preserved.
    pub fn popAt(self: *Queue, offset: usize) Error!Track {
        if (offset >= self.len) return error.IndexOutOfRange;
        const index = (self.head + offset) % self.slots.len;
        const track = self.slots[index].?;
        self.slots[index] = null;

        var position = offset;
        while (position + 1 < self.len) : (position += 1) {
            const from = (self.head + position + 1) % self.slots.len;
            const to = (self.head + position) % self.slots.len;
            self.slots[to] = self.slots[from];
            self.slots[from] = null;
        }
        self.len -= 1;
        return track;
    }

    /// Inserts a track before the current head. The queue owns the track and
    /// returns `error.QueueFull` without taking ownership when full.
    pub fn pushFront(self: *Queue, track: Track) Error!void {
        if (self.isFull()) return error.QueueFull;
        if (self.len != 0) {
            self.head = (self.head + self.slots.len - 1) % self.slots.len;
        }
        self.slots[self.head] = track;
        self.len += 1;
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

/// Playback repeat policy. `one` repeats the current track on `next`; `all`
/// wraps to the bounded history when the up-next queue runs dry.
pub const LoopMode = enum { off, one, all };

/// State commands accepted by `Player.applyCommand`.
pub const Command = union(enum) {
    next,
    previous,
    set_loop: LoopMode,
    toggle_shuffle,
    seek: i64,
};

/// Explicit result of a state transition or gated command.
pub const CommandOutcome = enum {
    /// The transition ran and the state may have changed.
    applied,
    /// No current track (or no history for `previous`) to act on.
    no_track,
    /// The current track has no positive duration, so seeking is disabled.
    seek_disabled,
    /// The requested seek position was outside `0..duration_ms`.
    seek_out_of_range,
    /// `previous` could not put the current track back because up-next is full.
    queue_full,
    /// This command id was already applied; nothing changed.
    duplicate,
    /// This command id is older than the last applied id; nothing changed.
    stale,
};

pub const Options = struct {
    /// Maximum owned tracks waiting to play. Must be at least one.
    max_up_next: usize,
    /// Maximum owned tracks kept for `previous` and loop-all wrapping.
    max_history: usize = 16,
    /// Caller-owned generator. The caller keeps it alive for the player's
    /// lifetime; the player never spawns or seeds a global RNG.
    random: std.Random,
    loop_mode: LoopMode = .off,
    shuffle: bool = false,
};

/// Bounded single-guild player state over owned track metadata.
///
/// `up_next` and `history` are FIFO rings. `current` is either playing or
/// idle; `next` moves the current track into history, `previous` moves it back
/// to the front of up-next. Shuffle chooses a uniformly random up-next offset
/// per advance, so tracks are neither duplicated nor dropped regardless of the
/// draw. All fields are owned by the player: copy a track out only through the
/// explicit transfer methods, and never free its strings separately.
pub const Player = struct {
    allocator: std.mem.Allocator,
    up_next: Queue,
    history: Queue,
    current: ?Track = null,
    loop_mode: LoopMode = .off,
    shuffle: bool = false,
    /// Position within the current track, maintained by `seekTo` and reset to
    /// zero on every track transition. Callers should prefer `seekTo`.
    seek_ms: i64 = 0,
    random: std.Random,
    /// Highest command id accepted by `applyCommand`; null before the first one.
    /// Do not assign this directly, or duplicate protection is bypassed.
    last_command_id: ?u64 = null,

    pub fn init(allocator: std.mem.Allocator, options: Options) Error!Player {
        if (options.max_history == 0) return error.CapacityZero;
        var up_next = try Queue.init(allocator, options.max_up_next);
        errdefer up_next.deinit();
        const history = try Queue.init(allocator, options.max_history);
        return .{
            .allocator = allocator,
            .up_next = up_next,
            .history = history,
            .loop_mode = options.loop_mode,
            .shuffle = options.shuffle,
            .random = options.random,
        };
    }

    pub fn deinit(self: *Player) void {
        if (self.current) |*track| track.deinit(self.allocator);
        self.up_next.deinit();
        self.history.deinit();
        self.* = undefined;
    }

    /// Appends a track to up-next. Ownership transfers on success only.
    pub fn enqueue(self: *Player, track: Track) Error!void {
        return self.up_next.push(track);
    }

    pub fn setLoop(self: *Player, mode: LoopMode) void {
        self.loop_mode = mode;
    }

    pub fn setShuffle(self: *Player, enabled: bool) void {
        self.shuffle = enabled;
    }

    /// Toggles shuffle and returns the new value.
    pub fn toggleShuffle(self: *Player) bool {
        self.shuffle = !self.shuffle;
        return self.shuffle;
    }

    /// Advances to the next track.
    ///
    /// `one` repeats the current track. Otherwise the next up-next track is
    /// drawn (uniformly at random when shuffle is enabled) and the old current
    /// track becomes the newest history entry. With loop `off`, running out of
    /// tracks stops playback and clears `current`; with `all`, the bounded
    /// history is recycled into up-next first, so tracks older than
    /// `max_history` have already been released and are not replayed. The
    /// outcome is `no_track` only when there is nothing to play or stop.
    pub fn next(self: *Player) CommandOutcome {
        if (self.loop_mode == .one and self.current != null) {
            self.seek_ms = 0;
            return .applied;
        }
        if (self.up_next.isEmpty() and self.loop_mode == .all) {
            self.recycleHistory();
        }
        if (!self.up_next.isEmpty()) {
            const offset = if (self.shuffle)
                self.random.uintLessThan(usize, self.up_next.len)
            else
                0;
            const next_track = self.up_next.popAt(offset) catch unreachable;
            self.rememberCurrent();
            self.current = next_track;
            self.seek_ms = 0;
            return .applied;
        }
        if (self.current != null) {
            self.rememberCurrent();
            self.seek_ms = 0;
            return .applied;
        }
        return .no_track;
    }

    /// Returns to the most recently played track. The current track goes back
    /// to the front of up-next, so `next` plays it again. Returns `queue_full`
    /// without changing anything when up-next has no room.
    pub fn previous(self: *Player) CommandOutcome {
        if (self.history.isEmpty()) return .no_track;
        if (self.up_next.isFull()) return .queue_full;

        const position = self.history.len - 1;
        const previous_track = self.history.popAt(position) catch unreachable;
        if (self.current) |track| {
            self.up_next.pushFront(track) catch unreachable;
        }
        self.current = previous_track;
        self.seek_ms = 0;
        return .applied;
    }

    /// Sets the playback position within the current track. The valid range is
    /// `0..duration_ms`; a track without a positive duration disables seeking.
    /// Out-of-range requests are rejected instead of clamped.
    pub fn seekTo(self: *Player, position_ms: i64) CommandOutcome {
        const track = self.current orelse return .no_track;
        if (track.duration_ms <= 0) return .seek_disabled;
        if (position_ms < 0 or position_ms > track.duration_ms) {
            return .seek_out_of_range;
        }
        self.seek_ms = position_ms;
        return .applied;
    }

    /// Applies a command only when `id` is newer than every accepted id. A
    /// duplicate or older id is ignored with `duplicate` or `stale`, including
    /// rejected commands: a newer id is consumed even when the transition
    /// returns `no_track`, `seek_disabled` or `seek_out_of_range`.
    pub fn applyCommand(self: *Player, id: u64, command: Command) CommandOutcome {
        if (self.last_command_id) |last| {
            if (id == last) return .duplicate;
            if (id < last) return .stale;
        }
        self.last_command_id = id;
        return switch (command) {
            .next => self.next(),
            .previous => self.previous(),
            .set_loop => |mode| blk: {
                self.loop_mode = mode;
                break :blk .applied;
            },
            .toggle_shuffle => blk: {
                self.shuffle = !self.shuffle;
                break :blk .applied;
            },
            .seek => |position_ms| self.seekTo(position_ms),
        };
    }

    fn rememberCurrent(self: *Player) void {
        const track = self.current orelse return;
        self.current = null;
        if (self.history.isFull()) {
            var oldest = self.history.pop() catch unreachable;
            oldest.deinit(self.allocator);
        }
        self.history.push(track) catch unreachable;
    }

    fn recycleHistory(self: *Player) void {
        // Current goes last so a full cycle replays the oldest entry first.
        self.rememberCurrent();
        while (!self.up_next.isFull() and !self.history.isEmpty()) {
            const track = self.history.pop() catch unreachable;
            self.up_next.push(track) catch unreachable;
        }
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

fn sampleTimedTrack(allocator: std.mem.Allocator, id: u64, duration_ms: i64) !Track {
    var track = try sampleTrack(allocator, id);
    track.duration_ms = duration_ms;
    return track;
}

/// Fills `out` with tracks 1..out.len drawn from a shuffled player seeded with
/// `seed`. Owned by the player and freed before returning.
fn shuffledOrder(allocator: std.mem.Allocator, seed: u64, out: []u64) !void {
    var prng = std.Random.DefaultPrng.init(seed);
    var player = try Player.init(allocator, .{
        .max_up_next = out.len + 1,
        .max_history = out.len + 1,
        .random = prng.random(),
        .shuffle = true,
    });
    defer player.deinit();

    for (1..out.len + 1) |id| try player.enqueue(try sampleTrack(allocator, id));
    for (out) |*slot| {
        try testing.expectEqual(CommandOutcome.applied, player.next());
        slot.* = player.current.?.id;
    }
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

test "popAt and pushFront keep the logical ring order" {
    var queue = try Queue.init(testing.allocator, 4);
    defer queue.deinit();
    for (1..4) |id| try queue.push(try sampleTrack(testing.allocator, id));

    try queue.pushFront(try sampleTrack(testing.allocator, 0));
    var moved = try queue.popAt(1);
    defer moved.deinit(testing.allocator);
    try testing.expectEqual(@as(u64, 1), moved.id);
    try testing.expectError(error.IndexOutOfRange, queue.popAt(3));

    try queue.pushFront(try sampleTrack(testing.allocator, 9));
    var extra = try sampleTrack(testing.allocator, 10);
    defer extra.deinit(testing.allocator);
    try testing.expectError(error.QueueFull, queue.pushFront(extra));

    var ids: [4]u64 = undefined;
    try testing.expectEqual(@as(usize, 4), queue.ids(&ids));
    try testing.expectEqual(@as(u64, 9), ids[0]);
    try testing.expectEqual(@as(u64, 0), ids[1]);
    try testing.expectEqual(@as(u64, 2), ids[2]);
    try testing.expectEqual(@as(u64, 3), ids[3]);
}

test "loop one repeats current without consuming up-next" {
    var prng = std.Random.DefaultPrng.init(0x1001);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 4,
        .max_history = 4,
        .random = prng.random(),
        .loop_mode = .one,
    });
    defer player.deinit();
    for (1..3) |id| try player.enqueue(try sampleTrack(testing.allocator, id));

    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(@as(u64, 1), player.current.?.id);
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(@as(u64, 1), player.current.?.id);

    var ids: [2]u64 = undefined;
    try testing.expectEqual(@as(usize, 1), player.up_next.ids(&ids));
    try testing.expectEqual(@as(u64, 2), ids[0]);

    player.setLoop(.off);
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(@as(u64, 2), player.current.?.id);
}

test "loop off stops and loop all wraps the bounded history" {
    var stopping_prng = std.Random.DefaultPrng.init(0x1002);
    var stopping = try Player.init(testing.allocator, .{
        .max_up_next = 4,
        .max_history = 4,
        .random = stopping_prng.random(),
    });
    defer stopping.deinit();
    for (1..3) |id| try stopping.enqueue(try sampleTrack(testing.allocator, id));

    for (1..3) |id| {
        try testing.expectEqual(CommandOutcome.applied, stopping.next());
        try testing.expectEqual(@as(u64, id), stopping.current.?.id);
    }
    try testing.expectEqual(CommandOutcome.applied, stopping.next());
    try testing.expect(stopping.current == null);
    try testing.expectEqual(CommandOutcome.no_track, stopping.next());

    var wrapping_prng = std.Random.DefaultPrng.init(0x1003);
    var wrapping = try Player.init(testing.allocator, .{
        .max_up_next = 4,
        .max_history = 4,
        .random = wrapping_prng.random(),
        .loop_mode = .all,
    });
    defer wrapping.deinit();
    for (1..4) |id| try wrapping.enqueue(try sampleTrack(testing.allocator, id));

    for (1..4) |id| {
        try testing.expectEqual(CommandOutcome.applied, wrapping.next());
        try testing.expectEqual(@as(u64, id), wrapping.current.?.id);
    }
    // A full cycle replays 1, 2, 3 in order.
    for (1..4) |id| {
        try testing.expectEqual(CommandOutcome.applied, wrapping.next());
        try testing.expectEqual(@as(u64, id), wrapping.current.?.id);
    }
}

test "shuffle draws every queued track exactly once" {
    var prng = std.Random.DefaultPrng.init(0x5eed);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 8,
        .max_history = 8,
        .random = prng.random(),
    });
    defer player.deinit();
    for (1..8) |id| try player.enqueue(try sampleTrack(testing.allocator, id));

    try testing.expect(player.toggleShuffle());
    var seen: [8]bool = @splat(false);
    for (0..7) |_| {
        try testing.expectEqual(CommandOutcome.applied, player.next());
        const id = player.current.?.id;
        try testing.expect(id >= 1 and id <= 7);
        try testing.expect(!seen[id]);
        seen[id] = true;
    }
    for (1..8) |id| try testing.expect(seen[id]);
    try testing.expect(player.up_next.isEmpty());

    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expect(player.current == null);
}

test "shuffle is reproducible per seed and varies across seeds" {
    var first: [7]u64 = undefined;
    var second: [7]u64 = undefined;
    try shuffledOrder(testing.allocator, 42, &first);
    try shuffledOrder(testing.allocator, 42, &second);
    try testing.expectEqualSlices(u64, &first, &second);

    var varied = false;
    var seed: u64 = 1;
    while (seed <= 16) : (seed += 1) {
        var order: [7]u64 = undefined;
        try shuffledOrder(testing.allocator, seed, &order);
        if (!std.mem.eql(u64, &first, &order)) varied = true;
    }
    try testing.expect(varied);
}

test "seek is bounded by the current track duration" {
    var prng = std.Random.DefaultPrng.init(0x2001);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 2,
        .max_history = 2,
        .random = prng.random(),
    });
    defer player.deinit();
    try player.enqueue(try sampleTimedTrack(testing.allocator, 1, 5000));

    try testing.expectEqual(CommandOutcome.no_track, player.seekTo(0));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(CommandOutcome.applied, player.seekTo(2500));
    try testing.expectEqual(@as(i64, 2500), player.seek_ms);

    try testing.expectEqual(CommandOutcome.seek_out_of_range, player.seekTo(-1));
    try testing.expectEqual(CommandOutcome.seek_out_of_range, player.seekTo(5001));
    try testing.expectEqual(@as(i64, 2500), player.seek_ms);
    try testing.expectEqual(CommandOutcome.applied, player.seekTo(5000));

    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(@as(i64, 0), player.seek_ms);
    try testing.expectEqual(CommandOutcome.no_track, player.seekTo(0));

    try player.enqueue(try sampleTimedTrack(testing.allocator, 2, 0));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(CommandOutcome.seek_disabled, player.seekTo(0));
}

test "duplicate and stale command ids are ignored" {
    var prng = std.Random.DefaultPrng.init(0x3001);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 2,
        .max_history = 2,
        .random = prng.random(),
    });
    defer player.deinit();
    for (1..3) |id| try player.enqueue(try sampleTrack(testing.allocator, id));

    try testing.expectEqual(CommandOutcome.applied, player.applyCommand(10, .next));
    try testing.expectEqual(@as(u64, 1), player.current.?.id);
    try testing.expectEqual(CommandOutcome.duplicate, player.applyCommand(10, .next));
    try testing.expectEqual(@as(u64, 1), player.current.?.id);
    try testing.expectEqual(CommandOutcome.stale, player.applyCommand(9, .next));
    try testing.expectEqual(@as(u64, 1), player.current.?.id);

    try testing.expectEqual(CommandOutcome.applied, player.applyCommand(11, .{ .set_loop = .one }));
    try testing.expectEqual(CommandOutcome.duplicate, player.applyCommand(11, .{ .set_loop = .off }));
    try testing.expectEqual(LoopMode.one, player.loop_mode);
    try testing.expectEqual(CommandOutcome.applied, player.applyCommand(12, .toggle_shuffle));
    try testing.expect(player.shuffle);
    try testing.expectEqual(CommandOutcome.stale, player.applyCommand(10, .toggle_shuffle));
    try testing.expect(player.shuffle);

    // A newer id is consumed even when the command itself is rejected.
    try testing.expectEqual(CommandOutcome.seek_disabled, player.applyCommand(13, .{ .seek = 0 }));
    try testing.expectEqual(CommandOutcome.duplicate, player.applyCommand(13, .next));
    try testing.expectEqual(@as(u64, 1), player.current.?.id);
    try testing.expectEqual(CommandOutcome.applied, player.applyCommand(14, .{ .set_loop = .off }));
    try testing.expectEqual(CommandOutcome.applied, player.applyCommand(15, .next));
    try testing.expectEqual(@as(u64, 2), player.current.?.id);
}

test "previous restores history and ownership is released exactly once" {
    var prng = std.Random.DefaultPrng.init(0x4001);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 3,
        .max_history = 2,
        .random = prng.random(),
    });
    defer player.deinit();
    for (1..4) |id| try player.enqueue(try sampleTrack(testing.allocator, id));

    for (1..4) |id| {
        try testing.expectEqual(CommandOutcome.applied, player.next());
        try testing.expectEqual(@as(u64, id), player.current.?.id);
    }
    try testing.expectEqual(CommandOutcome.applied, player.previous());
    try testing.expectEqual(@as(u64, 2), player.current.?.id);

    var ids: [3]u64 = undefined;
    try testing.expectEqual(@as(usize, 1), player.up_next.ids(&ids));
    try testing.expectEqual(@as(u64, 3), ids[0]);

    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(@as(u64, 3), player.current.?.id);
}

test "previous reports queue_full without changing state" {
    var prng = std.Random.DefaultPrng.init(0x4002);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 2,
        .max_history = 2,
        .random = prng.random(),
    });
    defer player.deinit();
    for (1..3) |id| try player.enqueue(try sampleTrack(testing.allocator, id));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try player.enqueue(try sampleTrack(testing.allocator, 3));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try player.enqueue(try sampleTrack(testing.allocator, 4));

    try testing.expectEqual(CommandOutcome.queue_full, player.previous());
    try testing.expectEqual(@as(u64, 2), player.current.?.id);
    try testing.expectEqual(@as(usize, 1), player.history.len);

    var ids: [2]u64 = undefined;
    try testing.expectEqual(@as(usize, 2), player.up_next.ids(&ids));
    try testing.expectEqual(@as(u64, 3), ids[0]);
    try testing.expectEqual(@as(u64, 4), ids[1]);
}

test "bounded history frees evicted tracks" {
    var prng = std.Random.DefaultPrng.init(0x4003);
    var player = try Player.init(testing.allocator, .{
        .max_up_next = 2,
        .max_history = 2,
        .random = prng.random(),
    });
    defer player.deinit();

    try player.enqueue(try sampleTrack(testing.allocator, 1));
    try player.enqueue(try sampleTrack(testing.allocator, 2));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try player.enqueue(try sampleTrack(testing.allocator, 3));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try player.enqueue(try sampleTrack(testing.allocator, 4));
    try testing.expectEqual(CommandOutcome.applied, player.next());
    try testing.expectEqual(CommandOutcome.applied, player.next());

    try testing.expectEqual(@as(usize, 2), player.history.len);
    var ids: [2]u64 = undefined;
    try testing.expectEqual(@as(usize, 2), player.history.ids(&ids));
    try testing.expectEqual(@as(u64, 2), ids[0]);
    try testing.expectEqual(@as(u64, 3), ids[1]);

    try testing.expectError(error.CapacityZero, Player.init(testing.allocator, .{
        .max_up_next = 2,
        .max_history = 0,
        .random = prng.random(),
    }));
}
