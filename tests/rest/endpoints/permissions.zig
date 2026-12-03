//! Permission endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const permissions = diszig.rest.endpoints.permissions;

test "overwrite and computed permission paths" {
    const scope = try diszig.Snowflake.parse("1");
    const target = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/channels/1/permissions/2",
        try permissions.overwritePath(&buffer, scope, target),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/permissions/member/2",
        try permissions.channelPermissionPath(&buffer, scope, .member, target, .{}),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/permissions/member/2?implicit=false",
        try permissions.channelPermissionPath(&buffer, scope, .member, target, .{ .implicit = false }),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/permissions/role/2",
        try permissions.channelPermissionPath(&buffer, scope, .role, target, .{}),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/permissions/role/2?implicit=true",
        try permissions.channelPermissionPath(&buffer, scope, .role, target, .{ .implicit = true }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/permissions/member/2",
        try permissions.guildPermissionPath(&buffer, scope, .member, target),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/permissions/role/2",
        try permissions.guildPermissionPath(&buffer, scope, .role, target),
    );
}

test "permission routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.PUT, permissions.put_overwrite.method);
    try std.testing.expectEqual(std.http.Method.DELETE, permissions.delete_overwrite.method);
    try std.testing.expectEqual(std.http.Method.GET, permissions.get_guild_member.method);
}
