//! Application command registration and permission read endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_global = routes.Route{
    .method = .DELETE,
    .template = "/applications/{}/commands/{}",
    .major = .application,
};
pub const delete_guild = routes.Route{
    .method = .DELETE,
    .template = "/applications/{}/guilds/{}/commands/{}",
    .major = .application,
};
pub const list_global = routes.Route{
    .method = .GET,
    .template = "/applications/{}/commands",
    .major = .application,
};
pub const get_global = routes.Route{
    .method = .GET,
    .template = "/applications/{}/commands/{}",
    .major = .application,
};
pub const list_guild = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands",
    .major = .application,
};
pub const list_guild_permissions = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands/permissions",
    .major = .application,
};
pub const get_guild = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands/{}",
    .major = .application,
};
pub const get_guild_permissions = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands/{}/permissions",
    .major = .application,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn globalPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("commands");
    return path.done();
}

pub fn globalItemPath(buffer: []u8, application_id: Snowflake, command_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("commands");
    try appendId(&path, &id_buffer, command_id);
    return path.done();
}

pub fn guildPath(buffer: []u8, application_id: Snowflake, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("commands");
    return path.done();
}

pub fn guildItemPath(
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("commands");
    try appendId(&path, &id_buffer, command_id);
    return path.done();
}

pub fn guildPermissionsPath(buffer: []u8, application_id: Snowflake, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("commands");
    try path.segment("permissions");
    return path.done();
}

pub fn guildCommandPermissionsPath(
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("commands");
    try appendId(&path, &id_buffer, command_id);
    try path.segment("permissions");
    return path.done();
}

pub fn listGlobal(client: *client_mod.Client, buffer: []u8, application_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try globalPath(buffer, application_id), .{}, .safe, .{});
}

pub fn getGlobal(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    command_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try globalItemPath(buffer, application_id, command_id), .{}, .safe, .{});
}

pub fn deleteGlobal(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    command_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try globalItemPath(buffer, application_id, command_id), .{}, .idempotent, .{});
}

pub fn listGuild(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildPath(buffer, application_id, guild_id), .{}, .safe, .{});
}

pub fn getGuild(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildItemPath(buffer, application_id, guild_id, command_id), .{}, .safe, .{});
}

pub fn deleteGuild(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .DELETE,
        try guildItemPath(buffer, application_id, guild_id, command_id),
        .{},
        .idempotent,
        .{},
    );
}

pub fn listGuildPermissions(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildPermissionsPath(buffer, application_id, guild_id), .{}, .safe, .{});
}

pub fn getGuildCommandPermissions(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .GET,
        try guildCommandPermissionsPath(buffer, application_id, guild_id, command_id),
        .{},
        .safe,
        .{},
    );
}
