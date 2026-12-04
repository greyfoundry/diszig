//! Parent side of hybrid worker launch and handshake.
//!
//! Credentials travel through the child's stdin pipe in the first `hello` frame,
//! never through argv or the environment. A `ready` frame with the expected
//! generation is required before the worker may own sessions. Closing stdin (or
//! the parent dying and the OS closing the pipe) gives the worker EOF, which is
//! its shutdown signal.

const std = @import("std");
const ipc = @import("ipc.zig");
const rest_coordinator = @import("rest_coordinator.zig");
const rest_sync = @import("rest_sync.zig");
const worker_mod = @import("worker.zig");

pub const Error = error{
    BadExecutable,
    HandshakeFailed,
    GenerationMismatch,
    TokenTooLong,
} || ipc.Error;

pub const Options = struct {
    /// Executable path. No credential may be placed in `extra_args`.
    executable: []const u8,
    extra_args: []const []const u8 = &.{},
    generation: u32,
    /// Borrowed only until `handshake` returns.
    token: []const u8,
    /// Optional mismatch injection for tests and fencing drills.
    handshake_generation: ?u32 = null,
    max_frame: usize = ipc.default_max_frame,
};

/// Result of reading one control frame from the child.
pub const PumpOutcome = union(enum) {
    /// The child closed stdout before a new frame.
    eof,
    /// The frame was not a routed `.rest_request`. The caller owns `frame` and
    /// must `deinit` it.
    frame: worker_mod.OwnedFrame,
    /// A `.rest_request` was answered through the coordinator link. The reply
    /// was written as `.rest_response` with the request correlation.
    rest_responded: rest_coordinator.RestDecision,
};

const rest_rejected = "rest admission rejected";

fn writeErrorFrame(
    allocator: std.mem.Allocator,
    io: std.Io,
    output: std.Io.File,
    header: ipc.Header,
    reason: []const u8,
) void {
    worker_mod.writeFrame(allocator, io, output, .{
        .kind = .error_frame,
        .generation = header.generation,
        .correlation = header.correlation,
    }, reason) catch {};
}

/// Reads at most one frame from `input` without a read-ahead buffer.
///
/// `.rest_request` frames are validated and admitted by `link` and answered on
/// `output`; every other kind is returned to the caller untouched. A request
/// that the link rejects (stale generation, expired deadline, malformed payload,
/// lost coordinator) is answered with an `.error_frame` and the link error is
/// returned to the caller, so a worker never waits for an invented decision.
/// `now_ms` is caller-supplied monotonic time. A frame larger than `max_frame`
/// fails with `FrameTooLarge` before its payload is allocated.
pub fn pumpFrame(
    allocator: std.mem.Allocator,
    io: std.Io,
    input: std.Io.File,
    output: std.Io.File,
    max_frame: usize,
    link: ?*rest_sync.CoordinatorLink,
    now_ms: u64,
) !PumpOutcome {
    var frame = (try worker_mod.readFrameFromFile(allocator, io, input, max_frame)) orelse {
        return .eof;
    };
    errdefer frame.deinit();

    if (frame.header.kind != .rest_request) return .{ .frame = frame };
    const coordinator_link = link orelse return .{ .frame = frame };

    const response = coordinator_link.handle(
        frame.header,
        frame.payload,
        now_ms,
    ) catch |err| {
        writeErrorFrame(allocator, io, output, frame.header, rest_rejected);
        return err;
    };
    const decision = switch (response) {
        .decision => |value| value,
        .none => {
            // An admission request that produced no decision would leave the
            // worker waiting; treat it as a protocol error, never a grant.
            writeErrorFrame(allocator, io, output, frame.header, rest_rejected);
            return error.InvalidKind;
        },
    };

    var decision_buffer: [rest_sync.admission_decision_len]u8 = undefined;
    const payload = rest_sync.encodeDecision(&decision_buffer, decision);
    try worker_mod.writeFrame(allocator, io, output, .{
        .kind = .rest_response,
        .generation = frame.header.generation,
        .correlation = frame.header.correlation,
    }, payload);
    frame.deinit();
    return .{ .rest_responded = decision };
}

