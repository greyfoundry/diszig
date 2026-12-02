//! Voice WebSocket transport and control driver.
//!
//! This layer owns the voice socket and the Hello/Ready/heartbeat/close state
//! machine. UDP, RTP, DAVE binary handling and media remain separate batches.
//! The socket is the same vendored client used by the main Gateway; voice adds
//! the documented version 8 query and binary frame support.

const std = @import("std");
const gateway_mod = @import("gateway");
const protocol = @import("protocol");
const voice_gateway = @import("gateway.zig");
const session_mod = @import("session.zig");
const recovery_mod = @import("recovery.zig");

pub const transport = gateway_mod.transport;
pub const Message = transport.Message;

pub const Error = transport.Error || voice_gateway.Error || session_mod.Error || error{
    InvalidEndpoint,
    EndpointTooLong,
};

pub const voice_version: u8 = 8;

/// Builds `wss://{endpoint}/?v=8` from the host[:port] value in
/// VOICE_SERVER_UPDATE. Schemes, paths, userinfo, queries and fragments are
/// rejected rather than guessed.
pub fn buildUrl(endpoint: []const u8, buffer: []u8) Error![]const u8 {
    if (endpoint.len == 0 or endpoint.len > 512) return error.InvalidEndpoint;
    if (std.mem.indexOf(u8, endpoint, "://") != null) return error.InvalidEndpoint;
    for (endpoint) |c| {
        if (c == 0 or c == '\r' or c == '\n' or c == '/' or c == '?' or
            c == '#' or c == '@' or c == '"' or c == '\\')
        {
            return error.InvalidEndpoint;
        }
    }
    var writer = std.Io.Writer.fixed(buffer);
    writer.print("wss://{s}/?v={d}", .{ endpoint, voice_version }) catch return error.EndpointTooLong;
    return writer.buffered();
}

pub const Options = struct {
    endpoint: []const u8,
    max_message_bytes: usize = 1024 * 1024,
    read_buffer_bytes: usize = 16 * 1024,
    handshake_timeout_ms: u32 = 10_000,
    ca_bundle: ?std.crypto.Certificate.Bundle = null,
    max_dave_version: u16 = 1,
    /// Extra handshake headers ("Name: value" pairs joined by CRLF). Discord's
    /// edge rejects upgrades without a recognisable User-Agent.
    extra_handshake_headers: ?[]const u8 = null,
};

pub const Connection = struct {
    inner: transport.Connection,

    pub fn connect(allocator: std.mem.Allocator, io: std.Io, options: Options) !Connection {
        var url_buffer: [640]u8 = undefined;
        const text = try buildUrl(options.endpoint, &url_buffer);
        const url = try transport.Url.parse(text);
        const inner = try transport.Connection.connect(allocator, io, .{
            .url = url,
            .max_message_bytes = options.max_message_bytes,
            .read_buffer_bytes = options.read_buffer_bytes,
            .compression = .none,
            .handshake_timeout_ms = options.handshake_timeout_ms,
            .ca_bundle = options.ca_bundle,
            .extra_handshake_headers = options.extra_handshake_headers,
        });
        return .{ .inner = inner };
    }

    pub fn deinit(self: *Connection) void {
        self.inner.deinit();
    }

    pub fn isClosed(self: *const Connection) bool {
        return self.inner.isClosed();
    }

    pub fn next(self: *Connection) !Message {
        return self.inner.next();
    }

    pub fn sendText(self: *Connection, payload: []const u8) !void {
        return self.inner.sendText(payload);
    }

    pub fn sendBinary(self: *Connection, payload: []const u8) !void {
        return self.inner.sendBinary(payload);
    }

    pub fn close(self: *Connection, code: ?u16, reason: []const u8) void {
        self.inner.close(code, reason);
    }
};

/// Control event returned by the driver. `action` covers JSON control; `binary`
/// is an opaque DAVE frame for the live DAVE batch; `raw_text` is an opcode this
/// batch does not interpret.
pub const Event = union(enum) {
    action: session_mod.Action,
    binary: []const u8,
    raw_text: struct {
        op: u8,
        payload: []const u8,
    },
};

pub const Driver = struct {
    session: session_mod.Session,
    recovery: recovery_mod.Recovery,
    max_payload: usize,

    pub fn init(max_dave_version: u16, max_payload: usize) !Driver {
        if (max_payload == 0) return error.InvalidConfiguration;
        return .{
            .session = try session_mod.Session.init(max_dave_version),
            .recovery = recovery_mod.Recovery.init(.{}),
            .max_payload = max_payload,
        };
    }

    /// Handles one text control payload. The caller owns `allocator` and must
    /// reset it after using returned slices; they borrow that arena.
    pub fn onText(self: *Driver, allocator: std.mem.Allocator, text: []const u8) !Event {
        if (text.len > self.max_payload) return error.InputTooLarge;
        const Envelope = struct {
            op: u8,
            d: ?std.json.Value = null,
            seq: ?i64 = null,
        };
        const envelope = try protocol.json.parseBounded(
            Envelope,
            allocator,
            text,
            self.max_payload,
            .{ .ignore_unknown_fields = true },
        );
        if (envelope.value.seq) |seq| {
            if (seq >= 0 and seq <= std.math.maxInt(u16)) self.session.onSequence(@intCast(seq));
        }
        const action: session_mod.Action = switch (envelope.value.op) {
            @backingInt(voice_gateway.Opcode.hello) => try self.session.onHello(
                try voice_gateway.parsePayload(
                    voice_gateway.Hello,
                    allocator,
                    text,
                    .hello,
                    self.max_payload,
                ),
            ),
            @backingInt(voice_gateway.Opcode.ready) => try self.session.onReady(
                try voice_gateway.parsePayload(
                    voice_gateway.Ready,
                    allocator,
                    text,
                    .ready,
                    self.max_payload,
                ),
            ),
            @backingInt(voice_gateway.Opcode.session_description) => try self.session.onSessionDescription(
                try voice_gateway.parsePayload(
                    voice_gateway.SessionDescription,
                    allocator,
                    text,
                    .session_description,
                    self.max_payload,
                ),
            ),
            @backingInt(voice_gateway.Opcode.heartbeat_ack) => self.session.onHeartbeatAck(
                try voice_gateway.parsePayload(
                    voice_gateway.HeartbeatAck,
                    allocator,
                    text,
                    .heartbeat_ack,
                    self.max_payload,
                ),
            ),
            @backingInt(voice_gateway.Opcode.resumed) => try self.session.onResumed(),
            else => return .{ .raw_text = .{ .op = envelope.value.op, .payload = text } },
        };
        return .{ .action = action };
    }

    pub fn onBinary(self: *Driver, payload: []const u8) Event {
        _ = self;
        return .{ .binary = payload };
    }

    pub fn onClose(self: *Driver, code: u16) Event {
        return .{ .action = self.session.onClose(code) };
    }

    pub fn heartbeat(self: *Driver, now_ms: u64) ?session_mod.Action {
        return self.session.heartbeatDue(now_ms);
    }

    pub fn recoveryDecision(self: *Driver, code: u16) recovery_mod.Decision {
        return self.recovery.onClose(code);
    }
};
