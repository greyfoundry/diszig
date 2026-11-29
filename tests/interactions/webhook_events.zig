//! Application webhook event contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.interactions.webhook_events;

test "webhook envelope exposes event kind and gate" {
    const body = "{\"version\":1,\"application_id\":\"42\",\"type\":1,\"event\":{\"type\":\"ENTITLEMENT_CREATE\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"data\":{\"id\":\"1\"}}}";
    var parsed = try events.parse(std.testing.allocator, body);
    defer parsed.deinit();

    try std.testing.expectEqual(events.WebhookType.event, parsed.envelope.webhook_type);
    try std.testing.expectEqual(events.EventKind.entitlement_create, parsed.envelope.event.?.kind.?);
    try std.testing.expectEqual(events.EventGate.available, parsed.gate());
}

test "unknown and unavailable events are explicit" {
    const unknown_body = "{\"version\":1,\"application_id\":\"1\",\"type\":1,\"event\":{\"type\":\"UNKNOWN\",\"timestamp\":\"2026-01-01T00:00:00Z\"}}";
    var unknown = try events.parse(std.testing.allocator, unknown_body);
    defer unknown.deinit();
    try std.testing.expectEqual(@as(?events.EventKind, null), unknown.envelope.event.?.kind);
    try std.testing.expectEqual(events.EventGate.unknown, unknown.gate());

    try std.testing.expectEqual(events.EventGate.unavailable, events.EventGate.forKind(.quest_user_enrollment));
    try std.testing.expectEqual(events.EventGate.product_gated, events.EventGate.forKind(.game_direct_message_create));
}

test "deduper and delivery keys distinguish retries" {
    var slots: [4]u64 = undefined;
    var deduper = try events.Deduper.init(&slots);
    const id = try diszig.Snowflake.parse("42");
    const key = events.deliveryKey(id, "{\"version\":1}");

    try std.testing.expect(deduper.admit(key));
    try std.testing.expect(!deduper.admit(key));
    try std.testing.expect(key != events.deliveryKey(id, "{\"version\":2}"));
}
