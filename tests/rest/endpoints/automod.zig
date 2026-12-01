//! Auto-moderation endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const automod = diszig.rest.endpoints.automod;

test "automod rule paths and methods" {
    const guild = try diszig.Snowflake.parse("1");
    const rule = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/guilds/1/auto-moderation/rules",
        try automod.rulesPath(&buffer, guild),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/auto-moderation/rules/2",
        try automod.rulePath(&buffer, guild, rule),
    );
    try std.testing.expectEqual(std.http.Method.POST, automod.create_rule.method);
    try std.testing.expectEqual(std.http.Method.DELETE, automod.delete_rule.method);
}
