//! Versioned, bounded control IPC for the hybrid supervisor.
//!
//! Frames are fixed-header length-delimited:
//!   version u8 | kind u8 | flags u16 | generation u32 |
//!   correlation u64 | deadline_ms u64 | payload_len u32
//! All integers are little-endian. Payloads are opaque bytes; no closures,
//! function pointers, eval or serialized code are accepted. Control messages are
//! size-limited separately from large attachment streams, which must use a
//! dedicated data channel rather than this queue.
//!
//! Adding a kind is additive on the wire: a reader that does not know the kind
//! rejects it with `InvalidKind`, and a reader that does not know the frame
//! version rejects it with `InvalidVersion`. Neither path guesses at semantics.

const std = @import("std");

pub const version: u8 = 1;
pub const header_size: usize = 28;
pub const default_max_frame: usize = 1024 * 1024;
pub const default_max_control_payload: usize = 64 * 1024;

pub const Kind = enum(u8) {
    hello = 1,
    ready = 2,
    event = 3,
    command = 4,
    result = 5,
    heartbeat = 6,
    drain = 7,
    shutdown = 8,
    error_frame = 9,
    raw = 10,
    /// Worker -> coordinator REST observation (global 429 or route bucket).
    rest_report = 11,
    /// Worker -> coordinator admission request.
    rest_request = 12,
    /// Coordinator -> worker admission decision.
    rest_response = 13,

    pub fn isControl(self: Kind) bool {
        return switch (self) {
            .hello,
            .ready,
            .heartbeat,
            .drain,
            .shutdown,
            .error_frame,
            .rest_report,
            .rest_request,
            .rest_response,
            => true,
            .event, .command, .result, .raw => false,
        };
    }
};

pub const Error = error{
    InvalidVersion,
    InvalidKind,
    InvalidFlags,
    InvalidFrame,
    FrameTooLarge,
    ControlPayloadTooLarge,
    StreamClosed,
    ShortBuffer,
    QueueFull,
    QueueEmpty,
    DuplicateCorrelation,
    UnknownCorrelation,
    StaleGeneration,
    Expired,
    CapacityZero,
    OutOfMemory,
};

pub const Header = struct {
    kind: Kind,
    generation: u32 = 0,
    correlation: u64 = 0,
    /// Absolute monotonic milliseconds; 0 means no deadline.
    deadline_ms: u64 = 0,
    payload_len: u32 = 0,

    pub fn isExpired(self: Header, now_ms: u64) bool {
        return self.deadline_ms != 0 and now_ms > self.deadline_ms;
    }
};

pub const Frame = struct {
    header: Header,
    payload: []const u8,
};

pub fn encode(buffer: []u8, header: Header, payload: []const u8) Error![]const u8 {
    if (buffer.len < header_size) return error.ShortBuffer;
    if (payload.len > std.math.maxInt(u32)) return error.FrameTooLarge;
    if (buffer.len < header_size + payload.len) return error.ShortBuffer;
    if (header.kind.isControl() and payload.len > default_max_control_payload) {
        return error.ControlPayloadTooLarge;
    }
    buffer[0] = version;
    buffer[1] = @backingInt(header.kind);
    std.mem.writeInt(u16, buffer[2..4], 0, .little);
    std.mem.writeInt(u32, buffer[4..8], header.generation, .little);
    std.mem.writeInt(u64, buffer[8..16], header.correlation, .little);
    std.mem.writeInt(u64, buffer[16..24], header.deadline_ms, .little);
    std.mem.writeInt(u32, buffer[24..28], @intCast(payload.len), .little);
    @memcpy(buffer[header_size .. header_size + payload.len], payload);
    return buffer[0 .. header_size + payload.len];
}

/// Parses a header without requiring the payload to be present.
pub fn parse(bytes: []const u8) Error!Header {
    return parseHeader(bytes);
}

