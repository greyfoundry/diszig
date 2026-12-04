//! Guild template endpoints.
//!
//! Template codes are opaque path segments.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_template = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/templates/{}",
    .major = .guild,
};
pub const get_public_template = routes.Route{
    .method = .GET,
    .template = "/guilds/templates/{}",
    .major = .none,
    .auth = .none,
};
pub const create_guild_from_template = routes.Route{
    .method = .POST,
    .template = "/guilds/templates/{}",
    .major = .none,
};
pub const list_templates = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/templates",
    .major = .guild,
};
pub const patch_template = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/templates/{}",
    .major = .guild,
};
pub const create_template = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/templates",
    .major = .guild,
};
pub const sync_template = routes.Route{
    .method = .PUT,
    .template = "/guilds/{}/templates/{}",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn guildTemplatesPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("templates");
    return path.done();
}

pub fn templatePath(buffer: []u8, guild_id: Snowflake, code: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("templates");
    try path.segment(code);
    return path.done();
}

pub fn publicTemplatePath(buffer: []u8, code: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.segment("guilds");
    try path.segment("templates");
    try path.segment(code);
    return path.done();
}

pub fn list(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildTemplatesPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getPublic(client: *client_mod.Client, buffer: []u8, code: []const u8) !client_mod.Response {
    return client.sendRetry(.GET, try publicTemplatePath(buffer, code), .{}, .safe, .{});
}

/// Creates a guild from a public template. Discord treats this as a create:
/// the request is never replayed after an ambiguous transport failure.
pub fn createGuildFromTemplate(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try publicTemplatePath(buffer, code), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn create(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try guildTemplatesPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn patch(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    code: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try templatePath(buffer, guild_id, code), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn sync(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    code: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try templatePath(buffer, guild_id, code), .{}, .idempotent, .{});
}

pub fn delete(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, code: []const u8) !client_mod.Response {
    return client.sendRetry(.DELETE, try templatePath(buffer, guild_id, code), .{}, .idempotent, .{});
}
