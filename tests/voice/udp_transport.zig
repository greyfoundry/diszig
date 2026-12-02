//! Voice UDP transport contracts: loopback RTP encryption, source rejection and
//! bounded packet handling. No Discord socket is opened.

const std = @import("std");
const diszig = @import("diszig");
const voice = diszig.voice;

fn loopback() !std.Io.net.IpAddress {
    return std.Io.net.IpAddress.parse("127.0.0.1", 0);
}

test "loopback RTP audio round-trips with source binding" {
    const io = std.testing.io;

    var sender = try voice.udp_transport.Transport.init(io, .{
        .bind_address = try loopback(),
        .receive_timeout_ms = 2000,
    });
    defer sender.close(io);
    var receiver = try voice.udp_transport.Transport.init(io, .{
        .bind_address = try loopback(),
        .receive_timeout_ms = 2000,
    });
    defer receiver.close(io);

    const key: [32]u8 = @splat(7);
    const mode = voice.gateway.EncryptionMode.aead_xchacha20_poly1305_rtpsize;
    sender.setSession(42, mode, key);
    receiver.setSession(0, mode, key);
    sender.setServer(receiver.localAddress());
    receiver.setServer(sender.localAddress());

    var send_buffer: [256]u8 = undefined;
    var packet_buffer: [256]u8 = undefined;
    var plaintext: [256]u8 = undefined;
    try sender.sendAudio(io, "opus-frame", &send_buffer);

    const decrypted = try receiver.receiveBlocking(io, &packet_buffer, &plaintext);
    try std.testing.expectEqualStrings("opus-frame", decrypted);
}

test "receiver rejects packets from an unexpected source" {
    const io = std.testing.io;

    var sender = try voice.udp_transport.Transport.init(io, .{
        .bind_address = try loopback(),
        .receive_timeout_ms = 2000,
    });
    defer sender.close(io);
    var receiver = try voice.udp_transport.Transport.init(io, .{
        .bind_address = try loopback(),
        .receive_timeout_ms = 2000,
    });
    defer receiver.close(io);

    const key: [32]u8 = @splat(3);
    const mode = voice.gateway.EncryptionMode.aead_xchacha20_poly1305_rtpsize;
    sender.setSession(1, mode, key);
    receiver.setSession(0, mode, key);
    sender.setServer(receiver.localAddress());
    receiver.setServer(try std.Io.net.IpAddress.parse("127.0.0.2", 9999));

    var send_buffer: [256]u8 = undefined;
    var packet_buffer: [256]u8 = undefined;
    var plaintext: [256]u8 = undefined;
    try sender.sendAudio(io, "x", &send_buffer);

    try std.testing.expectError(error.SourceMismatch, receiver.receiveBlocking(io, &packet_buffer, &plaintext));
}

test "packet buffer smaller than the crypto overhead is rejected" {
    const io = std.testing.io;
    var transport = try voice.udp_transport.Transport.init(io, .{
        .bind_address = try loopback(),
    });
    defer transport.close(io);
    try std.testing.expectError(error.PacketTooLarge, voice.udp_transport.Transport.init(io, .{
        .bind_address = try loopback(),
        .max_packet_bytes = 8,
    }));
}
