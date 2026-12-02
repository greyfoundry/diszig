//! Reaction endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const reactions = diszig.rest.endpoints.reactions;

test "reaction paths encode emoji and keep @me literal" {
    const channel = try diszig.Snowflake.parse("1");
    const message = try diszig.Snowflake.parse("2");
    const user = try diszig.Snowflake.parse("3");
    var buffer: [384]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/channels/1/messages/2/reactions",
        try reactions.reactionsPath(&buffer, channel, message),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/messages/2/reactions/wave%3A44/@me",
        try reactions.ownPath(&buffer, channel, message, "wave:44"),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/messages/2/reactions/wave%3A44/3",
        try reactions.userPath(&buffer, channel, message, "wave:44", user),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/messages/2/reactions/wave%3A44?after=3&limit=10&type=0",
        try reactions.usersPath(&buffer, channel, message, "wave:44", .{
            .after = user,
            .limit = 10,
            .type = 0,
        }),
    );
}

test "reaction routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.PUT, reactions.put_own.method);
    try std.testing.expectEqual(std.http.Method.DELETE, reactions.delete_all.method);
    try std.testing.expectEqual(std.http.Method.GET, reactions.get_users.method);
}
