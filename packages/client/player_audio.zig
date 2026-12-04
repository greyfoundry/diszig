//! Bounded bridge between `queue.Player` metadata and a caller-supplied audio
//! sink.
//!
//! The adapter is not an audio engine. It never spawns threads, opens devices,
//! reads files or touches Opus/UDP; it translates player state transitions into
//! `start`/`stop`/`seek` callbacks on a small vtable. The sink itself (and any
//! decode/transport work behind it) is entirely the caller's responsibility.
//!
//! ## Ownership
//!
//! - The adapter allocates nothing and owns no memory. `Adapter.init` borrows
//!   the `queue.Player`; the player must outlive the adapter and is released by
//!   `Player.deinit`.
//! - `Sink.context` is caller-owned. `Adapter.deinit` stops a playing sink at
//!   most once and never frees the context.
//! - `TrackView` strings passed to `startFn` borrow player storage and are valid
//!   only for the duration of that call. A sink that needs them later must copy.
//!
//! ## Ordering and failure
//!
//! A player transition is applied first because it is metadata-only and cannot
//! fail; sink calls follow. On a callback failure the adapter returns a typed
//! error and keeps its bookkeeping truthful instead of guessing:
//!
//! - A failed `stop` leaves `playing == true`: the sink may still be running, so
//!   the next track is not started. The player has already advanced.
//! - A failed `start` leaves `playing == false`; the player has already
//!   advanced. `startCurrent` or `resync` retries from the current state.
//! - A failed `seek` restores `player.seek_ms` to its previous value, so the
//!   player and the sink still agree on the old position.
//!
//! `resync` is the explicit recovery path after any callback error. Commands are
//! never retried implicitly, and a callback is never assumed to have half
//! succeeded.

const std = @import("std");
const queue = @import("queue.zig");

pub const Error = error{
    /// `startFn` failed; no track is marked as playing.
    SinkStartFailed,
    /// `stopFn` failed; the sink may still be playing the previous track.
    SinkStopFailed,
    /// `seekFn` failed; the previous seek position is still in effect.
    SinkSeekFailed,
};

/// Borrowed description of the track a sink is asked to start. The slices are
/// only valid during the `startFn` call; copy anything that must outlive it.
pub const TrackView = struct {
    id: u64,
    title: []const u8,
    source: []const u8,
    duration_ms: i64,
};

/// Caller-supplied playback control surface. Every function may fail; failures
/// are mapped to `Error` and never retried by the adapter.
///
/// `stopFn` must be idempotent: `deinit` may call it after an earlier `stop`
/// failed, and the adapter cannot know whether the first call took effect.
pub const Sink = struct {
    context: *anyopaque,
    startFn: *const fn (context: *anyopaque, track: TrackView) anyerror!void,
    stopFn: *const fn (context: *anyopaque) anyerror!void,
    seekFn: *const fn (context: *anyopaque, position_ms: i64) anyerror!void,
};

/// Result of `applyCommand`. `state` is the player result; `audio` is true only
/// when the sink was successfully asked to change state (start, stop or seek).
pub const Result = struct {
    state: queue.CommandOutcome,
    audio: bool,
};

