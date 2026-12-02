//! Guild read endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const guilds = diszig.rest.endpoints.guilds;

test "guild, sub-resource and integration paths" {
    const guild = try diszig.Snowflake.parse("1");
    const integration = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1", try guilds.guildPath(&buffer, guild));
    try std.testing.expectEqualStrings("/guilds/1/channels", try guilds.guildSubPath(&buffer, guild, "channels"));
    try std.testing.expectEqualStrings(
        "/guilds/1/integrations/2",
        try guilds.integrationPath(&buffer, guild, integration),
    );
}

test "prune query is documented" {
    const guild = try diszig.Snowflake.parse("1");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/guilds/1/prune?days=7&include_roles=2%2C3&compute_prune_count=true",
        try guilds.prunePath(&buffer, guild, .{
            .days = 7,
            .include_roles = "2,3",
            .compute_prune_count = true,
        }),
    );
    try std.testing.expectEqual(std.http.Method.DELETE, guilds.delete_integration.method);
}
