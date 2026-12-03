//! Current-user and user lookup endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const leave_guild = routes.Route{
    .method = .DELETE,
    .template = "/users/@me/guilds/{}",
    .major = .guild,
};
pub const get_current = routes.Route{ .method = .GET, .template = "/users/@me", .major = .none };
pub const get_connections = routes.Route{
    .method = .GET,
    .template = "/users/@me/connections",
    .major = .none,
};
pub const get_guilds = routes.Route{ .method = .GET, .template = "/users/@me/guilds", .major = .none };
pub const get_member = routes.Route{
    .method = .GET,
    .template = "/users/@me/guilds/{}/member",
    .major = .guild,
    .auth = .bearer,
};
pub const get_user = routes.Route{ .method = .GET, .template = "/users/{}", .major = .none };
pub const update_current = routes.Route{ .method = .PATCH, .template = "/users/@me", .major = .none };
pub const create_dm = routes.Route{ .method = .POST, .template = "/users/@me/channels", .major = .none };

fn literalPath(buffer: []u8, text: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal(text);
    return path.done();
}

pub fn userPath(buffer: []u8, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("users");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{user_id.toU64()}) catch return error.PathTooLong);
    return path.done();
}

pub const GuildQuery = struct {
    before: ?Snowflake = null,
    after: ?Snowflake = null,
    limit: ?u16 = null,
    shard: ?u16 = null,
    with_counts: ?bool = null,
};

pub fn currentGuildsPath(buffer: []u8, query: GuildQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("users/@me/guilds");
    var q = request.QueryBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    if (query.before) |value| try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    if (query.after) |value| try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    if (query.limit) |value| try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    if (query.shard) |value| try q.add("shard", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    if (query.with_counts) |value| try q.add("with_counts", if (value) "true" else "false");
    return path.done();
}

pub fn currentMemberPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("users/@me/guilds");
    var id_buffer: [20]u8 = undefined;
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{guild_id.toU64()}) catch return error.PathTooLong);
    try path.segment("member");
    return path.done();
}

pub fn leaveGuildPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("users/@me/guilds");
    var id_buffer: [20]u8 = undefined;
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{guild_id.toU64()}) catch return error.PathTooLong);
    return path.done();
}

pub fn getCurrent(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try literalPath(buffer, "users/@me"), .{}, .safe, .{});
}

pub fn getConnections(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try literalPath(buffer, "users/@me/connections"), .{}, .safe, .{});
}

pub fn getGuilds(client: *client_mod.Client, buffer: []u8, query: GuildQuery) !client_mod.Response {
    return client.sendRetry(.GET, try currentGuildsPath(buffer, query), .{}, .safe, .{});
}

pub fn getMember(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try currentMemberPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getUser(client: *client_mod.Client, buffer: []u8, user_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try userPath(buffer, user_id), .{}, .safe, .{});
}

pub fn leaveGuild(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try leaveGuildPath(buffer, guild_id), .{}, .idempotent, .{});
}

pub fn updateCurrent(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.PATCH, try literalPath(buffer, "users/@me"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn createDm(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try literalPath(buffer, "users/@me/channels"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}
