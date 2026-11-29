//! Worker side of the hybrid process handshake.
//!
//! The parent supplies credentials inside the first `hello` frame over the
//! child's stdin pipe, never in argv or the environment. The worker proves its
//! generation with a `ready` frame, then serves control frames until stdin
//! reaches EOF (parent/coordinator loss) or a `shutdown` frame arrives.

const std = @import("std");
const ipc = @import("ipc.zig");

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

pub const Config = struct {
    expected_generation: ?u32 = null,
    max_frame: usize = ipc.default_max_frame,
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

/// Serves the worker protocol. The first frame must be `hello`; its payload is
/// the credential and is not logged. Returns the process exit code.
pub fn serve(
    allocator: std.mem.Allocator,
    io: std.Io,
    input: std.Io.File,
    output: std.Io.File,
    config: Config,
) !u8 {
    var read_buffer: [4096]u8 = undefined;
    var reader = input.readerStreaming(io, &read_buffer);

    var hello = (try readFrame(allocator, &reader.interface, config.max_frame)) orelse {
        return @backingInt(Outcome.handshake_failed);
    };
    defer hello.deinit();

    if (hello.header.kind != .hello) {
        return @backingInt(Outcome.handshake_failed);
    }
    if (config.expected_generation) |expected| {
        if (hello.header.generation != expected) {
            writeFrame(allocator, io, output, .{
                .kind = .error_frame,
                .generation = hello.header.generation,
                .correlation = hello.header.correlation,
            }, "generation mismatch") catch {};
            return @backingInt(Outcome.handshake_failed);
        }
    }

    // Credential payload is intentionally discarded without logging.
    try writeFrame(allocator, io, output, .{
        .kind = .ready,
        .generation = hello.header.generation,
        .correlation = hello.header.correlation,
    }, "");

    while (true) {
        var frame = (try readFrame(allocator, &reader.interface, config.max_frame)) orelse {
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
            .heartbeat => {},
            else => {},
        }
    }
}
