//! Parent side of hybrid worker launch and handshake.
//!
//! Credentials travel through the child's stdin pipe in the first `hello` frame,
//! never through argv or the environment. A `ready` frame with the expected
//! generation is required before the worker may own sessions. Closing stdin (or
//! the parent dying and the OS closing the pipe) gives the worker EOF, which is
//! its shutdown signal.

const std = @import("std");
const ipc = @import("ipc.zig");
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

pub const Worker = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    child: std.process.Child,
    generation: u32,
    correlation: u64 = 1,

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
        var read_buffer: [4096]u8 = undefined;
        var reader = stdout.readerStreaming(self.io, &read_buffer);
        var frame = (try worker_mod.readFrame(
            self.allocator,
            &reader.interface,
            options.max_frame,
        )) orelse return error.HandshakeFailed;
        defer frame.deinit();

        if (frame.header.kind != .ready) return error.HandshakeFailed;
        if (frame.header.generation != self.generation) return error.GenerationMismatch;
        if (frame.header.correlation != self.correlation) return error.HandshakeFailed;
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