fn parseHeader(bytes: []const u8) Error!Header {
    if (bytes.len < header_size) return error.InvalidFrame;
    if (bytes[0] != version) return error.InvalidVersion;
    const kind = std.enums.fromInt(Kind, bytes[1]) orelse return error.InvalidKind;
    if (std.mem.readInt(u16, bytes[2..4], .little) != 0) return error.InvalidFlags;
    const payload_len = std.mem.readInt(u32, bytes[24..28], .little);
    return .{
        .kind = kind,
        .generation = std.mem.readInt(u32, bytes[4..8], .little),
        .correlation = std.mem.readInt(u64, bytes[8..16], .little),
        .deadline_ms = std.mem.readInt(u64, bytes[16..24], .little),
        .payload_len = payload_len,
    };
}

/// Decodes one complete frame. Trailing bytes are rejected.
pub fn decode(bytes: []const u8, max_frame: usize) Error!Frame {
    const header = try parseHeader(bytes);
    if (header.payload_len > max_frame) return error.FrameTooLarge;
    const total = header_size + @as(usize, header.payload_len);
    if (total != bytes.len) return error.InvalidFrame;
    if (header.kind.isControl() and @as(usize, header.payload_len) > default_max_control_payload) {
        return error.ControlPayloadTooLarge;
    }
    return .{ .header = header, .payload = bytes[header_size..] };
}

/// Incremental frame assembly. The caller provides the maximum storage; a chunk
/// or frame that would exceed it closes the stream instead of growing. After a
/// frame is returned, its payload is valid until the next `feed`/`tryNext`.
pub const Assembler = struct {
    buffer: []u8,
    max_frame: usize,
    len: usize = 0,
    failed: bool = false,

    pub fn init(buffer: []u8, max_frame: usize) Error!Assembler {
        if (buffer.len < header_size or max_frame < header_size) return error.ShortBuffer;
        return .{ .buffer = buffer, .max_frame = @min(max_frame, buffer.len) };
    }

    pub fn feed(self: *Assembler, chunk: []const u8) Error!?Frame {
        if (self.failed) return error.StreamClosed;
        if (chunk.len > self.buffer.len - self.len) {
            self.failed = true;
            return error.FrameTooLarge;
        }
        @memcpy(self.buffer[self.len .. self.len + chunk.len], chunk);
        self.len += chunk.len;
        return self.tryNext();
    }

    /// Parses a frame already buffered. Returns null for a partial header/body.
    pub fn tryNext(self: *Assembler) Error!?Frame {
        if (self.failed) return error.StreamClosed;
        if (self.len < header_size) return null;
        const header = parseHeader(self.buffer[0..header_size]) catch |err| {
            self.failed = true;
            return err;
        };
        if (header.payload_len > self.max_frame) {
            self.failed = true;
            return error.FrameTooLarge;
        }
        if (header.kind.isControl() and header.payload_len > default_max_control_payload) {
            self.failed = true;
            return error.ControlPayloadTooLarge;
        }
        const total = header_size + @as(usize, header.payload_len);
        if (total > self.buffer.len) {
            self.failed = true;
            return error.FrameTooLarge;
        }
        if (self.len < total) return null;

        const payload = self.buffer[header_size..total];
        const remainder = self.len - total;
        if (remainder > 0) std.mem.copyForwards(u8, self.buffer[0..remainder], self.buffer[total..self.len]);
        self.len = remainder;
        return .{ .header = header, .payload = payload };
    }

    pub fn reset(self: *Assembler) void {
        self.len = 0;
        self.failed = false;
    }
};

