//! Message endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const messages = diszig.rest.endpoints.messages;

test "message and search paths" {
    const channel = try diszig.Snowflake.parse("1");
    const message = try diszig.Snowflake.parse("2");
    const guild = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/channels/1/messages/2", try messages.messagePath(&buffer, channel, message));
    try std.testing.expectEqualStrings(
        "/guilds/3/messages/search?content=a%20b&limit=5",
        try messages.searchPath(&buffer, guild, .{ .content = "a b", .limit = 5 }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/3/messages/search?content=a&author_id=2&has=link&pinned=true",
        try messages.searchPath(&buffer, guild, .{
            .content = "a",
            .author_id = try diszig.Snowflake.parse("2"),
            .has = "link",
            .pinned = true,
        }),
    );
    try std.testing.expectEqual(std.http.Method.POST, messages.create_message.method);
    try std.testing.expectEqual(std.http.Method.PATCH, messages.update_message.method);
    try std.testing.expectEqual(std.http.Method.GET, messages.search_messages.method);
    try std.testing.expectEqual(diszig.rest.routes.Major.guild, messages.search_messages.major);
}
