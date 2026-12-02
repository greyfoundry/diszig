//! Partner SDK provisional-account, token and moderation endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const unmerge_provisional = routes.Route{
    .method = .POST,
    .template = "/partner-sdk/provisional-accounts/unmerge",
    .major = .none,
};
pub const bot_unmerge_provisional = routes.Route{
    .method = .POST,
    .template = "/partner-sdk/provisional-accounts/unmerge/bot",
    .major = .none,
};
pub const partner_token = routes.Route{
    .method = .POST,
    .template = "/partner-sdk/token",
    .major = .none,
};
pub const bot_partner_token = routes.Route{
    .method = .POST,
    .template = "/partner-sdk/token/bot",
    .major = .none,
};
pub const update_moderation_metadata = routes.Route{
    .method = .PUT,
    .template = "/partner-sdk/dms/{}/{}/messages/{}/moderation-metadata",
    .major = .none,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

fn literalPath(buffer: []u8, text: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal(text);
    return path.done();
}

pub fn moderationMetadataPath(
    buffer: []u8,
    user_id_1: Snowflake,
    user_id_2: Snowflake,
    message_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("partner-sdk");
    try path.segment("dms");
    try appendId(&path, &id_buffer, user_id_1);
    try appendId(&path, &id_buffer, user_id_2);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("moderation-metadata");
    return path.done();
}

pub fn unmerge(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try literalPath(buffer, "partner-sdk/provisional-accounts/unmerge"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn botUnmerge(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try literalPath(buffer, "partner-sdk/provisional-accounts/unmerge/bot"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn token(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try literalPath(buffer, "partner-sdk/token"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn botToken(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try literalPath(buffer, "partner-sdk/token/bot"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn updateModerationMetadata(
    client: *client_mod.Client,
    buffer: []u8,
    user_id_1: Snowflake,
    user_id_2: Snowflake,
    message_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(
        .PUT,
        try moderationMetadataPath(buffer, user_id_1, user_id_2, message_id),
        .{
            .body = json_body,
            .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
        },
        .idempotent,
        .{},
    );
}