pub const Worker = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    child: std.process.Child,
    generation: u32,
    correlation: u64 = 1,
    max_frame: usize,

    pub fn spawn(allocator: std.mem.Allocator, io: std.Io, options: Options) !Worker {
        if (options.token.len > ipc.default_max_control_payload) return error.TokenTooLong;
        var generation_buffer: [16]u8 = undefined;
        const generation_text = try std.fmt.bufPrint(&generation_buffer, "{d}", .{options.generation});

        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(allocator);
        try argv.append(allocator, options.executable);
        try argv.append(allocator, "--generation");
        try argv.append(allocator, generation_text);
        for (options.extra_args) |arg| try argv.append(allocator, arg);

        const child = std.process.spawn(io, .{
            .argv = argv.items,
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .inherit,
        }) catch return error.BadExecutable;

        return .{
            .allocator = allocator,
            .io = io,
            .child = child,
            .generation = options.generation,
            .max_frame = options.max_frame,
        };
    }

    /// Sends the credential and waits for a matching `ready` frame.
    pub fn handshake(self: *Worker, options: Options) !void {
        const stdin = self.child.stdin orelse return error.HandshakeFailed;
        const sent_generation = options.handshake_generation orelse self.generation;
        try worker_mod.writeFrame(self.allocator, self.io, stdin, .{
            .kind = .hello,
            .generation = sent_generation,
            .correlation = self.correlation,
            .deadline_ms = 0,
        }, options.token);

        const stdout = self.child.stdout orelse return error.HandshakeFailed;
        var frame = (try worker_mod.readFrameFromFile(
            self.allocator,
            self.io,
            stdout,
            options.max_frame,
        )) orelse return error.HandshakeFailed;
        defer frame.deinit();

        if (frame.header.kind != .ready) return error.HandshakeFailed;
        if (frame.header.generation != self.generation) return error.GenerationMismatch;
        if (frame.header.correlation != self.correlation) return error.HandshakeFailed;
    }

    /// Reads and, for `.rest_request`, answers one frame from the child stdout.
    /// Blocks for at most one frame; no bytes beyond that frame are consumed.
    /// Both child pipes must still be open (`StreamClosed` otherwise). See
    /// `pumpFrame` for the fail-closed error contract.
    pub fn pumpOnce(
        self: *Worker,
        link: ?*rest_sync.CoordinatorLink,
        now_ms: u64,
    ) !PumpOutcome {
        const stdout = self.child.stdout orelse return error.StreamClosed;
        const stdin = self.child.stdin orelse return error.StreamClosed;
        return pumpFrame(
            self.allocator,
            self.io,
            stdout,
            stdin,
            self.max_frame,
            link,
            now_ms,
        );
    }

    /// Closes stdin to signal EOF and reaps the worker.
    pub fn shutdown(self: *Worker) !std.process.Child.Term {
        if (self.child.stdin) |stdin| {
            stdin.close(self.io);
            self.child.stdin = null;
        }
        return self.child.wait(self.io);
    }

    /// Replacement callers must use this before transferring ownership; a
    /// non-successful term means the old worker did not exit cleanly.
    pub fn shutdownConfirmed(self: *Worker) !bool {
        const term = try self.shutdown();
        return term.success();
    }

    pub fn deinit(self: *Worker) void {
        if (self.child.stdin) |stdin| {
            stdin.close(self.io);
            self.child.stdin = null;
        }
        if (self.child.id != null) self.child.kill(self.io);
        self.* = undefined;
    }
};

const PumpHarness = struct {
    tmp: std.testing.TmpDir,
    input: std.Io.File,
    output: std.Io.File,
    output_open: bool = true,

    fn init(frame: []const u8) !PumpHarness {
        const io = std.testing.io;
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "in.bin", .data = frame });
        const input = try tmp.dir.openFile(io, "in.bin", .{});
        errdefer input.close(io);
        const output = try tmp.dir.createFile(io, "out.bin", .{ .read = true });
        return .{ .tmp = tmp, .input = input, .output = output };
    }

    fn deinit(self: *PumpHarness) void {
        const io = std.testing.io;
        self.input.close(io);
        if (self.output_open) self.output.close(io);
        self.tmp.cleanup();
    }

    fn readOutput(self: *PumpHarness) ![]u8 {
        const io = std.testing.io;
        if (self.output_open) {
            self.output.close(io);
            self.output_open = false;
        }
        return self.tmp.dir.readFileAlloc(io, "out.bin", std.testing.allocator, .limited(4096));
    }
};

fn makeCoordinator(
    buckets: []rest_coordinator.Bucket,
    writes: []u64,
) !rest_coordinator.Coordinator {
    return rest_coordinator.Coordinator.init(buckets, writes, .{
        .session_limit = .{
            .total = 1,
            .remaining = 1,
            .reset_after_ms = 1_000,
            .max_concurrency = 1,
        },
    }, 0);
}

test "pumpFrame answers a rest_request without blocking" {
    var buckets: [1]rest_coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try makeCoordinator(&buckets, &writes);
    var link = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 7 };

    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 21);
    var frame_buffer: [128]u8 = undefined;
    const encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_request,
        .generation = 7,
        .correlation = 9,
    }, admit);

    var harness = try PumpHarness.init(encoded);
    defer harness.deinit();
    const outcome = try pumpFrame(
        std.testing.allocator,
        std.testing.io,
        harness.input,
        harness.output,
        128,
        &link,
        100,
    );
    const decision = switch (outcome) {
        .rest_responded => |value| value,
        else => return error.UnexpectedOutcome,
    };
    try std.testing.expectEqual(rest_coordinator.RestDecision{ .granted = {} }, decision);

    const output = try harness.readOutput();
    defer std.testing.allocator.free(output);
    const response = try ipc.decode(output, 128);
    try std.testing.expectEqual(ipc.Kind.rest_response, response.header.kind);
    try std.testing.expectEqual(@as(u64, 9), response.header.correlation);
    const message = try rest_sync.decode(response.payload);
    try std.testing.expectEqual(rest_coordinator.RestDecision{ .granted = {} }, message.decision);
}

