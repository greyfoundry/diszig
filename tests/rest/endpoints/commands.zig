//! Application command endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const commands = diszig.rest.endpoints.commands;

test "command paths global and guild" {
    const app = try diszig.Snowflake.parse("1");
    const guild = try diszig.Snowflake.parse("2");
    const command = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/applications/1/commands",
        try commands.globalPath(&buffer, app, .{}),
    );
    try std.testing.expectEqualStrings(
        "/applications/1/commands?with_localizations=true",
        try commands.globalPath(&buffer, app, .{ .with_localizations = true }),
    );
    try std.testing.expectEqualStrings(
        "/applications/1/commands?with_localizations=false",
        try commands.globalPath(&buffer, app, .{ .with_localizations = false }),
    );
    try std.testing.expectEqualStrings("/applications/1/commands/3", try commands.globalItemPath(&buffer, app, command));
    try std.testing.expectEqualStrings(
        "/applications/1/guilds/2/commands",
        try commands.guildPath(&buffer, app, guild, .{}),
    );
    try std.testing.expectEqualStrings(
        "/applications/1/guilds/2/commands?with_localizations=true",
        try commands.guildPath(&buffer, app, guild, .{ .with_localizations = true }),
    );
    try std.testing.expectEqualStrings(
        "/applications/1/guilds/2/commands/3/permissions",
        try commands.guildCommandPermissionsPath(&buffer, app, guild, command),
    );
    try std.testing.expectEqual(std.http.Method.DELETE, commands.delete_global.method);
}

test "command registration routes and methods" {
    try std.testing.expectEqual(std.http.Method.POST, commands.create_global.method);
    try std.testing.expectEqual(std.http.Method.POST, commands.create_guild.method);
    try std.testing.expectEqual(std.http.Method.PATCH, commands.update_global.method);
    try std.testing.expectEqual(std.http.Method.PUT, commands.bulk_overwrite_global.method);
    try std.testing.expectEqual(std.http.Method.PUT, commands.put_guild_permissions.method);
}
