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

test "guild widget, welcome and request paths" {
    const guild = try diszig.Snowflake.parse("1");
    const after = try diszig.Snowflake.parse("2");
    const before = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1", try guilds.guildQueryPath(&buffer, guild, .{}));
    try std.testing.expectEqualStrings(
        "/guilds/1?with_counts=true",
        try guilds.guildQueryPath(&buffer, guild, .{ .with_counts = true }),
    );
    try std.testing.expectEqualStrings("/guilds/1/regions", try guilds.guildSubPath(&buffer, guild, "regions"));
    try std.testing.expectEqualStrings(
        "/guilds/1/welcome-screen",
        try guilds.guildSubPath(&buffer, guild, "welcome-screen"),
    );
    try std.testing.expectEqualStrings("/guilds/1/widget.json", try guilds.guildSubPath(&buffer, guild, "widget.json"));
    try std.testing.expectEqualStrings(
        "/guilds/1/widget.png?style=banner2",
        try guilds.widgetPngPath(&buffer, guild, .{ .style = .banner2 }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/requests?status=PENDING&limit=5&before=3&after=2",
        try guilds.requestsPath(&buffer, guild, .{ .status = "PENDING", .limit = 5, .before = before, .after = after }),
    );
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.none, guilds.get_widget_json.auth);
    try std.testing.expectEqual(std.http.Method.PATCH, guilds.patch_guild.method);
}

test "guild join request and management routes" {
    const guild = try diszig.Snowflake.parse("1");
    const request_id = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/guilds/1/requests/2",
        try guilds.requestsItemPath(&buffer, guild, request_id),
    );
    try std.testing.expectEqual(std.http.Method.POST, guilds.create_channel.method);
    try std.testing.expectEqual(std.http.Method.POST, guilds.begin_prune.method);
    try std.testing.expectEqual(std.http.Method.PUT, guilds.incident_actions.method);
    try std.testing.expectEqual(std.http.Method.PUT, guilds.put_onboarding.method);
    try std.testing.expectEqual(std.http.Method.PATCH, guilds.update_request.method);
}
