//! Guild ban endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const bans = diszig.rest.endpoints.bans;

test "ban paths and list query" {
    const guild = try diszig.Snowflake.parse("1");
    const user = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1/bans/2", try bans.banPath(&buffer, guild, user));
    try std.testing.expectEqualStrings(
        "/guilds/1/bans?limit=10&after=2",
        try bans.bansPath(&buffer, guild, .{ .limit = 10, .after = user }),
    );
    try std.testing.expectEqualStrings("/guilds/1/bulk-ban", try bans.bulkBanPath(&buffer, guild));
}

test "ban routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.PUT, bans.create_ban.method);
    try std.testing.expectEqual(std.http.Method.DELETE, bans.delete_ban.method);
    try std.testing.expectEqual(std.http.Method.POST, bans.bulk_ban.method);
    try std.testing.expectEqualStrings("/guilds/{}/bulk-ban", bans.bulk_ban.template);
}