test "pumpFrame rejects a stale generation without charging the bucket" {
    var buckets: [1]rest_coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try makeCoordinator(&buckets, &writes);
    var link = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 7 };

    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 21);
    var frame_buffer: [128]u8 = undefined;
    const encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_request,
        .generation = 6,
        .correlation = 10,
    }, admit);

    var harness = try PumpHarness.init(encoded);
    defer harness.deinit();
    try std.testing.expectError(
        error.StaleGeneration,
        pumpFrame(
            std.testing.allocator,
            std.testing.io,
            harness.input,
            harness.output,
            128,
            &link,
            100,
        ),
    );

    const output = try harness.readOutput();
    defer std.testing.allocator.free(output);
    const response = try ipc.decode(output, 128);
    try std.testing.expectEqual(ipc.Kind.error_frame, response.header.kind);
    try std.testing.expectEqual(@as(u32, 6), response.header.generation);
    try std.testing.expectEqual(@as(u64, 10), response.header.correlation);

    // The rejected request never reached the shared bucket.
    switch (try shared.grantRest(21, 100)) {
        .granted => {},
        .wait_ms => return error.UnexpectedWait,
    }
}

test "pumpFrame rejects an expired deadline without charging the bucket" {
    var buckets: [1]rest_coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try makeCoordinator(&buckets, &writes);
    var link = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 7 };

    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 21);
    var frame_buffer: [128]u8 = undefined;
    const encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_request,
        .generation = 7,
        .correlation = 11,
        .deadline_ms = 50,
    }, admit);

    var harness = try PumpHarness.init(encoded);
    defer harness.deinit();
    try std.testing.expectError(
        error.Expired,
        pumpFrame(
            std.testing.allocator,
            std.testing.io,
            harness.input,
            harness.output,
            128,
            &link,
            100,
        ),
    );

    const output = try harness.readOutput();
    defer std.testing.allocator.free(output);
    const response = try ipc.decode(output, 128);
    try std.testing.expectEqual(ipc.Kind.error_frame, response.header.kind);
    try std.testing.expectEqual(@as(u64, 11), response.header.correlation);

    switch (try shared.grantRest(21, 100)) {
        .granted => {},
        .wait_ms => return error.UnexpectedWait,
    }
}

test "pumpFrame returns other kinds and unlinked requests untouched" {
    var command_buffer: [128]u8 = undefined;
    const command = try ipc.encode(&command_buffer, .{
        .kind = .command,
        .generation = 7,
        .correlation = 3,
    }, "run");

    var harness = try PumpHarness.init(command);
    defer harness.deinit();
    const outcome = try pumpFrame(
        std.testing.allocator,
        std.testing.io,
        harness.input,
        harness.output,
        128,
        null,
        0,
    );
    var frame = switch (outcome) {
        .frame => |value| value,
        else => return error.UnexpectedOutcome,
    };
    defer frame.deinit();
    try std.testing.expectEqual(ipc.Kind.command, frame.header.kind);
    try std.testing.expectEqualStrings("run", frame.payload);

    const output = try harness.readOutput();
    defer std.testing.allocator.free(output);
    try std.testing.expectEqual(@as(usize, 0), output.len);

    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 21);
    var request_buffer: [128]u8 = undefined;
    const request = try ipc.encode(&request_buffer, .{
        .kind = .rest_request,
        .generation = 7,
        .correlation = 12,
    }, admit);

    var unlinked = try PumpHarness.init(request);
    defer unlinked.deinit();
    // Without a link no admission is fabricated; the caller must handle it.
    const unlinked_outcome = try pumpFrame(
        std.testing.allocator,
        std.testing.io,
        unlinked.input,
        unlinked.output,
        128,
        null,
        0,
    );
    var request_frame = switch (unlinked_outcome) {
        .frame => |value| value,
        else => return error.UnexpectedOutcome,
    };
    defer request_frame.deinit();
    try std.testing.expectEqual(ipc.Kind.rest_request, request_frame.header.kind);
    try std.testing.expectEqual(@as(u64, 12), request_frame.header.correlation);
}

test "pumpFrame enforces the frame bound before allocating" {
    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 21);
    var frame_buffer: [128]u8 = undefined;
    const encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_request,
        .generation = 7,
    }, admit);

    var harness = try PumpHarness.init(encoded);
    defer harness.deinit();
    try std.testing.expectError(
        error.FrameTooLarge,
        pumpFrame(
            std.testing.allocator,
            std.testing.io,
            harness.input,
            harness.output,
            4,
            null,
            0,
        ),
    );
}

test "pumpFrame reports clean EOF" {
    var harness = try PumpHarness.init("");
    defer harness.deinit();
    const outcome = try pumpFrame(
        std.testing.allocator,
        std.testing.io,
        harness.input,
        harness.output,
        128,
        null,
        0,
    );
    switch (outcome) {
        .eof => {},
        else => return error.UnexpectedOutcome,
    }
}
