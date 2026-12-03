//! Channel and guild permission query/overwrite endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_overwrite = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/permissions/{}",
    .major = .channel,
};
pub const get_channel_member = routes.Route{
    .method = .GET,
    .template = "/channels/{}/permissions/member/{}",
    .major = .channel,
};
pub const get_channel_role = routes.Route{
    .method = .GET,
    .template = "/channels/{}/permissions/role/{}",
    .major = .channel,
};
pub const get_guild_member = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/permissions/member/{}",
    .major = .guild,
};
pub const get_guild_role = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/permissions/role/{}",
    .major = .guild,
};
pub const put_overwrite = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/permissions/{}",
    .major = .channel,
};

pub const Kind = enum { member, role };

pub const ChannelQuery = struct {
    implicit: ?bool = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn overwritePath(buffer: []u8, channel_id: Snowflake, overwrite_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("permissions");
    try appendId(&path, &id_buffer, overwrite_id);
    return path.done();
}

pub fn channelPermissionPath(
    buffer: []u8,
    channel_id: Snowflake,
    kind: Kind,
    target_id: Snowflake,
    query: ChannelQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("permissions");
    try path.segment(if (kind == .member) "member" else "role");
    try appendId(&path, &id_buffer, target_id);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.implicit) |value| try q.add("implicit", if (value) "true" else "false");
    return path.done();
}

pub fn guildPermissionPath(
    buffer: []u8,
    guild_id: Snowflake,
    kind: Kind,
    target_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("permissions");
    try path.segment(if (kind == .member) "member" else "role");
    try appendId(&path, &id_buffer, target_id);
    return path.done();
}

pub fn deleteOverwrite(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    overwrite_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try overwritePath(buffer, channel_id, overwrite_id), .{}, .idempotent, .{});
}

pub fn putOverwrite(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    overwrite_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try overwritePath(buffer, channel_id, overwrite_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn getChannelMember(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
    query: ChannelQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try channelPermissionPath(buffer, channel_id, .member, user_id, query), .{}, .safe, .{});
}

pub fn getChannelRole(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    role_id: Snowflake,
    query: ChannelQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try channelPermissionPath(buffer, channel_id, .role, role_id, query), .{}, .safe, .{});
}

pub fn getGuildMember(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildPermissionPath(buffer, guild_id, .member, user_id), .{}, .safe, .{});
}

pub fn getGuildRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    role_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildPermissionPath(buffer, guild_id, .role, role_id), .{}, .safe, .{});
}
