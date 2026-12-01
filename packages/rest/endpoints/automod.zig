//! Auto-moderation rule endpoints.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_rule = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/auto-moderation/rules/{}",
    .major = .guild,
};
pub const list_rules = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/auto-moderation/rules",
    .major = .guild,
};
pub const get_rule = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/auto-moderation/rules/{}",
    .major = .guild,
};
pub const modify_rule = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/auto-moderation/rules/{}",
    .major = .guild,
};
pub const create_rule = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/auto-moderation/rules",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, id: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
}

pub fn rulesPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("auto-moderation");
    try path.segment("rules");
    return path.done();
}

pub fn rulePath(buffer: []u8, guild_id: Snowflake, rule_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("auto-moderation");
    try path.segment("rules");
    try appendId(&path, &id_buffer, rule_id);
    return path.done();
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn listRules(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try rulesPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getRule(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    rule_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try rulePath(buffer, guild_id, rule_id), .{}, .safe, .{});
}

pub fn createRule(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.POST, try rulesPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try rulesPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn modifyRule(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    rule_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try rulePath(buffer, guild_id, rule_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try rulePath(buffer, guild_id, rule_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteRule(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    rule_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try rulePath(buffer, guild_id, rule_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try rulePath(buffer, guild_id, rule_id), .{}, .idempotent, .{});
}
