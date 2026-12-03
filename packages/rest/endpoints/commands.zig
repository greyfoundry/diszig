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
    .major = .none,
};
pub const delete_guild = routes.Route{
    .method = .DELETE,
    .template = "/applications/{}/guilds/{}/commands/{}",
    .major = .none,
};
pub const list_global = routes.Route{
    .method = .GET,
    .template = "/applications/{}/commands",
    .major = .none,
};
pub const get_global = routes.Route{
    .method = .GET,
    .template = "/applications/{}/commands/{}",
    .major = .none,
};
pub const list_guild = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands",
    .major = .none,
};
pub const list_guild_permissions = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands/permissions",
    .major = .none,
};
pub const get_guild = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands/{}",
    .major = .none,
};
pub const get_guild_permissions = routes.Route{
    .method = .GET,
    .template = "/applications/{}/guilds/{}/commands/{}/permissions",
    .major = .none,
};

pub const Query = struct {
    with_localizations: ?bool = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

fn appendQuery(writer: *std.Io.Writer, query: Query) !void {
    var q = request.QueryBuilder{ .writer = writer };
    if (query.with_localizations) |value| try q.add("with_localizations", if (value) "true" else "false");
}

pub fn globalPath(buffer: []u8, application_id: Snowflake, query: Query) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("commands");
    try appendQuery(&writer, query);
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

pub fn guildPath(buffer: []u8, application_id: Snowflake, guild_id: Snowflake, query: Query) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("commands");
    try appendQuery(&writer, query);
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

pub fn listGlobal(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    query: Query,
) !client_mod.Response {
    return client.sendRetry(.GET, try globalPath(buffer, application_id, query), .{}, .safe, .{});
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
    query: Query,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildPath(buffer, application_id, guild_id, query), .{}, .safe, .{});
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

pub const create_global = routes.Route{
    .method = .POST,
    .template = "/applications/{}/commands",
    .major = .none,
};
pub const create_guild = routes.Route{
    .method = .POST,
    .template = "/applications/{}/guilds/{}/commands",
    .major = .none,
};
pub const update_global = routes.Route{
    .method = .PATCH,
    .template = "/applications/{}/commands/{}",
    .major = .none,
};
pub const update_guild = routes.Route{
    .method = .PATCH,
    .template = "/applications/{}/guilds/{}/commands/{}",
    .major = .none,
};
pub const bulk_overwrite_global = routes.Route{
    .method = .PUT,
    .template = "/applications/{}/commands",
    .major = .none,
};
pub const bulk_overwrite_guild = routes.Route{
    .method = .PUT,
    .template = "/applications/{}/guilds/{}/commands",
    .major = .none,
};
pub const put_guild_permissions = routes.Route{
    .method = .PUT,
    .template = "/applications/{}/guilds/{}/commands/permissions",
    .major = .none,
};
pub const put_guild_command_permissions = routes.Route{
    .method = .PUT,
    .template = "/applications/{}/guilds/{}/commands/{}/permissions",
    .major = .none,
};

pub fn createGlobal(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try globalPath(buffer, application_id, .{}), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn createGuild(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try guildPath(buffer, application_id, guild_id, .{}), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn updateGlobal(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    command_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try globalItemPath(buffer, application_id, command_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateGuild(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try guildItemPath(buffer, application_id, guild_id, command_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn bulkOverwriteGlobal(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try globalPath(buffer, application_id, .{}), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn bulkOverwriteGuild(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try guildPath(buffer, application_id, guild_id, .{}), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn putGuildPermissions(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try guildPermissionsPath(buffer, application_id, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn putGuildCommandPermissions(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    guild_id: Snowflake,
    command_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(
        .PUT,
        try guildCommandPermissionsPath(buffer, application_id, guild_id, command_id),
        .{
            .body = json_body,
            .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
        },
        .idempotent,
        .{},
    );
}
