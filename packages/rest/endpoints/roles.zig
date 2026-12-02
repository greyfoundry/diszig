//! Guild role endpoints.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_role = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/roles/{}",
    .major = .guild,
};
pub const get_roles = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/roles",
    .major = .guild,
};
pub const get_member_counts = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/roles/member-counts",
    .major = .guild,
};
pub const get_role = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/roles/{}",
    .major = .guild,
};
pub const modify_positions = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/roles",
    .major = .guild,
};
pub const modify_role = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/roles/{}",
    .major = .guild,
};
pub const create_role = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/roles",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn rolesPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("roles");
    return path.done();
}

pub fn memberCountsPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("roles");
    try path.segment("member-counts");
    return path.done();
}

pub fn rolePath(buffer: []u8, guild_id: Snowflake, role_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("roles");
    try appendId(&path, &id_buffer, role_id);
    return path.done();
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn getRoles(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try rolesPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getMemberCounts(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try memberCountsPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    role_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try rolePath(buffer, guild_id, role_id), .{}, .safe, .{});
}

pub fn createRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.POST, try rolesPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try rolesPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn modifyRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    role_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try rolePath(buffer, guild_id, role_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try rolePath(buffer, guild_id, role_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn modifyPositions(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try rolesPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try rolesPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteRole(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    role_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try rolePath(buffer, guild_id, role_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try rolePath(buffer, guild_id, role_id), .{}, .idempotent, .{});
}
