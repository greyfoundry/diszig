//! Guild sticker and sticker-pack endpoints.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_sticker = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/stickers/{}",
    .major = .guild,
};
pub const list_guild_stickers = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/stickers",
    .major = .guild,
};
pub const get_guild_sticker = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/stickers/{}",
    .major = .guild,
};
pub const list_packs = routes.Route{ .method = .GET, .template = "/sticker-packs", .major = .none };
pub const get_pack = routes.Route{ .method = .GET, .template = "/sticker-packs/{}", .major = .none };
pub const get_sticker = routes.Route{ .method = .GET, .template = "/stickers/{}", .major = .none };
pub const patch_sticker = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/stickers/{}",
    .major = .guild,
};
pub const create_sticker = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/stickers",
    .major = .guild,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn guildStickersPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("stickers");
    return path.done();
}

pub fn guildStickerPath(buffer: []u8, guild_id: Snowflake, sticker_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("stickers");
    try appendId(&path, &id_buffer, sticker_id);
    return path.done();
}

pub fn stickerPackPath(buffer: []u8, pack_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("sticker-packs");
    try appendId(&path, &id_buffer, pack_id);
    return path.done();
}

pub fn stickerPath(buffer: []u8, sticker_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("stickers");
    try appendId(&path, &id_buffer, sticker_id);
    return path.done();
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn listGuildStickers(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildStickersPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getGuildSticker(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    sticker_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildStickerPath(buffer, guild_id, sticker_id), .{}, .safe, .{});
}

pub fn listPacks(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("sticker-packs");
    return client.sendRetry(.GET, path.done(), .{}, .safe, .{});
}

pub fn getPack(client: *client_mod.Client, buffer: []u8, pack_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try stickerPackPath(buffer, pack_id), .{}, .safe, .{});
}

pub fn getSticker(client: *client_mod.Client, buffer: []u8, sticker_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try stickerPath(buffer, sticker_id), .{}, .safe, .{});
}

pub fn createSticker(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.POST, try guildStickersPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try guildStickersPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn patchSticker(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    sticker_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try guildStickerPath(buffer, guild_id, sticker_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try guildStickerPath(buffer, guild_id, sticker_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteSticker(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    sticker_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try guildStickerPath(buffer, guild_id, sticker_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try guildStickerPath(buffer, guild_id, sticker_id), .{}, .idempotent, .{});
}
