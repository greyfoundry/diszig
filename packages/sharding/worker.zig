//! Worker side of the hybrid process handshake.
//!
//! The parent supplies credentials inside the first `hello` frame over the
//! child's stdin pipe, never in argv or the environment. The worker proves its
//! generation with a `ready` frame, then serves control frames until stdin
//! reaches EOF (parent/coordinator loss) or a `shutdown` frame arrives.

const std = @import("std");
const ipc = @import("ipc.zig");
const rest_coordinator = @import("rest_coordinator.zig");
const rest_sync = @import("rest_sync.zig");

pub const Error = error{
    BadHandshake,
    GenerationMismatch,
    NoHandshake,
    PayloadTooLarge,
    WorkerProtocolError,
} || ipc.Error;

pub const Outcome = enum(u8) {
    exited = 0,
    handshake_failed = 3,
    protocol_error = 4,
};

/// Caller-supplied REST admission policy for `.rest_request` frames.
///
/// `payload` is borrowed for the duration of the call only and must not be
/// retained. The returned decision is encoded into a `.rest_response` with the
/// request's generation and correlation. Any error is answered with an
/// `.error_frame`; the worker never invents a grant or a wait on the caller's
/// behalf. The handler owns validation (`rest_sync.decode`) and any deadline
/// policy.
pub const RestAdmission = struct {
    context: ?*anyopaque = null,
    handle: *const fn (
        context: ?*anyopaque,
        header: ipc.Header,
        payload: []const u8,
    ) anyerror!rest_coordinator.RestDecision,
};

pub const Config = struct {
    expected_generation: ?u32 = null,
    max_frame: usize = ipc.default_max_frame,
    /// Optional admission policy. When null, every `.rest_request` is answered
    /// with an `.error_frame` so the caller fails closed instead of blocking.
    rest_admission: ?RestAdmission = null,
};

pub const OwnedFrame = struct {
    allocator: std.mem.Allocator,
    header: ipc.Header,
    payload: []u8,

    pub fn deinit(self: *OwnedFrame) void {
        self.allocator.free(self.payload);
        self.* = undefined;
    }
};

/// Reads one complete frame. Returns null on a clean EOF before any header byte.
pub fn readFrame(allocator: std.mem.Allocator, reader: *std.Io.Reader, max_frame: usize) !?OwnedFrame {
    var header_bytes: [ipc.header_size]u8 = undefined;
    const first = try reader.readSliceShort(&header_bytes);
    if (first == 0) return null;
    if (first < header_bytes.len) try reader.readSliceAll(header_bytes[first..]);

    const header = try ipc.parse(&header_bytes);
    if (header.payload_len > max_frame) return error.FrameTooLarge;
    if (header.kind.isControl() and header.payload_len > ipc.default_max_control_payload) {
        return error.ControlPayloadTooLarge;
    }
    const payload = try allocator.alloc(u8, header.payload_len);
    errdefer allocator.free(payload);
    try reader.readSliceAll(payload);
    return .{ .allocator = allocator, .header = header, .payload = payload };
}

fn readExactly(io: std.Io, file: std.Io.File, buffer: []u8) !void {
    var filled: usize = 0;
    while (filled < buffer.len) {
        const count = file.readStreaming(io, &.{buffer[filled..]}) catch |err| switch (err) {
            error.EndOfStream => return error.StreamClosed,
            else => return err,
        };
        if (count == 0) return error.StreamClosed;
        filled += count;
    }
}

/// Reads one frame directly from `file` without a read-ahead buffer.
///
/// Only the declared header and payload are read, so a caller that pumps one
/// frame at a time cannot lose bytes belonging to the next frame. The payload
/// length is checked against `max_frame` and the control-payload bound before
/// anything is allocated. Returns null on a clean EOF before the first header
/// byte and `StreamClosed` for a truncated frame.
pub fn readFrameFromFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    file: std.Io.File,
    max_frame: usize,
) !?OwnedFrame {
    var header_bytes: [ipc.header_size]u8 = undefined;
    const first = file.readStreaming(io, &.{header_bytes[0..]}) catch |err| switch (err) {
        error.EndOfStream => return null,
        else => return err,
    };
    if (first == 0) return null;
    if (first < header_bytes.len) try readExactly(io, file, header_bytes[first..]);

    const header = try ipc.parse(&header_bytes);
    if (header.payload_len > max_frame) return error.FrameTooLarge;
    if (header.kind.isControl() and header.payload_len > ipc.default_max_control_payload) {
        return error.ControlPayloadTooLarge;
    }
    const payload = try allocator.alloc(u8, header.payload_len);
    errdefer allocator.free(payload);
    if (header.payload_len != 0) try readExactly(io, file, payload);
    return .{ .allocator = allocator, .header = header, .payload = payload };
}

pub fn writeFrame(
    allocator: std.mem.Allocator,
    io: std.Io,
    file: std.Io.File,
    header: ipc.Header,
    payload: []const u8,
) !void {
    const buffer = try allocator.alloc(u8, ipc.header_size + payload.len);
    defer allocator.free(buffer);
    const encoded = try ipc.encode(buffer, header, payload);
    try file.writeStreamingAll(io, encoded);
}

