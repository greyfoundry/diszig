//! Voice-state endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const voice = diszig.rest.endpoints.voice;

test "voice state and region paths" {
    const guild = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    var buffer: [128]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1/voice-states/@me", try voice.ownStatePath(&buffer, guild));
    try std.testing.expectEqualStrings("/guilds/1/voice-states/2", try voice.userStatePath(&buffer, guild, user));
    try std.testing.expectEqualStrings("/voice/regions", try voice.regionsPath(&buffer));
}

test "voice routes use documented methods and auth" {
    try std.testing.expectEqual(std.http.Method.PATCH, voice.update_own_state.method);
    try std.testing.expectEqual(std.http.Method.GET, voice.get_regions.method);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.none, voice.get_regions.auth);
}
