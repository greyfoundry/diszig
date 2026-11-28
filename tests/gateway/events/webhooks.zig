//! Webhook Gateway event batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "webhooks update decodes through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const event = try events.decode(
        arena.allocator(),
        "WEBHOOKS_UPDATE",
        1,
        "{\"op\":0,\"t\":\"WEBHOOKS_UPDATE\",\"s\":1,\"d\":{\"guild_id\":\"1\",\"channel_id\":\"2\"}}",
        512,
    );
    try std.testing.expect(event == .webhooks_update);
    try std.testing.expectEqual(@as(u64, 2), event.webhooks_update.channel_id.toU64());
}

test "unknown webhook-like names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "WEBHOOKS_FUTURE",
        2,
        "{\"op\":0,\"t\":\"WEBHOOKS_FUTURE\",\"s\":2,\"d\":{}}",
        256,
    );
    try std.testing.expect(event == .raw);
}
