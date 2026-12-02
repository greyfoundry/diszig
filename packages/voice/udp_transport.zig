//! Bounded voice UDP transport: discovery, RTP send/receive and keepalive.
//!
//! The socket is opened only after the voice WebSocket reaches Ready. Callers
//! drive discovery and the receive loop explicitly; no hidden thread is started.

const std = @import("std");
const net = std.Io.net;
const voice_gateway = @import("gateway.zig");
const udp_mod = @import("udp.zig");
const rtp_mod = @import("rtp.zig");

pub const Error = udp_mod.Error || rtp_mod.Error || error{
    MissingServer,
    MissingKey,
    PacketTooLarge,
    SourceMismatch,
};

pub const Options = struct {
    bind_address: net.IpAddress,
    max_packet_bytes: usize = 1500,
    receive_timeout_ms: u32 = 1000,
};

pub const Transport = struct {
    socket: udp_mod.UdpSocket,
    cipher: rtp_mod.Cipher,
    server: ?net.IpAddress = null,
    ssrc: u32 = 0,
    sequence: u16 = 0,
    timestamp: u32 = 0,
    max_packet_bytes: usize,
    receive_timeout_ms: u32,

    pub fn init(io: std.Io, options: Options) !Transport {
        if (options.max_packet_bytes < rtp_mod.fixed_header_len + rtp_mod.tag_len + rtp_mod.nonce_len) {
            return error.PacketTooLarge;
        }
        return .{
            .socket = try udp_mod.UdpSocket.init(io, options.bind_address),
            .cipher = rtp_mod.Cipher.init(.aead_xchacha20_poly1305_rtpsize),
            .max_packet_bytes = options.max_packet_bytes,
            .receive_timeout_ms = options.receive_timeout_ms,
        };
    }

    pub fn close(self: *Transport, io: std.Io) void {
        self.socket.close(io);
        self.cipher.deinit();
    }

    /// The local bound address, useful for loopback tests and diagnostics.
    pub fn localAddress(self: *const Transport) net.IpAddress {
        return self.socket.socket.address;
    }

    pub fn setServer(self: *Transport, ip: net.IpAddress) void {
        self.server = ip;
    }

    pub fn setSession(self: *Transport, ssrc: u32, mode: voice_gateway.EncryptionMode, key: [32]u8) void {
        self.ssrc = ssrc;
        self.cipher.deinit();
        self.cipher = rtp_mod.Cipher.init(mode);
        self.cipher.setKey(key);
    }

    /// Performs IP discovery against the voice server and returns the external
    /// address. The returned address borrows `response_buffer`.
    pub fn discover(
        self: *Transport,
        io: std.Io,
        server: net.IpAddress,
        ssrc: u32,
        request_buffer: []u8,
        response_buffer: []u8,
    ) !udp_mod.Discovery {
        self.server = server;
        self.ssrc = ssrc;
        return self.socket.discover(
            io,
            &server,
            ssrc,
            self.receive_timeout_ms,
            request_buffer,
            response_buffer,
        );
    }

    /// Encrypts and sends one Opus payload. Sequence and timestamp advance with
    /// wrapping arithmetic; 20 ms at 48 kHz is 960 samples.
    pub fn sendAudio(self: *Transport, io: std.Io, opus_payload: []const u8, out: []u8) !void {
        const server = self.server orelse return error.MissingServer;
        const header = rtp_mod.Header{
            .sequence = self.sequence,
            .timestamp = self.timestamp,
            .ssrc = self.ssrc,
            .length = rtp_mod.fixed_header_len,
        };
        const packet = try self.cipher.encrypt(out, header, opus_payload);
        self.sequence +%= 1;
        self.timestamp +%= 960;
        try self.socket.send(io, &server, packet);
    }

    /// Sends an encrypted empty RTP packet as a keepalive.
    pub fn sendKeepalive(self: *Transport, io: std.Io, out: []u8) !void {
        return self.sendAudio(io, &.{}, out);
    }

    /// Receives and authenticates one packet. The result borrows `out`; packets
    /// from another source are rejected instead of decrypted.
    pub fn receive(self: *Transport, io: std.Io, packet_buffer: []u8, out: []u8) ![]const u8 {
        const message = try self.socket.receiveTimeout(io, packet_buffer, self.receive_timeout_ms);
        if (self.server) |expected| {
            if (!sameAddress(message.from, expected)) return error.SourceMismatch;
        }
        return self.cipher.decrypt(out, message.data);
    }

    /// Blocking receive for tests or callers with an already-queued datagram.
    pub fn receiveBlocking(self: *Transport, io: std.Io, packet_buffer: []u8, out: []u8) ![]const u8 {
        const message = try self.socket.receiveBlocking(io, packet_buffer);
        if (self.server) |expected| {
            if (!sameAddress(message.from, expected)) return error.SourceMismatch;
        }
        return self.cipher.decrypt(out, message.data);
    }

    fn sameAddress(a: net.IpAddress, b: net.IpAddress) bool {
        return switch (a) {
            .ip4 => |left| switch (b) {
                .ip4 => |right| left.port == right.port and std.mem.eql(u8, &left.bytes, &right.bytes),
                else => false,
            },
            .ip6 => |left| switch (b) {
                .ip6 => |right| left.port == right.port and std.mem.eql(u8, &left.bytes, &right.bytes),
                else => false,
            },
        };
    }
};
