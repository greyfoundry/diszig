//! Monetization wire models used by the entitlement/subscription events.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const monetization = @import("../models/monetization.zig");

pub const EntitlementType = json.InboundEnum(monetization.EntitlementTypes);
pub const SubscriptionStatus = json.InboundEnum(monetization.SubscriptionResponseStatusType);

pub const Entitlement = struct {
    id: Snowflake,
    sku_id: Snowflake,
    application_id: Snowflake,
    user_id: ?Snowflake = null,
    guild_id: ?Snowflake = null,
    type: EntitlementType,
    deleted: bool,
    starts_at: ?[]const u8 = null,
    ends_at: ?[]const u8 = null,
    consumed: ?bool = null,
};

pub const Subscription = struct {
    id: Snowflake,
    user_id: Snowflake,
    sku_ids: []Snowflake,
    entitlement_ids: []Snowflake,
    renewal_sku_ids: ?[]Snowflake = null,
    current_period_start: []const u8,
    current_period_end: []const u8,
    status: SubscriptionStatus,
    canceled_at: ?[]const u8 = null,
    country: ?[]const u8 = null,
};

test "entitlement and subscription parse" {
    var entitlement = try std.json.parseFromSlice(Entitlement, std.testing.allocator,
        \\{"id":"1","sku_id":"2","application_id":"3","user_id":"4","type":8,"deleted":false,"starts_at":null,"ends_at":null,"consumed":true}
    , .{ .ignore_unknown_fields = true });
    defer entitlement.deinit();
    try std.testing.expectEqual(monetization.EntitlementTypes.application_subscription, entitlement.value.type.known().?);

    var subscription = try std.json.parseFromSlice(Subscription, std.testing.allocator,
        \\{"id":"1","user_id":"2","sku_ids":["3"],"entitlement_ids":["4"],"renewal_sku_ids":null,"current_period_start":"2026-01-01T00:00:00+00:00","current_period_end":"2026-02-01T00:00:00+00:00","status":0,"canceled_at":null}
    , .{ .ignore_unknown_fields = true });
    defer subscription.deinit();
    try std.testing.expectEqual(monetization.SubscriptionResponseStatusType.active, subscription.value.status.known().?);
    try std.testing.expectEqual(@as(usize, 1), subscription.value.sku_ids.len);
}