/// Single-player adapter. Instantiate one per `queue.Player` and keep it on the
/// same thread as that player; it holds no locks and does no synchronization.
pub const Adapter = struct {
    /// Borrowed; never freed or mutated through this field's lifetime rules.
    /// Commands go through `applyCommand` so the sink stays in step.
    player: *queue.Player,
    sink: Sink,
    /// Adapter belief: `startFn` succeeded and no matching `stopFn` succeeded.
    /// Do not assign directly; it exists so callers can inspect divergence.
    playing: bool = false,
    /// Id passed to the last successful `startFn`, or null while stopped.
    started_id: ?u64 = null,

    pub fn init(player: *queue.Player, sink: Sink) Adapter {
        return .{ .player = player, .sink = sink };
    }

    /// Stops a playing sink once (a retry when an earlier `stop` failed), then
    /// invalidates the adapter. The adapter owns no allocations, so nothing else
    /// is freed: the player and sink context remain the caller's. A stop error is
    /// discarded here; call `stop` first when the failure matters. Call exactly
    /// once, like any Zig `deinit`.
    pub fn deinit(self: *Adapter) void {
        if (self.playing) {
            self.sink.stopFn(self.sink.context) catch {};
            self.playing = false;
            self.started_id = null;
        }
        self.* = undefined;
    }

    /// Starts the player's current track when the adapter is stopped. Returns
    /// false when there is no current track or when `playing` is already true;
    /// use `resync` when the sink may have diverged from the player.
    ///
    /// When `player.seek_ms` is non-zero it is re-applied with `seekFn` after
    /// `startFn`. If that seek fails the adapter stops the freshly started
    /// sink and returns `error.SinkSeekFailed`; if the compensating stop also
    /// fails the sink is left marked playing and `error.SinkStopFailed` is
    /// returned, because that failure is the one that can still produce audio.
    pub fn startCurrent(self: *Adapter) Error!bool {
        const track = self.player.current orelse return false;
        if (self.playing) return false;
        try self.startSink(track);
        return true;
    }

    /// Stops the sink. Returns false when nothing was playing. On failure the
    /// adapter keeps `playing == true` because the sink may still be running.
    pub fn stop(self: *Adapter) Error!bool {
        if (!self.playing) return false;
        self.sink.stopFn(self.sink.context) catch return error.SinkStopFailed;
        self.playing = false;
        self.started_id = null;
        return true;
    }

    /// Reconciles the sink with the player after a failed callback: stops when
    /// idle, otherwise restarts the current track and re-applies `seek_ms`.
    /// Safe to call at any time; it never allocates and never loops.
    pub fn resync(self: *Adapter) Error!void {
        if (self.player.current == null) {
            _ = try self.stop();
            return;
        }
        _ = try self.transition();
    }

    /// Applies a deduplicated player command and mirrors it to the sink.
    ///
    /// `duplicate`, `stale`, `no_track`, `seek_disabled`, `seek_out_of_range`
    /// and `queue_full` change nothing and make no sink call. A seek while the
    /// sink is stopped updates `player.seek_ms` only; the position is applied
    /// by the next `startCurrent` or `resync`.
    ///
    /// On `error.SinkStartFailed` / `error.SinkStopFailed` the player has
    /// already consumed the command and advanced (or not) according to the
    /// outcome; on `error.SinkSeekFailed` the player position is rolled back.
    /// Use `resync` to recover.
    pub fn applyCommand(self: *Adapter, id: u64, command: queue.Command) Error!Result {
        switch (command) {
            .next, .previous => {
                const state = self.player.applyCommand(id, command);
                if (state != .applied) return .{ .state = state, .audio = false };
                const changed = try self.transition();
                return .{ .state = state, .audio = changed };
            },
            .seek => |position_ms| {
                const previous_seek = self.player.seek_ms;
                const state = self.player.applyCommand(id, command);
                if (state != .applied) return .{ .state = state, .audio = false };
                if (!self.playing) return .{ .state = state, .audio = false };
                self.sink.seekFn(self.sink.context, position_ms) catch {
                    self.player.seek_ms = previous_seek;
                    return error.SinkSeekFailed;
                };
                return .{ .state = state, .audio = true };
            },
            .set_loop, .toggle_shuffle => {
                return .{
                    .state = self.player.applyCommand(id, command),
                    .audio = false,
                };
            },
        }
    }

    /// Stops the old sink target (when playing) and starts the player's current
    /// track (when any). Returns true when a sink call succeeded.
    fn transition(self: *Adapter) Error!bool {
        var changed = false;
        if (self.playing) {
            _ = try self.stop();
            changed = true;
        }
        const track = self.player.current orelse return changed;
        try self.startSink(track);
        return true;
    }

    fn startSink(self: *Adapter, track: queue.Track) Error!void {
        const view = TrackView{
            .id = track.id,
            .title = track.title,
            .source = track.source,
            .duration_ms = track.duration_ms,
        };
        self.sink.startFn(self.sink.context, view) catch return error.SinkStartFailed;
        self.playing = true;
        self.started_id = track.id;

        if (self.player.seek_ms != 0) {
            self.sink.seekFn(self.sink.context, self.player.seek_ms) catch {
                // Do not leave the sink playing from an unexpected position.
                self.sink.stopFn(self.sink.context) catch return error.SinkStopFailed;
                self.playing = false;
                self.started_id = null;
                return error.SinkSeekFailed;
            };
        }
    }
};

