//! Interaction callback and interaction-webhook message endpoints.
//!
//! Webhook/interaction tokens are treated as opaque path segments and never
//! appear in route templates or diagnostics.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_original = routes.Route{
    .method = .DELETE,
    .template = "/webhooks/{}/{}/messages/@original",
    .major = .webhook,
    .auth = .webhook,
};
pub const delete_message = routes.Route{
    .method = .DELETE,
    .template = "/webhooks/{}/{}/messages/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const get_original = routes.Route{
    .method = .GET,
    .template = "/webhooks/{}/{}/messages/@original",
    .major = .webhook,
    .auth = .webhook,
};
pub const get_message = routes.Route{
    .method = .GET,
    .template = "/webhooks/{}/{}/messages/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const patch_original = routes.Route{
    .method = .PATCH,
    .template = "/webhooks/{}/{}/messages/@original",
    .major = .webhook,
    .auth = .webhook,
};
pub const patch_message = routes.Route{
    .method = .PATCH,
    .template = "/webhooks/{}/{}/messages/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const interaction_callback = routes.Route{
    .method = .POST,
    .template = "/interactions/{}/{}/callback",
    .major = .none,
    .auth = .interaction,
};
pub const execute_webhook = routes.Route{
    .method = .POST,
    .template = "/webhooks/{}/{}",
    .major = .webhook,
    .auth = .webhook,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

fn webhookBase(
    writer: *std.Io.Writer,
    path: *request.PathBuilder,
    webhook_id: Snowflake,
    token: []const u8,
) !void {
    var id_buffer: [20]u8 = undefined;
    try path.segment("webhooks");
    try appendId(path, &id_buffer, webhook_id);
    try path.segment(token);
    _ = writer;
}

pub fn originalPath(buffer: []u8, webhook_id: Snowflake, token: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try webhookBase(&writer, &path, webhook_id, token);
    try path.segment("messages");
    writer.writeAll("/@original") catch return error.PathTooLong;
    return path.done();
}

pub fn webhookMessagePath(
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    message_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try webhookBase(&writer, &path, webhook_id, token);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    return path.done();
}

pub fn callbackPath(buffer: []u8, interaction_id: Snowflake, token: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("interactions");
    try appendId(&path, &id_buffer, interaction_id);
    try path.segment(token);
    try path.segment("callback");
    return path.done();
}

pub fn executePath(buffer: []u8, webhook_id: Snowflake, token: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try webhookBase(&writer, &path, webhook_id, token);
    return path.done();
}

pub fn getOriginal(client: *client_mod.Client, buffer: []u8, webhook_id: Snowflake, token: []const u8) !client_mod.Response {
    return client.sendRetry(.GET, try originalPath(buffer, webhook_id, token), .{}, .safe, .{});
}

pub fn getMessage(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try webhookMessagePath(buffer, webhook_id, token, message_id), .{}, .safe, .{});
}

pub fn deleteOriginal(client: *client_mod.Client, buffer: []u8, webhook_id: Snowflake, token: []const u8) !client_mod.Response {
    return client.sendRetry(.DELETE, try originalPath(buffer, webhook_id, token), .{}, .idempotent, .{});
}

pub fn deleteMessage(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try webhookMessagePath(buffer, webhook_id, token, message_id), .{}, .idempotent, .{});
}

pub fn patchOriginal(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try originalPath(buffer, webhook_id, token), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn patchMessage(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    message_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try webhookMessagePath(buffer, webhook_id, token, message_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn callback(
    client: *client_mod.Client,
    buffer: []u8,
    interaction_id: Snowflake,
    token: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try callbackPath(buffer, interaction_id, token), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn execute(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    body: []const u8,
    content_type: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try executePath(buffer, webhook_id, token), .{
        .body = body,
        .extra_headers = &.{.{ .name = "content-type", .value = content_type }},
    }, .non_idempotent, .{});
}
