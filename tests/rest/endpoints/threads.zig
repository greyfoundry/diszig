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
    try std.testing.expectEqual(std.http.Method.GET, threads.search.method);
}