const testing = std.testing;

/// Deterministic fake sink. It flags ordering violations instead of hiding
/// them: a start while already running, or a seek while stopped, is a bug in
/// the adapter and increments `violations`.
const FakeFailure = enum { start, stop, seek };

const FakeSink = struct {
    starts: usize = 0,
    stops: usize = 0,
    seeks: usize = 0,
    running: bool = false,
    started_id: ?u64 = null,
    last_seek: i64 = 0,
    violations: usize = 0,
    fail: ?FakeFailure = null,

    fn failing(self: FakeSink, kind: FakeFailure) bool {
        return self.fail == kind;
    }

    fn start(context: *anyopaque, track: TrackView) anyerror!void {
        const self: *FakeSink = @ptrCast(@alignCast(context));
        if (self.failing(.start)) return error.FakeSinkFailure;
        if (self.running) self.violations += 1;
        self.starts += 1;
        self.running = true;
        self.started_id = track.id;
    }

    fn stop(context: *anyopaque) anyerror!void {
        const self: *FakeSink = @ptrCast(@alignCast(context));
        if (self.failing(.stop)) return error.FakeSinkFailure;
        self.stops += 1;
        self.running = false;
        self.started_id = null;
    }

    fn seek(context: *anyopaque, position_ms: i64) anyerror!void {
        const self: *FakeSink = @ptrCast(@alignCast(context));
        if (self.failing(.seek)) return error.FakeSinkFailure;
        if (!self.running) self.violations += 1;
        self.seeks += 1;
        self.last_seek = position_ms;
    }

    fn sink(self: *FakeSink) Sink {
        return .{ .context = self, .startFn = start, .stopFn = stop, .seekFn = seek };
    }
};

/// Live-byte accounting allocator. It only wraps allocation bookkeeping; the
/// child allocator still performs the real work and reports leaks on exit.
const CountingAllocator = struct {
    child: std.mem.Allocator,
    live: usize = 0,
    peak: usize = 0,

    const vtable = std.mem.Allocator.VTable{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };

    fn allocator(self: *CountingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    fn note(self: *CountingAllocator, old_len: usize, new_len: usize) void {
        self.live = self.live - old_len + new_len;
        self.peak = @max(self.peak, self.live);
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        const memory = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.note(0, len);
        return memory;
    }

    fn resize(
        context: *anyopaque,
        memory: []u8,
        alignment: std.mem.Alignment,
        new_len: usize,
        ret_addr: usize,
    ) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        if (!self.child.rawResize(memory, alignment, new_len, ret_addr)) return false;
        self.note(memory.len, new_len);
        return true;
    }

    fn remap(
        context: *anyopaque,
        memory: []u8,
        alignment: std.mem.Alignment,
        new_len: usize,
        ret_addr: usize,
    ) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        const result = self.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        self.note(memory.len, new_len);
        return result;
    }

    fn free(
        context: *anyopaque,
        memory: []u8,
        alignment: std.mem.Alignment,
        ret_addr: usize,
    ) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        self.child.rawFree(memory, alignment, ret_addr);
        self.live -= memory.len;
    }
};

fn fakeTrack(allocator: std.mem.Allocator, id: u64, duration_ms: i64) !queue.Track {
    return .{
        .id = id,
        .title = try std.fmt.allocPrint(allocator, "track-{d}", .{id}),
        .source = try allocator.dupe(u8, "https://example.invalid/audio"),
        .duration_ms = duration_ms,
    };
}

