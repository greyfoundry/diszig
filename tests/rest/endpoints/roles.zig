//! Guild role endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const roles = diszig.rest.endpoints.roles;

test "role paths and member counts" {
    const guild = try diszig.Snowflake.parse("1");
    const role = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1/roles", try roles.rolesPath(&buffer, guild));
    try std.testing.expectEqualStrings("/guilds/1/roles/member-counts", try roles.memberCountsPath(&buffer, guild));
    try std.testing.expectEqualStrings("/guilds/1/roles/2", try roles.rolePath(&buffer, guild, role));
}

test "role routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.POST, roles.create_role.method);
    try std.testing.expectEqual(std.http.Method.PATCH, roles.modify_positions.method);
    try std.testing.expectEqual(std.http.Method.DELETE, roles.delete_role.method);
}
