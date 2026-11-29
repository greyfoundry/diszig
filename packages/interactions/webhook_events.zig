//! Signed application webhook events.
//!
//! These are Discord-to-app events, separate from incoming webhook execution and
//! from interaction callbacks. The same Ed25519 verification used for
//! interactions runs before parsing; this module only acknowledges transport and
//! exposes a parsed event for the caller's own bounded queue.

const std = @import("std");
const protocol = @import("protocol");
const http = @import("http.zig");

const Snowflake = protocol.Snowflake;
const Timestamp = protocol.Timestamp;

pub const Error = error{
    InvalidJson,
    InvalidEnvelope,
    UnsupportedVersion,
    UnsupportedWebhookType,
    UnsupportedEventType,
    EmptyCache,
};

pub const WebhookType = enum(u8) { ping = 0, event = 1 };

pub const EventKind = enum {
    application_authorized,
    application_deauthorized,
    entitlement_create,
    entitlement_update,
    entitlement_delete,
    quest_user_enrollment,
    lobby_message_create,
    lobby_message_update,
    lobby_message_delete,
    game_direct_message_create,
    game_direct_message_update,
    game_direct_message_delete,

    pub fn tag(self: EventKind) []const u8 {
        return switch (self) {
            .application_authorized => "APPLICATION_AUTHORIZED",
            .application_deauthorized => "APPLICATION_DEAUTHORIZED",
            .entitlement_create => "ENTITLEMENT_CREATE",
            .entitlement_update => "ENTITLEMENT_UPDATE",
            .entitlement_delete => "ENTITLEMENT_DELETE",
            .quest_user_enrollment => "QUEST_USER_ENROLLMENT",
            .lobby_message_create => "LOBBY_MESSAGE_CREATE",
            .lobby_message_update => "LOBBY_MESSAGE_UPDATE",
            .lobby_message_delete => "LOBBY_MESSAGE_DELETE",
            .game_direct_message_create => "GAME_DIRECT_MESSAGE_CREATE",
            .game_direct_message_update => "GAME_DIRECT_MESSAGE_UPDATE",
            .game_direct_message_delete => "GAME_DIRECT_MESSAGE_DELETE",
        };
    }

    pub fn parse(text: []const u8) ?EventKind {
        inline for (@typeInfo(EventKind).@"enum".field_names) |name| {
            const value: EventKind = @field(EventKind, name);
            if (std.mem.eql(u8, value.tag(), text)) return value;
        }
        return null;
    }
};

/// Product availability is not the same as delivery eligibility.
pub const EventGate = enum {
    available,
    /// Documented but currently unavailable upstream.
    unavailable,
    /// Requires the Discord Social SDK product.
    product_gated,
    /// Unknown event strings are preserved and acknowledged as raw.
    unknown,

    pub fn forKind(kind: ?EventKind) EventGate {
        const value = kind orelse return .unknown;
        return switch (value) {
            .quest_user_enrollment => .unavailable,
            .lobby_message_create,
            .lobby_message_update,
            .lobby_message_delete,
            .game_direct_message_create,
            .game_direct_message_update,
            .game_direct_message_delete,
            => .product_gated,
            else => .available,
        };
    }
};

pub const Event = struct {
    kind: ?EventKind,
    /// Exact type string, retained when the kind is unknown.
    type_raw: []const u8,
    timestamp: Timestamp,
    data: ?std.json.Value,
};

pub const Envelope = struct {
    version: u8,
    application_id: Snowflake,
    webhook_type: WebhookType,
    event: ?Event,
};

pub const Parsed = struct {
    arena: std.heap.ArenaAllocator,
    envelope: Envelope,
    raw_body: []const u8,

    pub fn deinit(self: *Parsed) void {
        self.arena.deinit();
    }

    pub fn gate(self: Parsed) EventGate {
        return switch (self.envelope.webhook_type) {
            .ping => .available,
            .event => EventGate.forKind(self.envelope.event.?.kind),
        };
    }
};

