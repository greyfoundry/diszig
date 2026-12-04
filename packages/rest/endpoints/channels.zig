//! Channel CRUD, recipients, followers, typing and voice-status endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_channel = routes.Route{ .method = .DELETE, .template = "/channels/{}", .major = .channel };
pub const delete_recipient = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/recipients/{}",
    .major = .channel,
};
pub const get_channel = routes.Route{ .method = .GET, .template = "/channels/{}", .major = .channel };
pub const patch_channel = routes.Route{ .method = .PATCH, .template = "/channels/{}", .major = .channel };
pub const follow_channel = routes.Route{
    .method = .POST,
    .template = "/channels/{}/followers",
    .major = .channel,
};
pub const trigger_typing = routes.Route{
    .method = .POST,
    .template = "/channels/{}/typing",
    .major = .channel,
};
pub const add_recipient = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/recipients/{}",
    .major = .channel,
};
pub const set_voice_status = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/voice-status",
    .major = .channel,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn channelPath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    return path.done();
}

pub fn recipientPath(buffer: []u8, channel_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("recipients");
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn subPath(buffer: []u8, channel_id: Snowflake, leaf: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment(leaf);
    return path.done();
}

pub fn getChannel(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try channelPath(buffer, channel_id), .{}, .safe, .{});
}

pub fn updateChannel(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try channelPath(buffer, channel_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteChannel(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try channelPath(buffer, channel_id), .{}, .idempotent, .{});
}

pub fn addRecipient(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try recipientPath(buffer, channel_id, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn removeRecipient(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try recipientPath(buffer, channel_id, user_id), .{}, .idempotent, .{});
}

pub fn follow(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try subPath(buffer, channel_id, "followers"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn typing(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.POST, try subPath(buffer, channel_id, "typing"), .{}, .non_idempotent, .{});
}

pub fn setVoiceStatus(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try subPath(buffer, channel_id, "voice-status"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}
