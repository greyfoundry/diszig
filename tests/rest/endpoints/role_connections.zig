//! Role-connection endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const role_connections = diszig.rest.endpoints.role_connections;

test "role-connection paths" {
    const app = try diszig.Snowflake.parse("1");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/applications/1/role-connections/metadata",
        try role_connections.metadataPath(&buffer, app),
    );
    try std.testing.expectEqualStrings(
        "/users/@me/applications/1/role-connection",
        try role_connections.userConnectionPath(&buffer, app),
    );
}

test "role-connection auth domains and methods" {
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.bearer, role_connections.put_user_connection.auth);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.bot, role_connections.put_metadata.auth);
    try std.testing.expectEqual(std.http.Method.DELETE, role_connections.delete_user_connection.method);
}