test "adapter maps transitions and fails without lying about sink state" {
    var prng = std.Random.DefaultPrng.init(0xA0);
    var player = try queue.Player.init(testing.allocator, .{
        .max_up_next = 3,
        .max_history = 2,
        .random = prng.random(),
    });
    defer player.deinit();

    try player.enqueue(try fakeTrack(testing.allocator, 1, 6000));
    try player.enqueue(try fakeTrack(testing.allocator, 2, 4000));

    var fake = FakeSink{};
    var adapter = Adapter.init(&player, fake.sink());

    // Idle player: starting is a no-op, not an error.
    try testing.expect(!(try adapter.startCurrent()));
    try testing.expectEqual(@as(usize, 0), fake.starts);

    const first = try adapter.applyCommand(1, .next);
    try testing.expectEqual(queue.CommandOutcome.applied, first.state);
    try testing.expect(first.audio);
    try testing.expectEqual(@as(u64, 1), fake.started_id.?);
    try testing.expect(adapter.playing);

    const seek = try adapter.applyCommand(2, .{ .seek = 1500 });
    try testing.expectEqual(queue.CommandOutcome.applied, seek.state);
    try testing.expectEqual(@as(i64, 1500), player.seek_ms);
    try testing.expectEqual(@as(i64, 1500), fake.last_seek);

    // Out-of-range seeks change nothing and never reach the sink.
    const seeks_before = fake.seeks;
    const rejected = try adapter.applyCommand(3, .{ .seek = 6001 });
    try testing.expectEqual(queue.CommandOutcome.seek_out_of_range, rejected.state);
    try testing.expect(!rejected.audio);
    try testing.expectEqual(seeks_before, fake.seeks);
    try testing.expectEqual(@as(i64, 1500), player.seek_ms);

    // A failed seek is rolled back so player and sink agree.
    fake.fail = .seek;
    try testing.expectError(error.SinkSeekFailed, adapter.applyCommand(4, .{ .seek = 2500 }));
    try testing.expectEqual(@as(i64, 1500), player.seek_ms);
    fake.fail = null;

    // A failed stop keeps `playing` truthful and never starts the new track.
    const starts_before = fake.starts;
    fake.fail = .stop;
    try testing.expectError(error.SinkStopFailed, adapter.applyCommand(5, .next));
    try testing.expectEqual(@as(u64, 2), player.current.?.id);
    try testing.expect(adapter.playing);
    try testing.expectEqual(@as(?u64, 1), adapter.started_id);
    try testing.expectEqual(starts_before, fake.starts);
    fake.fail = null;

    // resync recovers: stop the stale target, then start the new current track.
    try adapter.resync();
    try testing.expect(adapter.playing);
    try testing.expectEqual(@as(?u64, 2), adapter.started_id);
    try testing.expectEqual(@as(u64, 2), fake.started_id.?);

    // A failed start leaves the adapter stopped; startCurrent retries.
    try player.enqueue(try fakeTrack(testing.allocator, 3, 1000));
    fake.fail = .start;
    try testing.expectError(error.SinkStartFailed, adapter.applyCommand(6, .next));
    try testing.expectEqual(@as(u64, 3), player.current.?.id);
    try testing.expect(!adapter.playing);
    try testing.expect(adapter.started_id == null);
    fake.fail = null;
    try testing.expect(try adapter.startCurrent());
    try testing.expect(adapter.playing);
    try testing.expectEqual(@as(?u64, 3), adapter.started_id);

    // Read-only commands report applied without touching the sink.
    const sink_calls = fake.starts + fake.stops + fake.seeks;
    try testing.expectEqual(
        queue.CommandOutcome.applied,
        (try adapter.applyCommand(7, .{ .set_loop = .all })).state,
    );
    try testing.expectEqual(
        queue.CommandOutcome.applied,
        (try adapter.applyCommand(8, .toggle_shuffle)).state,
    );
    try testing.expectEqual(sink_calls, fake.starts + fake.stops + fake.seeks);
    try testing.expectEqual(
        queue.CommandOutcome.duplicate,
        (try adapter.applyCommand(8, .next)).state,
    );

    // deinit stops exactly once, then frees nothing of its own.
    const stops_before = fake.stops;
    adapter.deinit();
    try testing.expectEqual(stops_before + 1, fake.stops);
    try testing.expect(!fake.running);
    try testing.expectEqual(@as(usize, 0), fake.violations);
}

