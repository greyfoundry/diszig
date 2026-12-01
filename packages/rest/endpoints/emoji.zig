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
