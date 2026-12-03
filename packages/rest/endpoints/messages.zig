//! Channel and guild message endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_message = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/messages/{}",
    .major = .channel,
};
pub const list_messages = routes.Route{
    .method = .GET,
    .template = "/channels/{}/messages",
    .major = .channel,
};
pub const get_message = routes.Route{
    .method = .GET,
    .template = "/channels/{}/messages/{}",
    .major = .channel,
};
pub const search_messages = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/messages/search",
    .major = .guild,
};
pub const update_message = routes.Route{
    .method = .PATCH,
    .template = "/channels/{}/messages/{}",
    .major = .channel,
};
pub const create_message = routes.Route{
    .method = .POST,
    .template = "/channels/{}/messages",
    .major = .channel,
};
pub const bulk_delete = routes.Route{
    .method = .POST,
    .template = "/channels/{}/messages/bulk-delete",
    .major = .channel,
};
pub const crosspost_message = routes.Route{
    .method = .POST,
    .template = "/channels/{}/messages/{}/crosspost",
    .major = .channel,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn messagesPath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    return path.done();
}

pub fn messagePath(buffer: []u8, channel_id: Snowflake, message_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    return path.done();
}

pub fn searchPath(buffer: []u8, guild_id: Snowflake, query: SearchQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("messages");
    try path.segment("search");
    var q = request.QueryBuilder{ .writer = &writer };
    try q.add("content", query.content);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.offset) |value| {
        try q.add("offset", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.sort_by) |value| try q.add("sort_by", value);
    if (query.sort_order) |value| try q.add("sort_order", value);
    if (query.include_nsfw) |value| try q.add("include_nsfw", if (value) "true" else "false");
    return path.done();
}

pub const ListQuery = struct {
    around: ?Snowflake = null,
    before: ?Snowflake = null,
    after: ?Snowflake = null,
    limit: ?u16 = null,
};

pub const SearchQuery = struct {
    content: []const u8,
    limit: ?u16 = null,
    offset: ?u16 = null,
    sort_by: ?[]const u8 = null,
    sort_order: ?[]const u8 = null,
    include_nsfw: ?bool = null,
};

pub fn listMessages(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    query: ListQuery,
) !client_mod.Response {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.around) |value| try q.add("around", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    if (query.before) |value| try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    if (query.after) |value| try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    if (query.limit) |value| try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    return client.sendRetry(.GET, path.done(), .{}, .safe, .{});
}

pub fn getMessage(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try messagePath(buffer, channel_id, message_id), .{}, .safe, .{});
}

pub fn searchMessages(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: SearchQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try searchPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn deleteMessage(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try messagePath(buffer, channel_id, message_id), .{}, .idempotent, .{});
}

pub fn updateMessage(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try messagePath(buffer, channel_id, message_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn createMessage(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    body: []const u8,
    content_type: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try messagesPath(buffer, channel_id), .{
        .body = body,
        .extra_headers = &.{.{ .name = "content-type", .value = content_type }},
    }, .non_idempotent, .{});
}

pub fn bulkDelete(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try path.segment("bulk-delete");
    return client.sendRetry(.POST, path.done(), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn crosspost(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
) !client_mod.Response {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("crosspost");
    return client.sendRetry(.POST, path.done(), .{}, .non_idempotent, .{});
}
