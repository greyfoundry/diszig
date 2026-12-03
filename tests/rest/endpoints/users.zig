//! User endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const users = diszig.rest.endpoints.users;

test "user paths keep @me literal" {
    const guild = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/users/2", try users.userPath(&buffer, user));
    try std.testing.expectEqualStrings("/users/@me/guilds/1", try users.leaveGuildPath(&buffer, guild));
    try std.testing.expectEqualStrings("/users/@me/guilds/1/member", try users.currentMemberPath(&buffer, guild));
    try std.testing.expectEqualStrings(
        "/users/@me/guilds?after=2&limit=5&shard=1&with_counts=true",
        try users.currentGuildsPath(&buffer, .{ .limit = 5, .after = user, .shard = 1, .with_counts = true }),
    );
}

test "user routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.GET, users.get_current.method);
    try std.testing.expectEqual(std.http.Method.PATCH, users.update_current.method);
    try std.testing.expectEqual(std.http.Method.POST, users.create_dm.method);
    try std.testing.expectEqual(std.http.Method.DELETE, users.leave_guild.method);
}
