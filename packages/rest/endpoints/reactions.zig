//! Message reaction endpoints.
//!
//! Emoji values use Discord's documented `name:id` or unicode spelling and are
//! encoded as one path segment.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_all = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/messages/{}/reactions",
    .major = .channel,
};
pub const delete_emoji = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/messages/{}/reactions/{}",
    .major = .channel,
};
pub const delete_own = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/messages/{}/reactions/{}/@me",
    .major = .channel,
};
pub const delete_user = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/messages/{}/reactions/{}/{}",
    .major = .channel,
};
pub const get_users = routes.Route{
    .method = .GET,
    .template = "/channels/{}/messages/{}/reactions/{}",
    .major = .channel,
};
pub const put_own = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/messages/{}/reactions/{}/@me",
    .major = .channel,
};

pub const UsersQuery = struct {
    after: ?Snowflake = null,
    limit: ?u16 = null,
    type: ?u2 = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn reactionsPath(buffer: []u8, channel_id: Snowflake, message_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("reactions");
    return path.done();
}

pub fn emojiPath(
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("reactions");
    try path.segment(emoji);
    return path.done();
}

pub fn ownPath(
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("reactions");
    try path.segment(emoji);
    writer.writeAll("/@me") catch return error.PathTooLong;
    return path.done();
}

pub fn userPath(
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
    user_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("reactions");
    try path.segment(emoji);
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn usersPath(
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
    query: UsersQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("reactions");
    try path.segment(emoji);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.after) |value| {
        try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.type) |value| {
        try q.add("type", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn deleteAll(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try reactionsPath(buffer, channel_id, message_id), .{}, .idempotent, .{});
}

pub fn deleteEmoji(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
) !client_mod.Response {
    return client.sendRetry(
        .DELETE,
        try emojiPath(buffer, channel_id, message_id, emoji),
        .{},
        .idempotent,
        .{},
    );
}

pub fn deleteOwn(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try ownPath(buffer, channel_id, message_id, emoji), .{}, .idempotent, .{});
}

pub fn deleteUser(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .DELETE,
        try userPath(buffer, channel_id, message_id, emoji, user_id),
        .{},
        .idempotent,
        .{},
    );
}

pub fn getUsers(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
    query: UsersQuery,
) !client_mod.Response {
    return client.sendRetry(
        .GET,
        try usersPath(buffer, channel_id, message_id, emoji, query),
        .{},
        .safe,
        .{},
    );
}

pub fn putOwn(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    emoji: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try ownPath(buffer, channel_id, message_id, emoji), .{}, .idempotent, .{});
}