/// Parses an already-verified body. Slices inside `Envelope` live in the arena.
pub fn parse(allocator: std.mem.Allocator, body: []const u8) !Parsed {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();

    const value = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), body, .{}) catch {
        return error.InvalidJson;
    };
    const object = switch (value) {
        .object => |object| object,
        else => return error.InvalidEnvelope,
    };

    const version_value = object.get("version") orelse return error.InvalidEnvelope;
    const version: u8 = switch (version_value) {
        .integer => |inner| if (inner == 1) 1 else return error.UnsupportedVersion,
        else => return error.InvalidEnvelope,
    };

    const application_value = object.get("application_id") orelse return error.InvalidEnvelope;
    const application_id = switch (application_value) {
        .string => |text| Snowflake.parse(text) catch return error.InvalidEnvelope,
        else => return error.InvalidEnvelope,
    };

    const type_value = object.get("type") orelse return error.InvalidEnvelope;
    const webhook_type: WebhookType = switch (type_value) {
        .integer => |inner| switch (inner) {
            0 => .ping,
            1 => .event,
            else => return error.UnsupportedWebhookType,
        },
        else => return error.InvalidEnvelope,
    };

    if (webhook_type == .ping) {
        if (object.get("event") != null) return error.InvalidEnvelope;
        return .{
            .arena = arena,
            .envelope = .{
                .version = version,
                .application_id = application_id,
                .webhook_type = .ping,
                .event = null,
            },
            .raw_body = body,
        };
    }

    const event_value = object.get("event") orelse return error.InvalidEnvelope;
    const event_object = switch (event_value) {
        .object => |inner| inner,
        else => return error.InvalidEnvelope,
    };
    const event_type_value = event_object.get("type") orelse return error.InvalidEnvelope;
    const type_raw = switch (event_type_value) {
        .string => |text| text,
        else => return error.InvalidEnvelope,
    };
    const timestamp_value = event_object.get("timestamp") orelse return error.InvalidEnvelope;
    const timestamp_text = switch (timestamp_value) {
        .string => |text| text,
        else => return error.InvalidEnvelope,
    };
    const timestamp = Timestamp.parse(timestamp_text) catch return error.InvalidEnvelope;

    return .{
        .arena = arena,
        .envelope = .{
            .version = version,
            .application_id = application_id,
            .webhook_type = .event,
            .event = .{
                .kind = EventKind.parse(type_raw),
                .type_raw = type_raw,
                .timestamp = timestamp,
                .data = event_object.get("data"),
            },
        },
        .raw_body = body,
    };
}

pub const receipt_body = "";

pub const Accepted = struct {
    status: u16 = 204,
    body: []const u8 = receipt_body,
    parsed: Parsed,
    gate: EventGate,
};

/// Verifies, parses and builds the 204 acknowledgement. No handler runs here, so
/// user code cannot delay the acknowledgement; queue the `Accepted` result.
pub fn accept(
    allocator: std.mem.Allocator,
    verifier: http.Verifier,
    request: http.Request,
    now_ms: u64,
) !Accepted {
    const verified = try verifier.verify(allocator, request, now_ms);
    var parsed = try parse(allocator, verified.body);
    errdefer parsed.deinit();
    return .{ .parsed = parsed, .gate = parsed.gate() };
}

/// Bounded duplicate detector for retried deliveries. Keys are compared as
/// 64-bit fingerprints, so collisions are possible but bounded by the caller's
/// cache size. Record after successfully queueing an event.
pub const Deduper = struct {
    slots: []u64,
    next: usize = 0,

    pub fn init(slots: []u64) Error!Deduper {
        if (slots.len == 0) return error.EmptyCache;
        @memset(slots, 0);
        return .{ .slots = slots };
    }

    /// Returns false when the key is already present. New keys are recorded and
    /// overwrite the oldest slot when the cache is full.
    pub fn admit(self: *Deduper, key: u64) bool {
        const normalized = if (key == 0) 1 else key;
        for (self.slots) |slot| {
            if (slot == normalized) return false;
        }
        self.slots[self.next] = normalized;
        self.next = (self.next + 1) % self.slots.len;
        return true;
    }

    pub fn reset(self: *Deduper) void {
        @memset(self.slots, 0);
        self.next = 0;
    }
};

/// Stable fingerprint of an application id plus the exact raw body. Retries of
/// the same delivery produce the same key.
pub fn deliveryKey(application_id: Snowflake, body: []const u8) u64 {
    var hash: u64 = 0xcbf29ce484222325;
    var id_buffer: [20]u8 = undefined;
    const id_text = std.fmt.bufPrint(&id_buffer, "{d}", .{application_id.toU64()}) catch "";
    for (id_text) |byte| {
        hash ^= byte;
        hash *%= 0x100000001b3;
    }
    for (body) |byte| {
        hash ^= byte;
        hash *%= 0x100000001b3;
    }
    return hash;
}

