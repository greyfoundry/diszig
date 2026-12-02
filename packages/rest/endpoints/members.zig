//! Guild member add and role endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const add_member = routes.Route{
    .method = .PUT,
    .template = "/guilds/{}/members/{}",
    .major = .guild,
};
pub const add_role = routes.Route{
    .method = .PUT,
    .template = "/guilds/{}/members/{}/roles/{}",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn memberPath(buffer: []u8, guild_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("members");
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn memberRolePath(buffer: []u8, guild_id: Snowflake, user_id: Snowflake, role_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("members");
    try appendId(&path, &id_buffer, user_id);
    try path.segment("roles");
    try appendId(&path, &id_buffer, role_id);
    return path.done();
}

pub fn addMember(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try memberPath(buffer, guild_id, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn addMemberRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    role_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.PUT, try memberRolePath(buffer, guild_id, user_id, role_id), .{}, .idempotent, .{});
}

pub const delete_member = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/members/{}",
    .major = .guild,
};
pub const delete_role = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/members/{}/roles/{}",
    .major = .guild,
};
pub const list_members = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/members",
    .major = .guild,
};
pub const search_members = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/members/search",
    .major = .guild,
};
pub const get_member = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/members/{}",
    .major = .guild,
};
pub const update_me = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/members/@me",
    .major = .guild,
};
pub const update_me_nick = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/members/@me/nick",
    .major = .guild,
};
pub const update_member = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/members/{}",
    .major = .guild,
};

pub const ListQuery = struct {
    limit: ?u16 = null,
    after: ?Snowflake = null,
};

pub const SearchQuery = struct {
    query: []const u8,
    limit: ?u16 = null,
};

pub fn membersListPath(buffer: []u8, guild_id: Snowflake, query: ListQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("members");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.after) |value| {
        try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn membersSearchPath(buffer: []u8, guild_id: Snowflake, query: SearchQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("members");
    try path.segment("search");
    var q = request.QueryBuilder{ .writer = &writer };
    try q.add("query", query.query);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn memberMePath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    writer.writeAll("/members/@me") catch return error.PathTooLong;
    return path.done();
}

pub fn memberMeNickPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    writer.writeAll("/members/@me/nick") catch return error.PathTooLong;
    return path.done();
}

pub fn listMembers(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, query: ListQuery) !client_mod.Response {
    return client.sendRetry(.GET, try membersListPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn searchMembers(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, query: SearchQuery) !client_mod.Response {
    return client.sendRetry(.GET, try membersSearchPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn getMember(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try memberPath(buffer, guild_id, user_id), .{}, .safe, .{});
}

pub fn updateMember(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try memberPath(buffer, guild_id, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateMe(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.PATCH, try memberMePath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateMeNick(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.PATCH, try memberMeNickPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteMember(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try memberPath(buffer, guild_id, user_id), .{}, .idempotent, .{});
}

pub fn deleteMemberRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    role_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try memberRolePath(buffer, guild_id, user_id, role_id), .{}, .idempotent, .{});
}
