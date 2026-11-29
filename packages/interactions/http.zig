//! Signed HTTP interaction delivery.
//!
//! The raw request body is verified with Ed25519 over
//! `X-Signature-Timestamp ++ body` before any JSON parsing. Header and body
//! sizes are bounded, failures never reach a callback, and the public key is
//! never included in errors. Discord does not publish a replay window, so the
//! optional timestamp-skew policy is caller-selected rather than implied.

const std = @import("std");
const lifecycle = @import("lifecycle.zig");

const Ed25519 = std.crypto.sign.Ed25519;

pub const Error = error{
    MissingSignature,
    InvalidSignatureEncoding,
    InvalidSignature,
    MissingTimestamp,
    InvalidTimestamp,
    InvalidPublicKey,
    BodyTooLarge,
    StaleTimestamp,
    InvalidJson,
    UnsupportedInteractionType,
};

pub const default_max_body_bytes: usize = 1 << 20;
pub const max_timestamp_len: usize = 32;

pub const Request = struct {
    signature: ?[]const u8,
    timestamp: ?[]const u8,
    body: []const u8,
};

pub const Verified = struct {
    timestamp_ms: u64,
    /// Borrowed from the request; valid for the caller's request lifetime.
    body: []const u8,
};

pub const Response = struct {
    status: u16 = 200,
    body: []const u8,
};

pub const pong_body = "{\"type\":1}";
pub const pong_response = Response{ .body = pong_body };

pub const Callback = *const fn (
    context: *anyopaque,
    interaction_type: lifecycle.InteractionType,
    body: []const u8,
) anyerror!Response;

pub const Verifier = struct {
    public_key: Ed25519.PublicKey,
    max_body_bytes: usize = default_max_body_bytes,
    /// `null` means no freshness check, because Discord publishes no window.
    max_timestamp_skew_ms: ?u64 = null,

    pub fn initHex(public_key_hex: []const u8) Error!Verifier {
        if (public_key_hex.len != Ed25519.PublicKey.encoded_length * 2) return error.InvalidPublicKey;
        var key_bytes: [Ed25519.PublicKey.encoded_length]u8 = undefined;
        _ = std.fmt.hexToBytes(&key_bytes, public_key_hex) catch return error.InvalidPublicKey;
        const public_key = Ed25519.PublicKey.fromBytes(key_bytes) catch return error.InvalidPublicKey;
        return .{ .public_key = public_key };
    }

    /// Verifies the exact raw body. JSON parsing happens only after this returns.
    pub fn verify(self: Verifier, allocator: std.mem.Allocator, request: Request, now_ms: u64) !Verified {
        if (request.body.len > self.max_body_bytes) return error.BodyTooLarge;

        const signature_hex = request.signature orelse return error.MissingSignature;
        if (signature_hex.len != Ed25519.Signature.encoded_length * 2) {
            return error.InvalidSignatureEncoding;
        }
        var signature_bytes: [Ed25519.Signature.encoded_length]u8 = undefined;
        _ = std.fmt.hexToBytes(&signature_bytes, signature_hex) catch return error.InvalidSignatureEncoding;

        const timestamp = request.timestamp orelse return error.MissingTimestamp;
        if (timestamp.len == 0 or timestamp.len > max_timestamp_len) return error.InvalidTimestamp;
        for (timestamp) |c| {
            if (!std.ascii.isDigit(c)) return error.InvalidTimestamp;
        }
        const seconds = std.fmt.parseInt(u64, timestamp, 10) catch return error.InvalidTimestamp;
        const timestamp_ms = std.math.mul(u64, seconds, 1_000) catch return error.InvalidTimestamp;

        if (self.max_timestamp_skew_ms) |skew| {
            const delta = if (now_ms >= timestamp_ms) now_ms - timestamp_ms else timestamp_ms - now_ms;
            if (delta > skew) return error.StaleTimestamp;
        }

        const message = try allocator.alloc(u8, timestamp.len + request.body.len);
        defer allocator.free(message);
        @memcpy(message[0..timestamp.len], timestamp);
        @memcpy(message[timestamp.len..], request.body);

        const signature = Ed25519.Signature.fromBytes(signature_bytes);
        signature.verify(message, self.public_key) catch return error.InvalidSignature;

        return .{ .timestamp_ms = timestamp_ms, .body = request.body };
    }
};

/// Classifies an already-verified body. Unknown interaction types are rejected.
pub fn classify(allocator: std.mem.Allocator, body: []const u8) !lifecycle.InteractionType {
    const Payload = struct { type: u8 };
    var parsed = std.json.parseFromSlice(Payload, allocator, body, .{
        .ignore_unknown_fields = true,
    }) catch return error.InvalidJson;
    defer parsed.deinit();
    return switch (parsed.value.type) {
        1 => .ping,
        2 => .application_command,
        3 => .message_component,
        4 => .autocomplete,
        5 => .modal_submit,
        else => error.UnsupportedInteractionType,
    };
}

/// Minimal hosting adapter: verify, classify, answer PING, otherwise delegate.
/// No server or network loop is required.
pub fn dispatch(
    allocator: std.mem.Allocator,
    verifier: Verifier,
    request: Request,
    now_ms: u64,
    context: *anyopaque,
    callback: Callback,
) !Response {
    const verified = try verifier.verify(allocator, request, now_ms);
    const interaction_type = try classify(allocator, verified.body);
    if (interaction_type == .ping) return pong_response;
    return callback(context, interaction_type, verified.body);
}

