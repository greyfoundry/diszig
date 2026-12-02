//! Channel endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const channels = diszig.rest.endpoints.channels;

test "channel, recipient and sub paths" {
    const channel = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/channels/1", try channels.channelPath(&buffer, channel));
    try std.testing.expectEqualStrings("/channels/1/recipients/2", try channels.recipientPath(&buffer, channel, user));
    try std.testing.expectEqualStrings("/channels/1/typing", try channels.subPath(&buffer, channel, "typing"));
    try std.testing.expectEqualStrings("/channels/1/voice-status", try channels.subPath(&buffer, channel, "voice-status"));
}

test "channel routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.GET, channels.get_channel.method);
    try std.testing.expectEqual(std.http.Method.PATCH, channels.patch_channel.method);
    try std.testing.expectEqual(std.http.Method.PUT, channels.add_recipient.method);
    try std.testing.expectEqual(std.http.Method.POST, channels.trigger_typing.method);
}
