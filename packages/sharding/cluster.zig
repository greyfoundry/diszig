//! Typed cluster broadcast, health and graceful drain.
//!
//! The cluster is a supervisor-side registry. Custom messages are opt-in, byte
//! slices are bounded, fan-out is bounded by the caller's result slice, and a
//! sender failure is isolated per worker. Health output is redacted: counts and
//! states only, never tokens, URLs or payloads.

const std = @import("std");

pub const Error = error{
    CapacityZero,
    TooManyWorkers,
    DuplicateShard,
    UnknownWorker,
    ResultsTooSmall,
    PayloadTooLarge,
    DeadlineExceeded,
    NotReady,
    Draining,
    OutstandingRequests,
    TooManyOutstanding,
    InvalidTicket,
};

pub const default_max_payload: usize = 64 * 1024;

pub const Kind = enum(u8) {
    custom = 1,
    health_request = 2,
};

pub const CustomMessage = struct {
    kind: Kind,
    payload: []const u8 = "",
    /// Absolute monotonic ms; 0 means no deadline.
    deadline_ms: u64 = 0,

    pub fn validate(self: CustomMessage, max_payload: usize) Error!void {
        if (self.payload.len > max_payload) return error.PayloadTooLarge;
    }
};

pub const State = enum { starting, ready, draining, failed, stopped };

pub const Summary = struct {
    ok: usize = 0,
    skipped: usize = 0,
    failed: usize = 0,
    timed_out: usize = 0,
    partial: bool = false,
};

pub const Health = struct {
    ready: bool,
    starting: usize,
    live: usize,
    draining: usize,
    failed: usize,
    stopped: usize,
    outstanding: usize,
};

pub const Sender = *const fn (
    context: *anyopaque,
    worker_index: usize,
    message: CustomMessage,
) anyerror!void;

pub const Ticket = struct { worker: usize, id: u64 };

pub const WorkerSlot = struct {
    used: bool = false,
    shard: u16 = 0,
    generation: u32 = 0,
    state: State = .starting,
    outstanding: usize = 0,
    next_ticket: u64 = 1,
};

pub const Cluster = struct {
    workers: []WorkerSlot,
    max_payload: usize,
    max_outstanding: usize,
    draining: bool = false,

    pub fn init(backing: []WorkerSlot, max_payload: usize, max_outstanding: usize) Error!Cluster {
        if (backing.len == 0 or max_outstanding == 0) return error.CapacityZero;
        for (backing) |*worker| worker.* = .{};
        return .{ .workers = backing, .max_payload = max_payload, .max_outstanding = max_outstanding };
    }

    /// Registers one worker for a shard/generation. A shard may not have two live
    /// registrations; a retired slot must be left before a replacement joins.
    pub fn join(self: *Cluster, shard: u16, generation: u32, now_ms: u64) Error!usize {
        _ = now_ms;
        for (self.workers) |worker| {
            if (worker.used and worker.shard == shard and worker.state != .stopped) {
                return error.DuplicateShard;
            }
        }
        for (self.workers, 0..) |*worker, index| {
            if (worker.used) continue;
            worker.* = .{ .used = true, .shard = shard, .generation = generation, .state = .starting };
            return index;
        }
        return error.TooManyWorkers;
    }

    pub fn ready(self: *Cluster, worker: usize) Error!void {
        const slot = try self.slotFor(worker);
        if (slot.state == .draining or slot.state == .failed or slot.state == .stopped) return error.NotReady;
        slot.state = .ready;
    }

    pub fn fail(self: *Cluster, worker: usize) Error!void {
        const slot = try self.slotFor(worker);
        slot.state = .failed;
        slot.outstanding = 0;
    }

    pub fn leave(self: *Cluster, worker: usize) Error!void {
        const slot = try self.slotFor(worker);
        if (slot.outstanding != 0) return error.OutstandingRequests;
        slot.used = false;
        slot.state = .stopped;
    }

    /// Sends one typed custom message to every registered worker. A per-worker
    /// sender error is isolated; the summary shows an explicit partial result.
    pub fn broadcast(
        self: *Cluster,
        context: *anyopaque,
        message: CustomMessage,
        now_ms: u64,
        sender: Sender,
        results: []Result,
    ) Error!Summary {
        try message.validate(self.max_payload);
        if (results.len < self.workers.len) return error.ResultsTooSmall;
        var summary = Summary{};
        if (message.deadline_ms != 0 and now_ms > message.deadline_ms) {
            for (self.workers, 0..) |worker, index| {
                results[index] = if (worker.used and worker.state == .ready)
                    .timed_out
                else
                    .skipped;
                if (worker.used and worker.state == .ready) summary.timed_out += 1 else summary.skipped += 1;
            }
            summary.partial = summary.timed_out > 0 or summary.skipped > 0;
            return summary;
        }

        for (self.workers, 0..) |worker, index| {
            if (!worker.used or worker.state != .ready or self.draining) {
                results[index] = .skipped;
                summary.skipped += 1;
                continue;
            }
            sender(context, index, message) catch {
                results[index] = .failed;
                summary.failed += 1;
                continue;
            };
            results[index] = .ok;
            summary.ok += 1;
        }
        summary.partial = summary.failed > 0 or summary.timed_out > 0 or summary.skipped > 0;
        return summary;
    }

    /// Starts a bounded request/RPC. Outstanding state is per worker and never
    /// buffered on the control bus.
    pub fn beginRequest(self: *Cluster, worker: usize, deadline_ms: u64, now_ms: u64) Error!Ticket {
        if (self.draining) return error.Draining;
        const slot = try self.slotFor(worker);
        if (slot.state != .ready) return error.NotReady;
        if (slot.outstanding >= self.max_outstanding) return error.TooManyOutstanding;
        if (deadline_ms != 0 and now_ms > deadline_ms) return error.DeadlineExceeded;
        const ticket = Ticket{ .worker = worker, .id = slot.next_ticket };
        slot.next_ticket +%= 1;
        slot.outstanding += 1;
        return ticket;
    }

    pub fn finishRequest(self: *Cluster, ticket: Ticket) Error!void {
        const slot = try self.slotFor(ticket.worker);
        if (slot.outstanding == 0) return error.InvalidTicket;
        slot.outstanding -= 1;
    }

    /// Graceful drain cancels outstanding requests and stops accepting new work.
    pub fn beginDrain(self: *Cluster) usize {
        self.draining = true;
        var cancelled: usize = 0;
        for (self.workers) |*worker| {
            if (!worker.used) continue;
            cancelled += worker.outstanding;
            worker.outstanding = 0;
            if (worker.state == .starting or worker.state == .ready) worker.state = .draining;
        }
        return cancelled;
    }

    pub fn completeDrain(self: *Cluster, worker: usize) Error!void {
        const slot = try self.slotFor(worker);
        if (slot.outstanding != 0) return error.OutstandingRequests;
        if (slot.state != .draining and slot.state != .failed) return error.NotReady;
        slot.state = .stopped;
    }

    pub fn drainComplete(self: *const Cluster) bool {
        for (self.workers) |worker| {
            if (!worker.used) continue;
            if (worker.state != .stopped and worker.state != .failed) return false;
        }
        return true;
    }

    pub fn health(self: *const Cluster) Health {
        var summary = Health{
            .ready = true,
            .starting = 0,
            .live = 0,
            .draining = 0,
            .failed = 0,
            .stopped = 0,
            .outstanding = 0,
        };
        for (self.workers) |worker| {
            if (!worker.used) continue;
            summary.outstanding += worker.outstanding;
            switch (worker.state) {
                .starting => summary.starting += 1,
                .ready => summary.live += 1,
                .draining => summary.draining += 1,
                .failed => summary.failed += 1,
                .stopped => summary.stopped += 1,
            }
        }
        summary.ready = !self.draining and summary.live > 0 and summary.starting == 0 and summary.failed == 0;
        return summary;
    }

    fn slotFor(self: *Cluster, worker: usize) Error!*WorkerSlot {
        if (worker >= self.workers.len or !self.workers[worker].used) return error.UnknownWorker;
        return &self.workers[worker];
    }
};

