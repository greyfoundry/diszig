//! Monetization Gateway batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "monetization events decode through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const entitlement = try events.decode(
        arena.allocator(),
        "ENTITLEMENT_CREATE",
        1,
        "{\"op\":0,\"t\":\"ENTITLEMENT_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"sku_id\":\"2\",\"application_id\":\"3\",\"type\":8,\"deleted\":false,\"starts_at\":null,\"ends_at\":null}}",
        1024,
    );
    try std.testing.expect(entitlement == .entitlement_create);
    try std.testing.expectEqual(@as(u64, 2), entitlement.entitlement_create.sku_id.toU64());

    const subscription = try events.decode(
        arena.allocator(),
        "SUBSCRIPTION_DELETE",
        2,
        "{\"op\":0,\"t\":\"SUBSCRIPTION_DELETE\",\"s\":2,\"d\":{\"id\":\"1\",\"user_id\":\"2\",\"sku_ids\":[],\"entitlement_ids\":[],\"current_period_start\":\"a\",\"current_period_end\":\"b\",\"status\":0,\"canceled_at\":null}}",
        1024,
    );
    try std.testing.expect(subscription == .subscription_delete);
}

test "unknown monetization-like names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "ENTITLEMENT_FUTURE",
        3,
        "{\"op\":0,\"t\":\"ENTITLEMENT_FUTURE\",\"s\":3,\"d\":{}}",
        256,
    );
    try std.testing.expect(event == .raw);
}
