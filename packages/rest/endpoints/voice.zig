//! Guild voice-state and voice-region endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const get_own_state = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/voice-states/@me",
    .major = .guild,
};
pub const get_user_state = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/voice-states/{}",
    .major = .guild,
};
pub const get_regions = routes.Route{
    .method = .GET,
    .template = "/voice/regions",
    .major = .none,
    .auth = .none,
};
pub const update_own_state = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/voice-states/@me",
    .major = .guild,
};
pub const update_user_state = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/voice-states/{}",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn ownStatePath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("voice-states");
    writer.writeAll("/@me") catch return error.PathTooLong;
    return path.done();
}

pub fn userStatePath(buffer: []u8, guild_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("voice-states");
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn regionsPath(buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("voice/regions");
    return path.done();
}

pub fn getOwnState(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try ownStatePath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getUserState(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try userStatePath(buffer, guild_id, user_id), .{}, .safe, .{});
}

pub fn getRegions(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try regionsPath(buffer), .{}, .safe, .{});
}

pub fn updateOwnState(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try ownStatePath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateUserState(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try userStatePath(buffer, guild_id, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}
