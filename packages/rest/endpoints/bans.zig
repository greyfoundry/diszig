//! Guild ban endpoints.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_ban = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/bans/{}",
    .major = .guild,
};
pub const list_bans = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/bans",
    .major = .guild,
};
pub const get_ban = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/bans/{}",
    .major = .guild,
};
pub const bulk_ban = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/bulk-ban",
    .major = .guild,
};
pub const create_ban = routes.Route{
    .method = .PUT,
    .template = "/guilds/{}/bans/{}",
    .major = .guild,
};

pub const ListQuery = struct {
    limit: ?u16 = null,
    before: ?Snowflake = null,
    after: ?Snowflake = null,
};

pub fn banPath(buffer: []u8, guild_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{guild_id.toU64()}) catch return error.PathTooLong);
    try path.segment("bans");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{user_id.toU64()}) catch return error.PathTooLong);
    return path.done();
}

pub fn bansPath(buffer: []u8, guild_id: Snowflake, query: ListQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{guild_id.toU64()}) catch return error.PathTooLong);
    try path.segment("bans");
    var query_builder = request.QueryBuilder{ .writer = &writer };
    if (query.limit) |value| {
        try query_builder.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.before) |id| {
        try query_builder.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
    }
    if (query.after) |id| {
        try query_builder.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn bulkBanPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{guild_id.toU64()}) catch return error.PathTooLong);
    try path.segment("bulk-ban");
    return path.done();
}

fn reasonValue(buffer: []u8, reason: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, reason) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn listBans(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: ListQuery,
) !client_mod.Response {
    const path = try bansPath(buffer, guild_id, query);
    return client.sendRetry(.GET, path, .{}, .safe, .{});
}

pub fn getBan(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    const path = try banPath(buffer, guild_id, user_id);
    return client.sendRetry(.GET, path, .{}, .safe, .{});
}

pub fn createBan(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    const path = try banPath(buffer, guild_id, user_id);
    var reason_buffer: [768]u8 = undefined;
    if (reason) |value| {
        const encoded = try reasonValue(&reason_buffer, value);
        return client.sendRetry(.PUT, path, .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = encoded },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PUT, path, .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteBan(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    const path = try banPath(buffer, guild_id, user_id);
    var reason_buffer: [768]u8 = undefined;
    if (reason) |value| {
        const encoded = try reasonValue(&reason_buffer, value);
        return client.sendRetry(.DELETE, path, .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = encoded }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, path, .{}, .idempotent, .{});
}

pub fn bulkBan(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    const path = try bulkBanPath(buffer, guild_id);
    return client.sendRetry(.POST, path, .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}