/// Bounded FIFO of owned frames. Push copies; pop transfers ownership.
pub const Mailbox = struct {
    pub const Owned = struct {
        allocator: std.mem.Allocator,
        header: Header,
        payload: []u8,

        pub fn deinit(self: *Owned) void {
            self.allocator.free(self.payload);
            self.* = undefined;
        }
    };

    allocator: std.mem.Allocator,
    slots: []?Owned,
    head: usize = 0,
    tail: usize = 0,
    count: usize = 0,
    max_frame: usize,

    pub fn init(allocator: std.mem.Allocator, capacity: usize, max_frame: usize) Error!Mailbox {
        if (capacity == 0) return error.CapacityZero;
        const slots = try allocator.alloc(?Owned, capacity);
        for (slots) |*slot| slot.* = null;
        return .{ .allocator = allocator, .slots = slots, .max_frame = max_frame };
    }

    pub fn deinit(self: *Mailbox) void {
        while (self.pop()) |*owned| {
            var value = owned.*;
            value.deinit();
        }
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn push(self: *Mailbox, header: Header, payload: []const u8) !void {
        if (self.count == self.slots.len) return error.QueueFull;
        if (payload.len > self.max_frame) return error.FrameTooLarge;
        if (header.kind.isControl() and payload.len > default_max_control_payload) {
            return error.ControlPayloadTooLarge;
        }
        const copy = try self.allocator.dupe(u8, payload);
        self.slots[self.tail] = .{
            .allocator = self.allocator,
            .header = .{
                .kind = header.kind,
                .generation = header.generation,
                .correlation = header.correlation,
                .deadline_ms = header.deadline_ms,
                .payload_len = @intCast(copy.len),
            },
            .payload = copy,
        };
        self.tail = (self.tail + 1) % self.slots.len;
        self.count += 1;
    }

    pub fn pop(self: *Mailbox) ?Owned {
        if (self.count == 0) return null;
        const value = self.slots[self.head].?;
        self.slots[self.head] = null;
        self.head = (self.head + 1) % self.slots.len;
        self.count -= 1;
        return value;
    }

    pub fn len(self: *const Mailbox) usize {
        return self.count;
    }
};

/// Shared append-only frame writer. The mutex prevents interleaved bytes from
/// concurrent producers; capacity is bounded by the caller's buffer.
pub const SharedWriter = struct {
    buffer: []u8,
    io: std.Io,
    len: usize = 0,
    mutex: std.Io.Mutex = .init,

    pub fn init(buffer: []u8, io: std.Io) SharedWriter {
        return .{ .buffer = buffer, .io = io };
    }

    pub fn write(self: *SharedWriter, header: Header, payload: []const u8) Error!void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const encoded = try encode(self.buffer[self.len..], header, payload);
        self.len += encoded.len;
    }

    pub fn bytes(self: *const SharedWriter) []const u8 {
        return self.buffer[0..self.len];
    }
};

/// Bounded pending-request bookkeeping. Correlation ids are unique while
/// pending; stale generation and expired deadlines are explicit errors.
pub const Pending = struct {
    pub const Entry = struct {
        correlation: u64 = 0,
        generation: u32 = 0,
        deadline_ms: u64 = 0,
        used: bool = false,
    };

    entries: []Entry,
    count: usize = 0,

    pub fn init(backing: []Entry) Error!Pending {
        if (backing.len == 0) return error.CapacityZero;
        for (backing) |*entry| entry.* = .{};
        return .{ .entries = backing };
    }

    pub fn register(self: *Pending, correlation: u64, generation: u32, deadline_ms: u64) Error!void {
        if (correlation == 0) return error.InvalidFrame;
        for (self.entries) |entry| {
            if (entry.used and entry.correlation == correlation) return error.DuplicateCorrelation;
        }
        for (self.entries) |*entry| {
            if (!entry.used) {
                entry.* = .{
                    .correlation = correlation,
                    .generation = generation,
                    .deadline_ms = deadline_ms,
                    .used = true,
                };
                self.count += 1;
                return;
            }
        }
        return error.QueueFull;
    }

    /// Resolves and removes a pending request. Expired entries are removed.
    pub fn resolve(self: *Pending, correlation: u64, generation: u32, now_ms: u64) Error!Entry {
        for (self.entries, 0..) |entry, index| {
            if (!entry.used or entry.correlation != correlation) continue;
            if (entry.generation != generation) return error.StaleGeneration;
            if (entry.deadline_ms != 0 and now_ms > entry.deadline_ms) {
                self.entries[index].used = false;
                self.count -= 1;
                return error.Expired;
            }
            self.entries[index].used = false;
            self.count -= 1;
            return entry;
        }
        return error.UnknownCorrelation;
    }

    pub fn len(self: *const Pending) usize {
        return self.count;
    }
};