fn signRequest(
    signature_hex: *[Ed25519.Signature.encoded_length * 2]u8,
    comptime body: []const u8,
    timestamp: []const u8,
    key_pair: Ed25519.KeyPair,
) !Request {
    var message_buffer: [256]u8 = undefined;
    if (timestamp.len + body.len > message_buffer.len) return error.MessageTooLong;
    @memcpy(message_buffer[0..timestamp.len], timestamp);
    @memcpy(message_buffer[timestamp.len .. timestamp.len + body.len], body);
    const signature = try key_pair.sign(message_buffer[0 .. timestamp.len + body.len], null);
    signature_hex.* = std.fmt.bytesToHex(signature.toBytes(), .lower);
    return .{ .signature = signature_hex, .timestamp = timestamp, .body = body };
}

test "valid signature verifies the exact body and classifies" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(7));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try Verifier.initHex(&public_hex);

    const body = "{\"type\":1}";
    const timestamp = "1700000000";
    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, body, timestamp, key_pair);
    const verified = try verifier.verify(std.testing.allocator, request, 1_700_000_000_000);
    try std.testing.expectEqualStrings(body, verified.body);
    try std.testing.expectEqual(@as(u64, 1_700_000_000_000), verified.timestamp_ms);
    try std.testing.expectEqual(lifecycle.InteractionType.ping, try classify(std.testing.allocator, verified.body));
}

test "changed body bytes are rejected" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(9));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try Verifier.initHex(&public_hex);

    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, "{\"type\":2}", "1700000000", key_pair);
    var tampered = request;
    tampered.body = "{\"type\":2} ";
    try std.testing.expectError(
        error.InvalidSignature,
        verifier.verify(std.testing.allocator, tampered, 0),
    );
}

test "missing and malformed headers fail before any callback" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(11));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try Verifier.initHex(&public_hex);
    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, "{\"type\":1}", "1700000000", key_pair);

    var missing_signature = request;
    missing_signature.signature = null;
    try std.testing.expectError(
        error.MissingSignature,
        verifier.verify(std.testing.allocator, missing_signature, 0),
    );

    var short_signature = request;
    short_signature.signature = "abcd";
    try std.testing.expectError(
        error.InvalidSignatureEncoding,
        verifier.verify(std.testing.allocator, short_signature, 0),
    );

    var bad_timestamp = request;
    bad_timestamp.timestamp = "17x";
    try std.testing.expectError(
        error.InvalidTimestamp,
        verifier.verify(std.testing.allocator, bad_timestamp, 0),
    );

    try std.testing.expectError(error.InvalidPublicKey, Verifier.initHex("zz"));
}

test "body bound is enforced before verification" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(13));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    var verifier = try Verifier.initHex(&public_hex);
    verifier.max_body_bytes = 4;

    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, "{\"type\":1}", "1700000000", key_pair);
    try std.testing.expectError(
        error.BodyTooLarge,
        verifier.verify(std.testing.allocator, request, 0),
    );
}

test "optional skew policy rejects stale timestamps" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(17));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    var verifier = try Verifier.initHex(&public_hex);
    verifier.max_timestamp_skew_ms = 1_000;

    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, "{\"type\":1}", "1000", key_pair);
    try std.testing.expectError(
        error.StaleTimestamp,
        verifier.verify(std.testing.allocator, request, 1_002_000),
    );
    _ = try verifier.verify(std.testing.allocator, request, 1_000_500);
}

const TestContext = struct {
    called: usize = 0,
    seen_type: ?lifecycle.InteractionType = null,
};

fn testCallback(context: *anyopaque, interaction_type: lifecycle.InteractionType, body: []const u8) anyerror!Response {
    const state: *TestContext = @ptrCast(@alignCast(context));
    state.called += 1;
    state.seen_type = interaction_type;
    try std.testing.expect(body.len != 0);
    return .{ .body = "{\"type\":4,\"data\":{}}" };
}

test "dispatch answers PING without calling the handler" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(19));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try Verifier.initHex(&public_hex);
    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, "{\"type\":1}", "1700000000", key_pair);

    var state = TestContext{};
    const response = try dispatch(
        std.testing.allocator,
        verifier,
        request,
        0,
        &state,
        testCallback,
    );
    try std.testing.expectEqualStrings(pong_body, response.body);
    try std.testing.expectEqual(@as(usize, 0), state.called);
}

test "dispatch delegates verified non-PING interactions" {
    const key_pair = try Ed25519.KeyPair.generateDeterministic(@splat(23));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try Verifier.initHex(&public_hex);
    var signature_hex: [Ed25519.Signature.encoded_length * 2]u8 = undefined;
    const request = try signRequest(&signature_hex, "{\"type\":2}", "1700000000", key_pair);

    var state = TestContext{};
    const response = try dispatch(
        std.testing.allocator,
        verifier,
        request,
        0,
        &state,
        testCallback,
    );
    try std.testing.expectEqual(@as(usize, 1), state.called);
    try std.testing.expectEqual(lifecycle.InteractionType.application_command, state.seen_type.?);
    try std.testing.expectEqual(@as(u16, 200), response.status);
}
