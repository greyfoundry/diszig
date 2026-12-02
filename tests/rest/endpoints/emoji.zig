//! Emoji endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const emoji = diszig.rest.endpoints.emoji;

test "emoji create paths" {
    const id = try diszig.Snowflake.parse("5");
    var buffer: [128]u8 = undefined;
    try std.testing.expectEqualStrings("/applications/5/emojis", try emoji.applicationEmojiPath(&buffer, id));
    try std.testing.expectEqualStrings("/guilds/5/emojis", try emoji.guildEmojiPath(&buffer, id));
    try std.testing.expectEqual(std.http.Method.POST, emoji.create_guild_emoji.method);
}

test "emoji item paths and methods" {
    const parent = try diszig.Snowflake.parse("5");
    const item = try diszig.Snowflake.parse("6");
    var buffer: [128]u8 = undefined;
    try std.testing.expectEqualStrings("/applications/5/emojis/6", try emoji.applicationEmojiItemPath(&buffer, parent, item));
    try std.testing.expectEqualStrings("/guilds/5/emojis/6", try emoji.guildEmojiItemPath(&buffer, parent, item));
    try std.testing.expectEqual(std.http.Method.PATCH, emoji.update_guild_emoji.method);
    try std.testing.expectEqual(std.http.Method.DELETE, emoji.delete_application_emoji.method);
}
