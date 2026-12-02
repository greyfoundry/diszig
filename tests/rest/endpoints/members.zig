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

test "member list, search and @me paths" {
    const guild = try diszig.Snowflake.parse("1");
    const after = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/guilds/1/members?limit=10&after=2",
        try members.membersListPath(&buffer, guild, .{ .limit = 10, .after = after }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/members/search?query=a%20b&limit=5",
        try members.membersSearchPath(&buffer, guild, .{ .query = "a b", .limit = 5 }),
    );
    try std.testing.expectEqualStrings("/guilds/1/members/@me", try members.memberMePath(&buffer, guild));
    try std.testing.expectEqualStrings("/guilds/1/members/@me/nick", try members.memberMeNickPath(&buffer, guild));
    try std.testing.expectEqual(std.http.Method.DELETE, members.delete_role.method);
}
