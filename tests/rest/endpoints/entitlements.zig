//! Entitlement endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const entitlements = diszig.rest.endpoints.entitlements;

test "entitlement paths and filters" {
    const app = try diszig.Snowflake.parse("1");
    const entitlement = try diszig.Snowflake.parse("2");
    const user = try diszig.Snowflake.parse("4");
    var buffer: [320]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/applications/1/entitlements?sku_ids=2%2C3&exclude_ended=true&exclude_deleted=true&only_active=true&limit=5&user_id=4",
        try entitlements.entitlementsPath(&buffer, app, .{
            .sku_ids = "2,3",
            .exclude_ended = true,
            .exclude_deleted = true,
            .only_active = true,
            .limit = 5,
            .user_id = user,
        }),
    );
    try std.testing.expectEqualStrings(
        "/applications/1/entitlements/2/consume",
        try entitlements.consumePath(&buffer, app, entitlement),
    );
    try std.testing.expectEqualStrings(
        "/users/@me/applications/1/entitlements?limit=5&exclude_consumed=true",
        try entitlements.userEntitlementsPath(&buffer, app, .{ .limit = 5, .exclude_consumed = true }),
    );
}

test "entitlement routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.POST, entitlements.create_entitlement.method);
    try std.testing.expectEqual(std.http.Method.DELETE, entitlements.delete_entitlement.method);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.bearer, entitlements.list_user_entitlements.auth);
}
