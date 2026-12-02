//! Soundboard endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const soundboard = diszig.rest.endpoints.soundboard;

test "soundboard paths" {
    const guild = try diszig.Snowflake.parse("1");
    const sound = try diszig.Snowflake.parse("2");
    const channel = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/guilds/1/soundboard-sounds",
        try soundboard.soundsPath(&buffer, guild),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/soundboard-sounds/2",
        try soundboard.soundPath(&buffer, guild, sound),
    );
    try std.testing.expectEqualStrings(
        "/channels/3/send-soundboard-sound",
        try soundboard.sendPath(&buffer, channel),
    );
}

test "soundboard routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.POST, soundboard.create_sound.method);
    try std.testing.expectEqual(std.http.Method.PATCH, soundboard.patch_sound.method);
    try std.testing.expectEqual(std.http.Method.DELETE, soundboard.delete_sound.method);
}