test "frame round-trip includes version, kind, generation, correlation and deadline" {
    var buffer: [256]u8 = undefined;
    const header = Header{ .kind = .command, .generation = 3, .correlation = 42, .deadline_ms = 1_000 };
    const encoded = try encode(&buffer, header, "payload");
    const frame = try decode(encoded, 256);
    try std.testing.expectEqual(Kind.command, frame.header.kind);
    try std.testing.expectEqual(@as(u32, 3), frame.header.generation);
    try std.testing.expectEqual(@as(u64, 42), frame.header.correlation);
    try std.testing.expectEqual(@as(u64, 1_000), frame.header.deadline_ms);
    try std.testing.expectEqualStrings("payload", frame.payload);
}

test "partial header and body assemble to one frame" {
    var buffer: [256]u8 = undefined;
    const encoded = try encode(&buffer, .{ .kind = .hello }, "hi");
    const copy = encoded;

    var assembler_buffer: [256]u8 = undefined;
    var assembler = try Assembler.init(&assembler_buffer, 256);
    var index: usize = 0;
    var frame: ?Frame = null;
    while (index < copy.len) : (index += 1) {
        if (try assembler.feed(copy[index .. index + 1])) |value| frame = value;
    }
    try std.testing.expectEqualStrings("hi", frame.?.payload);
    try std.testing.expectEqual(@as(usize, 0), assembler.len);
}

test "oversized and invalid frames fail closed" {
    var storage: [header_size]u8 = undefined;
    var input: [header_size]u8 = undefined;
    input[0] = 2; // invalid version
    var assembler = try Assembler.init(&storage, header_size);
    try std.testing.expectError(error.InvalidVersion, assembler.feed(&input));
    try std.testing.expectError(error.StreamClosed, assembler.feed(&input));

    var oversized: [256]u8 = undefined;
    const encoded = try encode(&oversized, .{ .kind = .event }, "payload");
    // The payload is 7 bytes; a 4-byte payload bound must reject it.
    try std.testing.expectError(error.FrameTooLarge, decode(encoded, 4));
}

test "mailbox is bounded and transfers ownership" {
    var mailbox = try Mailbox.init(std.testing.allocator, 1, 64);
    defer mailbox.deinit();
    try mailbox.push(.{ .kind = .event }, "one");
    try std.testing.expectError(error.QueueFull, mailbox.push(.{ .kind = .event }, "two"));
    var owned = mailbox.pop().?;
    defer owned.deinit();
    try std.testing.expectEqualStrings("one", owned.payload);
}

test "pending requests reject stale generation and expiry" {
    var backing: [4]Pending.Entry = undefined;
    var pending = try Pending.init(&backing);
    try pending.register(1, 2, 100);
    try std.testing.expectError(error.StaleGeneration, pending.resolve(1, 1, 0));
    try std.testing.expectError(error.Expired, pending.resolve(1, 2, 101));
    try pending.register(2, 2, 0);
    _ = try pending.resolve(2, 2, 999);
    try std.testing.expectError(error.UnknownCorrelation, pending.resolve(2, 2, 999));
}

test "concurrent writers do not interleave frames" {
    const Writer = struct {
        fn run(shared: *SharedWriter, start: u32) void {
            var index: u32 = 0;
            while (index < 20) : (index += 1) {
                shared.write(.{
                    .kind = .event,
                    .generation = start,
                    .correlation = index,
                }, "payload") catch return;
            }
        }
    };

    var buffer: [4096]u8 = undefined;
    var shared = SharedWriter.init(&buffer, std.testing.io);
    var threads: [4]std.Thread = undefined;
    for (&threads, 0..) |*thread, index| {
        thread.* = try std.Thread.spawn(.{}, Writer.run, .{ &shared, @as(u32, @intCast(index)) });
    }
    for (threads) |thread| thread.join();

    var offset: usize = 0;
    var count: usize = 0;
    while (offset < shared.len) {
        const remaining = shared.bytes()[offset..];
        const payload_len = std.mem.readInt(u32, remaining[24..28], .little);
        const frame_len = header_size + @as(usize, payload_len);
        const frame = try decode(remaining[0..frame_len], 256);
        try std.testing.expectEqualStrings("payload", frame.payload);
        offset += frame_len;
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 80), count);
}
