//! Lobby endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_lobby = routes.Route{ .method = .DELETE, .template = "/lobbies/{}", .major = .none };
pub const leave_lobby = routes.Route{
    .method = .DELETE,
    .template = "/lobbies/{}/members/@me",
    .major = .none,
};
pub const remove_member = routes.Route{
    .method = .DELETE,
    .template = "/lobbies/{}/members/{}",
    .major = .none,
};
pub const get_lobby = routes.Route{ .method = .GET, .template = "/lobbies/{}", .major = .none };
pub const get_messages = routes.Route{
    .method = .GET,
    .template = "/lobbies/{}/messages",
    .major = .none,
};
pub const patch_lobby = routes.Route{ .method = .PATCH, .template = "/lobbies/{}", .major = .none };
pub const patch_channel_linking = routes.Route{
    .method = .PATCH,
    .template = "/lobbies/{}/channel-linking",
    .major = .none,
};
pub const create_lobby = routes.Route{ .method = .POST, .template = "/lobbies", .major = .none };

pub const MessageQuery = struct {
    limit: ?u16 = null,
    before: ?Snowflake = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn lobbyPath(buffer: []u8, lobby_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    return path.done();
}

pub fn lobbySubPath(buffer: []u8, lobby_id: Snowflake, leaf: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment(leaf);
    return path.done();
}

pub fn lobbyNestedPath(
    buffer: []u8,
    lobby_id: Snowflake,
    first: []const u8,
    second: []const u8,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment(first);
    try path.segment(second);
    return path.done();
}

pub fn memberPath(buffer: []u8, lobby_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment("members");
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn memberMePath(buffer: []u8, lobby_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment("members");
    writer.writeAll("/@me") catch return error.PathTooLong;
    return path.done();
}

pub fn messagesPath(buffer: []u8, lobby_id: Snowflake, query: MessageQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment("messages");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.before) |value| {
        try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn createPath(buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("lobbies");
    return path.done();
}

pub fn createLobby(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try createPath(buffer), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn getLobby(client: *client_mod.Client, buffer: []u8, lobby_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try lobbyPath(buffer, lobby_id), .{}, .safe, .{});
}

pub fn patchLobby(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try lobbyPath(buffer, lobby_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteLobby(client: *client_mod.Client, buffer: []u8, lobby_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try lobbyPath(buffer, lobby_id), .{}, .idempotent, .{});
}

pub fn leave(client: *client_mod.Client, buffer: []u8, lobby_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try memberMePath(buffer, lobby_id), .{}, .idempotent, .{});
}

pub fn removeMember(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try memberPath(buffer, lobby_id, user_id), .{}, .idempotent, .{});
}

pub fn patchChannelLinking(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try lobbySubPath(buffer, lobby_id, "channel-linking"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn getMessages(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    query: MessageQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try messagesPath(buffer, lobby_id, query), .{}, .safe, .{});
}

pub const invite_self = routes.Route{
    .method = .POST,
    .template = "/lobbies/{}/members/@me/invites",
    .major = .none,
};
pub const bulk_members = routes.Route{
    .method = .POST,
    .template = "/lobbies/{}/members/bulk",
    .major = .none,
};
pub const invite_member = routes.Route{
    .method = .POST,
    .template = "/lobbies/{}/members/{}/invites",
    .major = .none,
};
pub const create_message = routes.Route{
    .method = .POST,
    .template = "/lobbies/{}/messages",
    .major = .none,
};
pub const put_lobby = routes.Route{ .method = .PUT, .template = "/lobbies", .major = .none };
pub const put_member = routes.Route{
    .method = .PUT,
    .template = "/lobbies/{}/members/{}",
    .major = .none,
};
pub const put_moderation_metadata = routes.Route{
    .method = .PUT,
    .template = "/lobbies/{}/messages/{}/moderation-metadata",
    .major = .none,
};

pub fn memberInvitePath(buffer: []u8, lobby_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment("members");
    try appendId(&path, &id_buffer, user_id);
    try path.segment("invites");
    return path.done();
}

pub fn messageModerationPath(
    buffer: []u8,
    lobby_id: Snowflake,
    message_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("moderation-metadata");
    return path.done();
}

pub fn putLobby(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.PUT, try createPath(buffer), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn inviteSelf(client: *client_mod.Client, buffer: []u8, lobby_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.POST, try memberMeInvitePath(buffer, lobby_id), .{}, .non_idempotent, .{});
}

pub fn bulkAddMembers(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try lobbyNestedPath(buffer, lobby_id, "members", "bulk"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn inviteMember(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try memberInvitePath(buffer, lobby_id, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn putMember(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try memberPath(buffer, lobby_id, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn createMessage(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try lobbySubPath(buffer, lobby_id, "messages"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn putMessageModeration(
    client: *client_mod.Client,
    buffer: []u8,
    lobby_id: Snowflake,
    message_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try messageModerationPath(buffer, lobby_id, message_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn memberMeInvitePath(buffer: []u8, lobby_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("lobbies");
    try appendId(&path, &id_buffer, lobby_id);
    try path.segment("members");
    writer.writeAll("/@me/invites") catch return error.PathTooLong;
    return path.done();
}
