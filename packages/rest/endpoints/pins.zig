//! Channel message pin endpoints (current and legacy route spellings).

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_message_pin = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/messages/pins/{}",
    .major = .channel,
};
pub const delete_legacy_pin = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/pins/{}",
    .major = .channel,
};
pub const get_message_pins = routes.Route{
    .method = .GET,
    .template = "/channels/{}/messages/pins",
    .major = .channel,
};
pub const get_legacy_pins = routes.Route{
    .method = .GET,
    .template = "/channels/{}/pins",
    .major = .channel,
};
pub const put_message_pin = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/messages/pins/{}",
    .major = .channel,
};
pub const put_legacy_pin = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/pins/{}",
    .major = .channel,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn listPath(buffer: []u8, channel_id: Snowflake, legacy: bool) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    if (!legacy) try path.segment("messages");
    try path.segment("pins");
    return path.done();
}

pub const ListQuery = struct {
    before: ?[]const u8 = null,
    limit: ?u16 = null,
};

pub fn pinsPath(buffer: []u8, channel_id: Snowflake, query: ListQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try path.segment("pins");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.before) |value| try q.add("before", value);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn pinPath(buffer: []u8, channel_id: Snowflake, message_id: Snowflake, legacy: bool) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    if (!legacy) try path.segment("messages");
    try path.segment("pins");
    try appendId(&path, &id_buffer, message_id);
    return path.done();
}

pub fn getPins(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    legacy: bool,
    query: ListQuery,
) !client_mod.Response {
    if (legacy) {
        if (query.before != null or query.limit != null) return error.UnsupportedQuery;
        return client.sendRetry(.GET, try listPath(buffer, channel_id, true), .{}, .safe, .{});
    }
    return client.sendRetry(.GET, try pinsPath(buffer, channel_id, query), .{}, .safe, .{});
}

pub fn pin(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    legacy: bool,
) !client_mod.Response {
    return client.sendRetry(.PUT, try pinPath(buffer, channel_id, message_id, legacy), .{}, .idempotent, .{});
}

pub fn unpin(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    legacy: bool,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try pinPath(buffer, channel_id, message_id, legacy), .{}, .idempotent, .{});
}