fn signedRequest(
    signature_hex: *[128]u8,
    body: []const u8,
    timestamp: []const u8,
    key_pair: std.crypto.sign.Ed25519.KeyPair,
) !http.Request {
    var message: [2048]u8 = undefined;
    if (timestamp.len + body.len > message.len) return error.MessageTooLong;
    @memcpy(message[0..timestamp.len], timestamp);
    @memcpy(message[timestamp.len .. timestamp.len + body.len], body);
    const signature = try key_pair.sign(message[0 .. timestamp.len + body.len], null);
    signature_hex.* = std.fmt.bytesToHex(signature.toBytes(), .lower);
    return .{ .signature = signature_hex, .timestamp = timestamp, .body = body };
}

test "PING and event envelopes parse with gates" {
    const ping_body = "{\"version\":1,\"application_id\":\"1\",\"type\":0}";
    var ping = try parse(std.testing.allocator, ping_body);
    defer ping.deinit();
    try std.testing.expectEqual(WebhookType.ping, ping.envelope.webhook_type);
    try std.testing.expectEqual(EventGate.available, ping.gate());

    const quest_body = "{\"version\":1,\"application_id\":\"1\",\"type\":1,\"event\":{\"type\":\"QUEST_USER_ENROLLMENT\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"data\":{}}}";
    var quest = try parse(std.testing.allocator, quest_body);
    defer quest.deinit();
    try std.testing.expectEqual(EventKind.quest_user_enrollment, quest.envelope.event.?.kind.?);
    try std.testing.expectEqual(EventGate.unavailable, quest.gate());

    const social_body = "{\"version\":1,\"application_id\":\"1\",\"type\":1,\"event\":{\"type\":\"LOBBY_MESSAGE_CREATE\",\"timestamp\":\"2026-01-01T00:00:00Z\"}}";
    var social = try parse(std.testing.allocator, social_body);
    defer social.deinit();
    try std.testing.expectEqual(EventGate.product_gated, social.gate());
}

test "unknown event types are retained as raw and gated" {
    const body = "{\"version\":1,\"application_id\":\"1\",\"type\":1,\"event\":{\"type\":\"FUTURE_EVENT\",\"timestamp\":\"2026-01-01T00:00:00Z\"}}";
    var parsed = try parse(std.testing.allocator, body);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?EventKind, null), parsed.envelope.event.?.kind);
    try std.testing.expectEqualStrings("FUTURE_EVENT", parsed.envelope.event.?.type_raw);
    try std.testing.expectEqual(EventGate.unknown, parsed.gate());
}

test "unsupported versions and malformed envelopes fail explicitly" {
    try std.testing.expectError(
        error.UnsupportedVersion,
        parse(std.testing.allocator, "{\"version\":2,\"application_id\":\"1\",\"type\":0}"),
    );
    try std.testing.expectError(
        error.UnsupportedWebhookType,
        parse(std.testing.allocator, "{\"version\":1,\"application_id\":\"1\",\"type\":9}"),
    );
    try std.testing.expectError(
        error.InvalidEnvelope,
        parse(std.testing.allocator, "{\"version\":1,\"application_id\":\"1\",\"type\":0,\"event\":{}}"),
    );
    try std.testing.expectError(
        error.InvalidJson,
        parse(std.testing.allocator, "{"),
    );
}

test "accept verifies before parsing and returns 204" {
    const key_pair = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(43));
    const public_hex = std.fmt.bytesToHex(key_pair.public_key.toBytes(), .lower);
    const verifier = try http.Verifier.initHex(&public_hex);

    const body = "{\"version\":1,\"application_id\":\"1\",\"type\":0}";
    var signature: [128]u8 = undefined;
    const request = try signedRequest(&signature, body, "1700000000", key_pair);

    var accepted = try accept(std.testing.allocator, verifier, request, 0);
    defer accepted.parsed.deinit();
    try std.testing.expectEqual(@as(u16, 204), accepted.status);
    try std.testing.expectEqualStrings("", accepted.body);

    var tampered = request;
    tampered.body = "{\"version\":1,\"application_id\":\"2\",\"type\":0}";
    try std.testing.expectError(
        error.InvalidSignature,
        accept(std.testing.allocator, verifier, tampered, 0),
    );
}

test "deduper rejects retries and is bounded" {
    var slots: [2]u64 = undefined;
    var deduper = try Deduper.init(&slots);
    try std.testing.expect(deduper.admit(10));
    try std.testing.expect(!deduper.admit(10));
    try std.testing.expect(deduper.admit(20));
    try std.testing.expect(deduper.admit(30));
    try std.testing.expect(deduper.admit(10));

    try std.testing.expectError(error.EmptyCache, Deduper.init(&.{}));

    const id = try Snowflake.parse("1");
    try std.testing.expectEqual(deliveryKey(id, "body"), deliveryKey(id, "body"));
    try std.testing.expect(deliveryKey(id, "body") != deliveryKey(id, "other"));
}
