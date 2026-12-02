//! Guild read/integration/preview/prune endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_integration = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/integrations/{}",
    .major = .guild,
};
pub const get_guild = routes.Route{ .method = .GET, .template = "/guilds/{}", .major = .guild };
pub const get_channels = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/channels",
    .major = .guild,
};
pub const get_integrations = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/integrations",
    .major = .guild,
};
pub const get_welcome = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/new-member-welcome",
    .major = .guild,
};
pub const get_onboarding = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/onboarding",
    .major = .guild,
};
pub const get_preview = routes.Route{ .method = .GET, .template = "/guilds/{}/preview", .major = .guild };
pub const get_prune = routes.Route{ .method = .GET, .template = "/guilds/{}/prune", .major = .guild };

pub const PruneQuery = struct {
    days: ?u16 = null,
    include_roles: ?[]const u8 = null,
    compute_prune_count: ?bool = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn guildPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    return path.done();
}

pub fn guildSubPath(buffer: []u8, guild_id: Snowflake, leaf: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment(leaf);
    return path.done();
}

pub fn integrationPath(buffer: []u8, guild_id: Snowflake, integration_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("integrations");
    try appendId(&path, &id_buffer, integration_id);
    return path.done();
}

pub fn prunePath(buffer: []u8, guild_id: Snowflake, query: PruneQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("prune");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.days) |days| try q.add("days", std.fmt.bufPrint(&id_buffer, "{d}", .{days}) catch return error.PathTooLong);
    if (query.include_roles) |roles| try q.add("include_roles", roles);
    if (query.compute_prune_count) |value| try q.add("compute_prune_count", if (value) "true" else "false");
    return path.done();
}

pub fn getGuild(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getChannels(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "channels"), .{}, .safe, .{});
}

pub fn getIntegrations(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "integrations"), .{}, .safe, .{});
}

pub fn deleteIntegration(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    integration_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try integrationPath(buffer, guild_id, integration_id), .{}, .idempotent, .{});
}

pub fn getWelcome(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "new-member-welcome"), .{}, .safe, .{});
}

pub fn getOnboarding(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "onboarding"), .{}, .safe, .{});
}

pub fn getPreview(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "preview"), .{}, .safe, .{});
}

pub fn getPrune(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: PruneQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try prunePath(buffer, guild_id, query), .{}, .safe, .{});
}
