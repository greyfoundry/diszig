//! Member endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const members = diszig.rest.endpoints.members;

test "member and member-role paths" {
    const guild = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    const role = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings("/guilds/1/members/2", try members.memberPath(&buffer, guild, user));
    try std.testing.expectEqualStrings(
        "/guilds/1/members/2/roles/3",
        try members.memberRolePath(&buffer, guild, user, role),
    );
    try std.testing.expectEqual(std.http.Method.PUT, members.add_role.method);
}