fn writeError(
    allocator: std.mem.Allocator,
    io: std.Io,
    output: std.Io.File,
    header: ipc.Header,
    reason: []const u8,
) void {
    writeFrame(allocator, io, output, .{
        .kind = .error_frame,
        .generation = header.generation,
        .correlation = header.correlation,
    }, reason) catch {};
}

/// Serves the worker protocol. The first frame must be `hello`; its payload is
/// the credential and is not logged. Returns the process exit code.
///
/// `.rest_request` frames are routed to `config.rest_admission`. A frame from a
/// generation other than the handshaked one, a missing handler, or a handler
/// error is answered with an `.error_frame` carrying the request correlation;
/// no admission is fabricated. A handler decision is answered with
/// `.rest_response`. Existing `command`, `heartbeat` and `shutdown` behaviour is
/// unchanged.
pub fn serve(
    allocator: std.mem.Allocator,
    io: std.Io,
    input: std.Io.File,
    output: std.Io.File,
    config: Config,
) !u8 {
    var hello = (try readFrameFromFile(allocator, io, input, config.max_frame)) orelse {
        return @backingInt(Outcome.handshake_failed);
    };
    defer hello.deinit();

    if (hello.header.kind != .hello) {
        return @backingInt(Outcome.handshake_failed);
    }
    if (config.expected_generation) |expected| {
        if (hello.header.generation != expected) {
            writeError(allocator, io, output, hello.header, "generation mismatch");
            return @backingInt(Outcome.handshake_failed);
        }
    }

    const generation = hello.header.generation;

    // Credential payload is intentionally discarded without logging.
    try writeFrame(allocator, io, output, .{
        .kind = .ready,
        .generation = generation,
        .correlation = hello.header.correlation,
    }, "");

    while (true) {
        var frame = (try readFrameFromFile(allocator, io, input, config.max_frame)) orelse {
            return @backingInt(Outcome.exited);
        };
        defer frame.deinit();
        switch (frame.header.kind) {
            .shutdown => return @backingInt(Outcome.exited),
            .command => {
                try writeFrame(allocator, io, output, .{
                    .kind = .result,
                    .generation = frame.header.generation,
                    .correlation = frame.header.correlation,
                }, "ok");
            },
            .rest_request => {
                if (frame.header.generation != generation) {
                    writeError(allocator, io, output, frame.header, "stale rest request");
                    continue;
                }
                const admission = config.rest_admission orelse {
                    writeError(allocator, io, output, frame.header, "rest admission unavailable");
                    continue;
                };
                const decision = admission.handle(
                    admission.context,
                    frame.header,
                    frame.payload,
                ) catch {
                    writeError(allocator, io, output, frame.header, "rest admission failed");
                    continue;
                };
                var decision_buffer: [rest_sync.admission_decision_len]u8 = undefined;
                const payload = rest_sync.encodeDecision(&decision_buffer, decision);
                try writeFrame(allocator, io, output, .{
                    .kind = .rest_response,
                    .generation = frame.header.generation,
                    .correlation = frame.header.correlation,
                }, payload);
            },
            .heartbeat => {},
            else => {},
        }
    }
}

fn appendFrame(buffer: []u8, offset: *usize, header: ipc.Header, payload: []const u8) !void {
    const encoded = try ipc.encode(buffer[offset.*..], header, payload);
    offset.* += encoded.len;
}

fn nextFrame(bytes: []const u8, offset: *usize, max_frame: usize) !ipc.Frame {
    const header = try ipc.parse(bytes[offset.*..]);
    const total = ipc.header_size + @as(usize, header.payload_len);
    const frame = try ipc.decode(bytes[offset.* .. offset.* + total], max_frame);
    offset.* += total;
    return frame;
}

const ServeRun = struct {
    tmp: std.testing.TmpDir,
    output: []u8,
    code: u8,

    fn deinit(self: *ServeRun) void {
        std.testing.allocator.free(self.output);
        self.tmp.cleanup();
    }
};

fn runServe(input: []const u8, config: Config) !ServeRun {
    var tmp = std.testing.tmpDir(.{});
    errdefer tmp.cleanup();
    const io = std.testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "in.bin", .data = input });
    const in_file = try tmp.dir.openFile(io, "in.bin", .{});
    defer in_file.close(io);
    const out_file = try tmp.dir.createFile(io, "out.bin", .{ .read = true });
    var output_open = true;
    errdefer if (output_open) out_file.close(io);

    const code = try serve(std.testing.allocator, io, in_file, out_file, config);
    out_file.close(io);
    output_open = false;
    const output = try tmp.dir.readFileAlloc(io, "out.bin", std.testing.allocator, .limited(4096));
    return .{ .tmp = tmp, .output = output, .code = code };
}

