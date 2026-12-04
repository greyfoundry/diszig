//! Webhook management endpoints.
//!
//! Token-authenticated operations keep the token as an opaque path segment; it
//! never appears in a route template or diagnostic.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_webhook = routes.Route{
    .method = .DELETE,
    .template = "/webhooks/{}",
    .major = .webhook,
    .auth = .bot,
};
pub const delete_webhook_with_token = routes.Route{
    .method = .DELETE,
    .template = "/webhooks/{}/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const get_channel_webhooks = routes.Route{
    .method = .GET,
    .template = "/channels/{}/webhooks",
    .major = .channel,
    .auth = .bot,
};
pub const get_guild_webhooks = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/webhooks",
    .major = .guild,
    .auth = .bot,
};
pub const get_webhook = routes.Route{
    .method = .GET,
    .template = "/webhooks/{}",
    .major = .webhook,
    .auth = .bot,
};
pub const get_webhook_with_token = routes.Route{
    .method = .GET,
    .template = "/webhooks/{}/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const get_webhook_message = routes.Route{
    .method = .GET,
    .template = "/webhooks/{}/{}/messages/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const patch_webhook_message = routes.Route{
    .method = .PATCH,
    .template = "/webhooks/{}/{}/messages/{}",
    .major = .webhook,
    .auth = .webhook,
};
pub const patch_webhook = routes.Route{
    .method = .PATCH,
    .template = "/webhooks/{}",
    .major = .webhook,
    .auth = .bot,
};
pub const patch_webhook_with_token = routes.Route{
    .method = .PATCH,
    .template = "/webhooks/{}/{}",
    .major = .webhook,
    .auth = .webhook,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn webhookPath(buffer: []u8, webhook_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("webhooks");
    try appendId(&path, &id_buffer, webhook_id);
    return path.done();
}

pub fn webhookTokenPath(buffer: []u8, webhook_id: Snowflake, token: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("webhooks");
    try appendId(&path, &id_buffer, webhook_id);
    try path.segment(token);
    return path.done();
}

/// Builds a token-authenticated webhook message path. The token is an opaque
/// path segment and is never placed in a route template or diagnostic.
pub fn webhookMessagePath(
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    message_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("webhooks");
    try appendId(&path, &id_buffer, webhook_id);
    try path.segment(token);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    return path.done();
}

pub fn channelWebhooksPath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("webhooks");
    return path.done();
}

pub fn guildWebhooksPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("webhooks");
    return path.done();
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn getWebhook(client: *client_mod.Client, buffer: []u8, webhook_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try webhookPath(buffer, webhook_id), .{}, .safe, .{});
}

pub fn getWebhookWithToken(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
) !client_mod.Response {
    return client.sendRetry(.GET, try webhookTokenPath(buffer, webhook_id, token), .{}, .safe, .{});
}

/// Fetches one message previously posted by a webhook. The token is used only
/// as an opaque path segment.
pub fn getWebhookMessage(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try webhookMessagePath(buffer, webhook_id, token, message_id), .{}, .safe, .{});
}

/// Edits one message previously posted by a webhook.
pub fn updateWebhookMessage(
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

pub fn getChannelWebhooks(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try channelWebhooksPath(buffer, channel_id), .{}, .safe, .{});
}

pub fn getGuildWebhooks(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildWebhooksPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn updateWebhook(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try webhookPath(buffer, webhook_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try webhookPath(buffer, webhook_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateWebhookWithToken(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try webhookTokenPath(buffer, webhook_id, token), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteWebhook(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try webhookPath(buffer, webhook_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try webhookPath(buffer, webhook_id), .{}, .idempotent, .{});
}

pub fn deleteWebhookWithToken(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try webhookTokenPath(buffer, webhook_id, token), .{}, .idempotent, .{});
}

pub const create_webhook = routes.Route{
    .method = .POST,
    .template = "/channels/{}/webhooks",
    .major = .channel,
    .auth = .bot,
};

pub const ExecuteQuery = struct {
    wait: ?bool = null,
    thread_id: ?Snowflake = null,
};
pub const github_webhook = routes.Route{
    .method = .POST,
    .template = "/webhooks/{}/{}/github",
    .major = .webhook,
    .auth = .webhook,
};
pub const slack_webhook = routes.Route{
    .method = .POST,
    .template = "/webhooks/{}/{}/slack",
    .major = .webhook,
    .auth = .webhook,
};

pub fn webhookTokenSubPath(
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    leaf: []const u8,
    query: ExecuteQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("webhooks");
    try appendId(&path, &id_buffer, webhook_id);
    try path.segment(token);
    try path.segment(leaf);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.wait) |value| try q.add("wait", if (value) "true" else "false");
    if (query.thread_id) |id| {
        try q.add("thread_id", std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn createWebhook(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.POST, try channelWebhooksPath(buffer, channel_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try channelWebhooksPath(buffer, channel_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn github(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    json_body: []const u8,
    query: ExecuteQuery,
) !client_mod.Response {
    return client.sendRetry(.POST, try webhookTokenSubPath(buffer, webhook_id, token, "github", query), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn slack(
    client: *client_mod.Client,
    buffer: []u8,
    webhook_id: Snowflake,
    token: []const u8,
    json_body: []const u8,
    query: ExecuteQuery,
) !client_mod.Response {
    return client.sendRetry(.POST, try webhookTokenSubPath(buffer, webhook_id, token, "slack", query), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}
