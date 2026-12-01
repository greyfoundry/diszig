//! Poll endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const polls = diszig.rest.endpoints.polls;

test "poll answer and expire paths" {
    const channel = try diszig.Snowflake.parse("1");
    const message = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/channels/1/polls/2/answers/3?limit=10",
        try polls.answerPath(&buffer, channel, message, 3, .{ .limit = 10 }),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/polls/2/expire",
        try polls.expirePath(&buffer, channel, message),
    );
    try std.testing.expectEqual(std.http.Method.POST, polls.expire_poll.method);
}