test "serve answers a rest_request through the supplied admission handler" {
    var input: [1024]u8 = undefined;
    var len: usize = 0;
    try appendFrame(&input, &len, .{ .kind = .hello, .generation = 7, .correlation = 1 }, "token");
    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 42);
    try appendFrame(&input, &len, .{
        .kind = .rest_request,
        .generation = 7,
        .correlation = 9,
    }, admit);
    try appendFrame(&input, &len, .{ .kind = .shutdown, .generation = 7 }, "");

    const Handler = struct {
        fn handle(
            context: ?*anyopaque,
            header: ipc.Header,
            payload: []const u8,
        ) anyerror!rest_coordinator.RestDecision {
            const calls: *usize = @ptrCast(@alignCast(context.?));
            calls.* += 1;
            try std.testing.expectEqual(ipc.Kind.rest_request, header.kind);
            const message = try rest_sync.decode(payload);
            switch (message) {
                .admit => |request| try std.testing.expectEqual(@as(u64, 42), request.key),
                else => return error.UnexpectedPayload,
            }
            return .granted;
        }
    };

    var calls: usize = 0;
    var run = try runServe(input[0..len], .{
        .expected_generation = 7,
        .rest_admission = .{ .context = &calls, .handle = Handler.handle },
    });
    defer run.deinit();

    try std.testing.expectEqual(@as(u8, @backingInt(Outcome.exited)), run.code);
    try std.testing.expectEqual(@as(usize, 1), calls);

    var offset: usize = 0;
    const ready = try nextFrame(run.output, &offset, 1024);
    try std.testing.expectEqual(ipc.Kind.ready, ready.header.kind);
    const response = try nextFrame(run.output, &offset, 1024);
    try std.testing.expectEqual(ipc.Kind.rest_response, response.header.kind);
    try std.testing.expectEqual(@as(u32, 7), response.header.generation);
    try std.testing.expectEqual(@as(u64, 9), response.header.correlation);
    const decision = try rest_sync.decode(response.payload);
    try std.testing.expectEqual(rest_coordinator.RestDecision{ .granted = {} }, decision.decision);
    try std.testing.expectEqual(run.output.len, offset);
}

test "serve without an admission handler fails closed" {
    var input: [1024]u8 = undefined;
    var len: usize = 0;
    try appendFrame(&input, &len, .{ .kind = .hello, .generation = 3, .correlation = 1 }, "token");
    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 5);
    try appendFrame(&input, &len, .{
        .kind = .rest_request,
        .generation = 3,
        .correlation = 11,
    }, admit);
    try appendFrame(&input, &len, .{ .kind = .shutdown, .generation = 3 }, "");

    var run = try runServe(input[0..len], .{ .expected_generation = 3 });
    defer run.deinit();

    var offset: usize = 0;
    _ = try nextFrame(run.output, &offset, 1024);
    const response = try nextFrame(run.output, &offset, 1024);
    try std.testing.expectEqual(ipc.Kind.error_frame, response.header.kind);
    try std.testing.expectEqual(@as(u64, 11), response.header.correlation);
    try std.testing.expectEqualStrings("rest admission unavailable", response.payload);
}

test "serve rejects a rest_request from a stale generation without calling the handler" {
    var input: [1024]u8 = undefined;
    var len: usize = 0;
    try appendFrame(&input, &len, .{ .kind = .hello, .generation = 7, .correlation = 1 }, "token");
    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 5);
    try appendFrame(&input, &len, .{
        .kind = .rest_request,
        .generation = 6,
        .correlation = 12,
    }, admit);
    try appendFrame(&input, &len, .{ .kind = .shutdown, .generation = 7 }, "");

    const Handler = struct {
        fn handle(
            context: ?*anyopaque,
            _: ipc.Header,
            _: []const u8,
        ) anyerror!rest_coordinator.RestDecision {
            const calls: *usize = @ptrCast(@alignCast(context.?));
            calls.* += 1;
            return error.UnexpectedCall;
        }
    };

    var calls: usize = 0;
    var run = try runServe(input[0..len], .{
        .expected_generation = 7,
        .rest_admission = .{ .context = &calls, .handle = Handler.handle },
    });
    defer run.deinit();

    try std.testing.expectEqual(@as(usize, 0), calls);
    var offset: usize = 0;
    _ = try nextFrame(run.output, &offset, 1024);
    const response = try nextFrame(run.output, &offset, 1024);
    try std.testing.expectEqual(ipc.Kind.error_frame, response.header.kind);
    try std.testing.expectEqual(@as(u32, 6), response.header.generation);
    try std.testing.expectEqual(@as(u64, 12), response.header.correlation);
    try std.testing.expectEqualStrings("stale rest request", response.payload);
}

test "serve enforces the configured frame bound before allocating a payload" {
    var input: [1024]u8 = undefined;
    var len: usize = 0;
    try appendFrame(&input, &len, .{ .kind = .hello, .generation = 7, .correlation = 1 }, "token");
    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit = rest_sync.encodeAdmit(&admit_buffer, 5);
    try appendFrame(&input, &len, .{
        .kind = .rest_request,
        .generation = 7,
        .correlation = 13,
    }, admit);

    // The hello payload fits in 8 bytes; the admission payload does not.
    try std.testing.expectError(
        error.FrameTooLarge,
        runServe(input[0..len], .{ .expected_generation = 7, .max_frame = 8 }),
    );
}
