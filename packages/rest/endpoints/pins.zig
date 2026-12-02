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
) !client_mod.Response {
    return client.sendRetry(.GET, try listPath(buffer, channel_id, legacy), .{}, .safe, .{});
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
