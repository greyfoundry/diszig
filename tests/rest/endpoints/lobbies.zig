//! Lobby endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const lobbies = diszig.rest.endpoints.lobbies;

test "lobby paths and message query" {
    const lobby = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/lobbies/1", try lobbies.lobbyPath(&buffer, lobby));
    try std.testing.expectEqualStrings("/lobbies/1/members/@me", try lobbies.memberMePath(&buffer, lobby));
    try std.testing.expectEqualStrings("/lobbies/1/members/2", try lobbies.memberPath(&buffer, lobby, user));
    try std.testing.expectEqualStrings(
        "/lobbies/1/messages?limit=10&before=2",
        try lobbies.messagesPath(&buffer, lobby, .{ .limit = 10, .before = user }),
    );
    try std.testing.expectEqual(std.http.Method.POST, lobbies.create_lobby.method);
}

test "lobby routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.DELETE, lobbies.leave_lobby.method);
    try std.testing.expectEqual(std.http.Method.PATCH, lobbies.patch_channel_linking.method);
    try std.testing.expectEqual(std.http.Method.GET, lobbies.get_messages.method);
}

test "lobby membership and message writes" {
    const lobby = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    const message = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/lobbies/1/members/@me/invites",
        try lobbies.memberMeInvitePath(&buffer, lobby),
    );
    try std.testing.expectEqualStrings(
        "/lobbies/1/members/2/invites",
        try lobbies.memberInvitePath(&buffer, lobby, user),
    );
    try std.testing.expectEqualStrings(
        "/lobbies/1/messages/3/moderation-metadata",
        try lobbies.messageModerationPath(&buffer, lobby, message),
    );
    try std.testing.expectEqual(std.http.Method.PUT, lobbies.put_lobby.method);
    try std.testing.expectEqual(std.http.Method.POST, lobbies.bulk_members.method);
}
