//! Subscription endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const subs = diszig.rest.endpoints.subscriptions;

test "subscription paths and query" {
    const sku = try diszig.Snowflake.parse("1");
    const sub = try diszig.Snowflake.parse("2");
    const user = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/skus/1/subscriptions?limit=5&user_id=3",
        try subs.subscriptionsPath(&buffer, sku, .{ .limit = 5, .user_id = user }),
    );
    try std.testing.expectEqualStrings("/skus/1/subscriptions/2", try subs.subscriptionPath(&buffer, sku, sub, .{}));
    try std.testing.expectEqualStrings(
        "/skus/1/subscriptions/2?user_id=3",
        try subs.subscriptionPath(&buffer, sku, sub, .{ .user_id = user }),
    );
}