test "pressure: 10k bounded commands keep memory, sink and invariants stable" {
    var counting = CountingAllocator{ .child = testing.allocator };
    const allocator = counting.allocator();

    var prng = std.Random.DefaultPrng.init(0x5EED_2802);
    const random = prng.random();

    const max_up_next: usize = 8;
    const max_history: usize = 4;
    // up_next slots + history slots + one current track, each holding a short
    // title and a fixed source; this bound leaves ample headroom.
    const live_bound: usize = 8 * 1024;

    var fake = FakeSink{};
    var playing_at_end = false;
    var stops_before: usize = 0;

    {
        var player = try queue.Player.init(allocator, .{
            .max_up_next = max_up_next,
            .max_history = max_history,
            .random = random,
            .shuffle = true,
        });
        defer player.deinit();

        var adapter = Adapter.init(&player, fake.sink());
        defer adapter.deinit();

        var next_track_id: u64 = 1;
        var command_id: u64 = 0;
        var applied: usize = 0;

        for (0..max_up_next) |_| {
            const duration = 1000 + @as(i64, @intCast(next_track_id % 7)) * 500;
            try player.enqueue(try fakeTrack(allocator, next_track_id, duration));
            next_track_id += 1;
        }

        var iteration: usize = 0;
        while (iteration < 10_000) : (iteration += 1) {
            command_id += 1;

            // Keep the queue fed without ever exceeding its capacity.
            if (player.up_next.len < max_up_next / 2) {
                const duration = 1000 + @as(i64, @intCast(next_track_id % 7)) * 500;
                try player.enqueue(try fakeTrack(allocator, next_track_id, duration));
                next_track_id += 1;
            }

            const command = switch (random.uintLessThan(u8, 100)) {
                0...39 => queue.Command.next,
                40...54 => queue.Command.previous,
                55...79 => queue.Command{ .seek = random.intRangeAtMost(i64, -500, 7000) },
                80...89 => queue.Command.toggle_shuffle,
                else => queue.Command{ .set_loop = switch (random.uintLessThan(u8, 3)) {
                    0 => queue.LoopMode.off,
                    1 => queue.LoopMode.one,
                    else => queue.LoopMode.all,
                } },
            };

            const result = try adapter.applyCommand(command_id, command);
            if (result.state == .applied) applied += 1;

            // Every successful step must leave sink and player in agreement.
            try testing.expectEqual(@as(usize, 0), fake.violations);
            try testing.expectEqual(adapter.playing, player.current != null);
            if (adapter.playing) {
                try testing.expectEqual(player.current.?.id, adapter.started_id.?);
            } else {
                try testing.expect(adapter.started_id == null);
            }
            try testing.expect(player.up_next.len <= max_up_next);
            try testing.expect(player.history.len <= max_history);
            if (player.current) |track| {
                try testing.expect(player.seek_ms >= 0);
                try testing.expect(player.seek_ms <= track.duration_ms);
            }
            try testing.expect(counting.live <= live_bound);
        }

        try testing.expectEqual(@as(u64, 10_000), command_id);
        try testing.expect(applied > 0);
        try testing.expect(counting.peak <= live_bound);
        // starts - stops equals one exactly while a track is playing.
        try testing.expectEqual(fake.starts, fake.stops + @intFromBool(adapter.playing));

        playing_at_end = adapter.playing;
        stops_before = fake.stops;
    }

    try testing.expectEqual(stops_before + @intFromBool(playing_at_end), fake.stops);
    try testing.expectEqual(@as(usize, 0), counting.live);
    try testing.expectEqual(@as(usize, 0), fake.violations);
}
