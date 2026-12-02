//! Guild soundboard and soundboard-send endpoints.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_sound = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/soundboard-sounds/{}",
    .major = .guild,
};
pub const list_sounds = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/soundboard-sounds",
    .major = .guild,
};
pub const get_sound = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/soundboard-sounds/{}",
    .major = .guild,
};
pub const default_sounds = routes.Route{
    .method = .GET,
    .template = "/soundboard-default-sounds",
    .major = .none,
};
pub const patch_sound = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/soundboard-sounds/{}",
    .major = .guild,
};
pub const send_sound = routes.Route{
    .method = .POST,
    .template = "/channels/{}/send-soundboard-sound",
    .major = .channel,
};
pub const create_sound = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/soundboard-sounds",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn soundsPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("soundboard-sounds");
    return path.done();
}

pub fn soundPath(buffer: []u8, guild_id: Snowflake, sound_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("soundboard-sounds");
    try appendId(&path, &id_buffer, sound_id);
    return path.done();
}

pub fn sendPath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("send-soundboard-sound");
    return path.done();
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn listSounds(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try soundsPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getSound(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    sound_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try soundPath(buffer, guild_id, sound_id), .{}, .safe, .{});
}

pub fn getDefaultSounds(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("soundboard-default-sounds");
    return client.sendRetry(.GET, path.done(), .{}, .safe, .{});
}

pub fn createSound(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.POST, try soundsPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try soundsPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn patchSound(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    sound_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try soundPath(buffer, guild_id, sound_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try soundPath(buffer, guild_id, sound_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteSound(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    sound_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try soundPath(buffer, guild_id, sound_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try soundPath(buffer, guild_id, sound_id), .{}, .idempotent, .{});
}

pub fn sendSound(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try sendPath(buffer, channel_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}
