//! Thread endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const threads = diszig.rest.endpoints.threads;

test "thread member paths" {
    const channel = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/channels/1/thread-members?with_member=true&limit=10&after=2",
        try threads.membersPath(&buffer, channel, .{ .with_member = true, .limit = 10, .after = user }),
    );
    try std.testing.expectEqualStrings("/channels/1/thread-members/2", try threads.memberPath(&buffer, channel, user));
    try std.testing.expectEqualStrings(
        "/channels/1/thread-members/2?with_member=true",
        try threads.memberQueryPath(&buffer, channel, user, .{ .with_member = true }),
    );
    try std.testing.expectEqualStrings("/channels/1/thread-members/@me", try threads.memberMePath(&buffer, channel));
}

test "archived and search thread paths" {
    const channel = try diszig.Snowflake.parse("1");
    var buffer: [320]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/channels/1/threads/archived/public?limit=10",
        try threads.archivedPath(&buffer, channel, false, .{ .limit = 10 }),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/users/@me/threads/archived/private?before=2026-01-01T00%3A00%3A00Z",
        try threads.myArchivedPath(&buffer, channel, .{ .before = "2026-01-01T00:00:00Z" }),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/threads/search?name=a%20b&limit=5&offset=10",
        try threads.searchPath(&buffer, channel, .{ .name = "a b", .limit = 5, .offset = 10 }),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/threads/search?tag=foo&tag_setting=match_some",
        try threads.searchPath(&buffer, channel, .{ .tag = "foo", .tag_setting = .match_some }),
    );
    try std.testing.expectEqual(std.http.Method.GET, threads.search.method);
}

test "thread creation and membership paths" {
    const guild = try diszig.Snowflake.parse("1");
    const channel = try diszig.Snowflake.parse("2");
    const message = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1/threads/active", try threads.guildActivePath(&buffer, guild));
    try std.testing.expectEqualStrings(
        "/channels/2/messages/3/threads",
        try threads.messageThreadsPath(&buffer, channel, message),
    );
    try std.testing.expectEqualStrings("/channels/2/threads", try threads.channelThreadsPath(&buffer, channel));
    try std.testing.expectEqual(std.http.Method.POST, threads.start_thread.method);
    try std.testing.expectEqual(std.http.Method.PUT, threads.add_thread_member.method);
}
