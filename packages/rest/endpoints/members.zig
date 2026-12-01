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