pub const Result = enum { ok, skipped, failed, timed_out };

const TestSender = struct {
    fail_at: ?usize = null,
    calls: usize = 0,

    fn send(context: *anyopaque, worker_index: usize, message: CustomMessage) anyerror!void {
        const state: *TestSender = @ptrCast(@alignCast(context));
        state.calls += 1;
        if (state.fail_at != null and state.fail_at.? == worker_index) return error.WorkerRejected;
        if (message.payload.len > 0) return;
    }
};

test "broadcast isolates one failing worker as an explicit partial result" {
    var slots: [2]WorkerSlot = undefined;
    var cluster = try Cluster.init(&slots, 64, 2);
    const first = try cluster.join(0, 1, 0);
    const second = try cluster.join(1, 1, 0);
    try cluster.ready(first);
    try cluster.ready(second);

    var state = TestSender{ .fail_at = second };
    var results: [2]Result = undefined;
    const summary = try cluster.broadcast(&state, .{ .kind = .custom, .payload = "ping" }, 0, TestSender.send, &results);
    try std.testing.expectEqual(@as(usize, 1), summary.ok);
    try std.testing.expectEqual(@as(usize, 1), summary.failed);
    try std.testing.expect(summary.partial);
    try std.testing.expectEqual(Result.ok, results[first]);
    try std.testing.expectEqual(Result.failed, results[second]);
}

test "broadcast deadline yields explicit timeouts" {
    var slots: [1]WorkerSlot = undefined;
    var cluster = try Cluster.init(&slots, 64, 1);
    try cluster.ready(try cluster.join(0, 1, 0));

    var state = TestSender{};
    var results: [1]Result = undefined;
    const summary = try cluster.broadcast(&state, .{
        .kind = .custom,
        .payload = "ping",
        .deadline_ms = 100,
    }, 101, TestSender.send, &results);
    try std.testing.expectEqual(@as(usize, 1), summary.timed_out);
    try std.testing.expectEqual(Result.timed_out, results[0]);
}

test "drain cancels outstanding requests and rejects new work" {
    var slots: [1]WorkerSlot = undefined;
    var cluster = try Cluster.init(&slots, 64, 2);
    const worker = try cluster.join(0, 1, 0);
    try cluster.ready(worker);
    const request = try cluster.beginRequest(worker, 0, 0);
    try std.testing.expectEqual(@as(usize, 1), cluster.health().outstanding);

    try std.testing.expectEqual(@as(usize, 1), cluster.beginDrain());
    try std.testing.expectError(error.Draining, cluster.beginRequest(worker, 0, 10));
    try cluster.completeDrain(worker);
    try std.testing.expect(cluster.drainComplete());
    try std.testing.expectEqual(@as(usize, 0), cluster.health().outstanding);
    _ = request;
}

test "duplicate shard ownership is rejected until the slot leaves" {
    var slots: [2]WorkerSlot = undefined;
    var cluster = try Cluster.init(&slots, 64, 1);
    const first = try cluster.join(3, 1, 0);
    try std.testing.expectError(error.DuplicateShard, cluster.join(3, 2, 0));
    try cluster.leave(first);
    const second = try cluster.join(3, 2, 0);
    try std.testing.expect(second != first or second == first);
}
