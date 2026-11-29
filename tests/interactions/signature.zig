//! Signed HTTP interaction contracts.

const std = @import("std");
const diszig = @import("diszig");
const http = diszig.interactions.http;

fn signedRequest(
    out_signature: *[128]u8,
    body: []const u8,
    timestamp: []const u8,
    key_pair: std.crypto.sign.Ed25519.KeyPair,
) !http.Request {
    var message: [256]u8 = undefined;
    if (timestamp.len + body.len > message.len) return error.MessageTooLong;
    @memcpy(message[0..timestamp.len], timestamp);
    @memcpy(message[timestamp.len .. timestamp.len + body.len], body);
    const signature = try key_pair.sign(message[0 .. timestamp.len + body.len], null);
    out_signature.* = std.fmt.bytesToHex(signature.toBytes(), .lower);
    return .{ .signature = out_signature, .timestamp = timestamp, .body = body };
}

test "exact signed body verifies and classifies" {
    const key_pair = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(31));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try http.Verifier.initHex(&public_hex);

    var signature: [128]u8 = undefined;
    const request = try signedRequest(&signature, "{\"type\":2}", "1700000000", key_pair);
    const verified = try verifier.verify(std.testing.allocator, request, 0);
    try std.testing.expectEqualStrings("{\"type\":2}", verified.body);
    try std.testing.expectEqual(
        diszig.interactions.lifecycle.InteractionType.application_command,
        try http.classify(std.testing.allocator, verified.body),
    );
}

test "tampered or unsigned requests are rejected" {
    const key_pair = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(37));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try http.Verifier.initHex(&public_hex);

    var signature: [128]u8 = undefined;
    const request = try signedRequest(&signature, "{\"type\":1}", "1700000000", key_pair);
    var tampered = request;
    tampered.body = "{\"type\":1}\n";
    try std.testing.expectError(error.InvalidSignature, verifier.verify(std.testing.allocator, tampered, 0));

    var unsigned = request;
    unsigned.signature = null;
    try std.testing.expectError(error.MissingSignature, verifier.verify(std.testing.allocator, unsigned, 0));
}

test "dispatch answers ping and bounds the body" {
    const key_pair = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(41));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    var verifier = try http.Verifier.initHex(&public_hex);

    var signature: [128]u8 = undefined;
    const request = try signedRequest(&signature, "{\"type\":1}", "1700000000", key_pair);

    var marker: u8 = 0;
    const response = try http.dispatch(
        std.testing.allocator,
        verifier,
        request,
        0,
        &marker,
        struct {
            fn call(_: *anyopaque, _: diszig.interactions.lifecycle.InteractionType, _: []const u8) anyerror!http.Response {
                return error.Unreachable;
            }
        }.call,
    );
    try std.testing.expectEqualStrings(http.pong_body, response.body);

    verifier.max_body_bytes = 2;
    try std.testing.expectError(error.BodyTooLarge, verifier.verify(std.testing.allocator, request, 0));
}
