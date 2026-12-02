//! Emoji create endpoints.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const create_application_emoji = routes.Route{
    .method = .POST,
    .template = "/applications/{}/emojis",
    .major = .application,
};
pub const create_guild_emoji = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/emojis",
    .major = .guild,
};
pub const delete_application_emoji = routes.Route{
    .method = .DELETE,
    .template = "/applications/{}/emojis/{}",
    .major = .application,
};
pub const delete_guild_emoji = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/emojis/{}",
    .major = .guild,
};
pub const list_application_emojis = routes.Route{
    .method = .GET,
    .template = "/applications/{}/emojis",
    .major = .application,
};
pub const get_application_emoji = routes.Route{
    .method = .GET,
    .template = "/applications/{}/emojis/{}",
    .major = .application,
};
pub const list_guild_emojis = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/emojis",
    .major = .guild,
};
pub const get_guild_emoji = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/emojis/{}",
    .major = .guild,
};
pub const update_application_emoji = routes.Route{
    .method = .PATCH,
    .template = "/applications/{}/emojis/{}",
    .major = .application,
};
pub const update_guild_emoji = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/emojis/{}",
    .major = .guild,
};

fn id(buffer: []u8, value: Snowflake) ![]const u8 {
    return std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch error.PathTooLong;
}

pub fn applicationEmojiPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try id(&id_buffer, application_id));
    try path.segment("emojis");
    return path.done();
}

pub fn guildEmojiPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try path.segment(try id(&id_buffer, guild_id));
    try path.segment("emojis");
    return path.done();
}

pub fn applicationEmojiItemPath(
    buffer: []u8,
    application_id: Snowflake,
    emoji_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try id(&id_buffer, application_id));
    try path.segment("emojis");
    try path.segment(try id(&id_buffer, emoji_id));
    return path.done();
}

pub fn guildEmojiItemPath(buffer: []u8, guild_id: Snowflake, emoji_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try path.segment(try id(&id_buffer, guild_id));
    try path.segment("emojis");
    try path.segment(try id(&id_buffer, emoji_id));
    return path.done();
}

pub fn listApplicationEmojis(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try applicationEmojiPath(buffer, application_id), .{}, .safe, .{});
}

pub fn getApplicationEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    emoji_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try applicationEmojiItemPath(buffer, application_id, emoji_id), .{}, .safe, .{});
}

pub fn listGuildEmojis(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildEmojiPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getGuildEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    emoji_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildEmojiItemPath(buffer, guild_id, emoji_id), .{}, .safe, .{});
}

pub fn updateApplicationEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    emoji_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try applicationEmojiItemPath(buffer, application_id, emoji_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateGuildEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    emoji_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    if (reason) |value| {
        var writer = std.Io.Writer.fixed(&reason_buffer);
        audit.encode(&writer, value) catch return error.InvalidReason;
        return client.sendRetry(.PATCH, try guildEmojiItemPath(buffer, guild_id, emoji_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = writer.buffered() },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try guildEmojiItemPath(buffer, guild_id, emoji_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteApplicationEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    emoji_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try applicationEmojiItemPath(buffer, application_id, emoji_id), .{}, .idempotent, .{});
}

pub fn deleteGuildEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    emoji_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    if (reason) |value| {
        var writer = std.Io.Writer.fixed(&reason_buffer);
        audit.encode(&writer, value) catch return error.InvalidReason;
        return client.sendRetry(.DELETE, try guildEmojiItemPath(buffer, guild_id, emoji_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = writer.buffered() }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try guildEmojiItemPath(buffer, guild_id, emoji_id), .{}, .idempotent, .{});
}

pub fn createApplicationEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try applicationEmojiPath(buffer, application_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn createGuildEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    if (reason) |value| {
        var writer = std.Io.Writer.fixed(&reason_buffer);
        audit.encode(&writer, value) catch return error.InvalidReason;
        return client.sendRetry(.POST, try guildEmojiPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = writer.buffered() },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try guildEmojiPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}
