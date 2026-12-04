//! Invite endpoints.
//!
//! Invite codes are opaque path segments: they are encoded as a single segment
//! and never treated as ids.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_invite = routes.Route{
    .method = .DELETE,
    .template = "/invites/{}",
    .major = .none,
};
pub const delete_target_user = routes.Route{
    .method = .DELETE,
    .template = "/invites/{}/target-users/{}",
    .major = .none,
};
pub const get_channel_invites = routes.Route{
    .method = .GET,
    .template = "/channels/{}/invites",
    .major = .channel,
};
pub const get_guild_invites = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/invites",
    .major = .guild,
};
pub const get_invite = routes.Route{
    .method = .GET,
    .template = "/invites/{}",
    .major = .none,
};
pub const get_target_users = routes.Route{
    .method = .GET,
    .template = "/invites/{}/target-users",
    .major = .none,
};
pub const get_target_users_job = routes.Route{
    .method = .GET,
    .template = "/invites/{}/target-users/job-status",
    .major = .none,
};
pub const create_invite = routes.Route{
    .method = .POST,
    .template = "/channels/{}/invites",
    .major = .channel,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub const ResolveQuery = struct {
    with_counts: ?bool = null,
    guild_scheduled_event_id: ?Snowflake = null,
    target_channel_id: ?Snowflake = null,
    target_message_id: ?Snowflake = null,
};

pub fn invitePath(buffer: []u8, code: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.segment("invites");
    try path.segment(code);
    return path.done();
}

pub fn inviteResolvePath(buffer: []u8, code: []const u8, query: ResolveQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.segment("invites");
    try path.segment(code);
    var q = request.QueryBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    if (query.with_counts) |value| try q.add("with_counts", if (value) "true" else "false");
    if (query.guild_scheduled_event_id) |id| {
        try q.add("guild_scheduled_event_id", std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
    }
    if (query.target_channel_id) |id| {
        try q.add("target_channel_id", std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
    }
    if (query.target_message_id) |id| {
        try q.add("target_message_id", std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn inviteSubPath(buffer: []u8, code: []const u8, leaf: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.segment("invites");
    try path.segment(code);
    try path.segment(leaf);
    return path.done();
}

pub fn inviteNestedPath(buffer: []u8, code: []const u8, first: []const u8, second: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.segment("invites");
    try path.segment(code);
    try path.segment(first);
    try path.segment(second);
    return path.done();
}

pub fn targetUserPath(buffer: []u8, code: []const u8, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("invites");
    try path.segment(code);
    try path.segment("target-users");
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn channelInvitesPath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("invites");
    return path.done();
}

pub fn guildInvitesPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("invites");
    return path.done();
}

pub fn getInvite(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    query: ResolveQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try inviteResolvePath(buffer, code, query), .{}, .safe, .{});
}

pub fn getChannelInvites(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try channelInvitesPath(buffer, channel_id), .{}, .safe, .{});
}

pub fn getGuildInvites(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildInvitesPath(buffer, guild_id), .{}, .safe, .{});
}

pub fn getTargetUsers(client: *client_mod.Client, buffer: []u8, code: []const u8) !client_mod.Response {
    return client.sendRetry(.GET, try inviteSubPath(buffer, code, "target-users"), .{}, .safe, .{});
}

pub fn getTargetUsersJob(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
) !client_mod.Response {
    return client.sendRetry(
        .GET,
        try inviteSubPath(buffer, code, "target-users/job-status"),
        .{},
        .safe,
        .{},
    );
}

pub fn createInvite(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try channelInvitesPath(buffer, channel_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn deleteInvite(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try invitePath(buffer, code), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try invitePath(buffer, code), .{}, .idempotent, .{});
}

pub fn deleteTargetUser(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try targetUserPath(buffer, code, user_id), .{}, .idempotent, .{});
}

pub const bulk_add_target_users = routes.Route{
    .method = .POST,
    .template = "/invites/{}/target-users/bulk-add",
    .major = .none,
};
pub const bulk_delete_target_users = routes.Route{
    .method = .POST,
    .template = "/invites/{}/target-users/bulk-delete",
    .major = .none,
};
pub const put_target_users = routes.Route{
    .method = .PUT,
    .template = "/invites/{}/target-users",
    .major = .none,
};
pub const put_target_user = routes.Route{
    .method = .PUT,
    .template = "/invites/{}/target-users/{}",
    .major = .none,
};

pub fn bulkAddTargetUsers(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try inviteNestedPath(buffer, code, "target-users", "bulk-add"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn bulkDeleteTargetUsers(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try inviteNestedPath(buffer, code, "target-users", "bulk-delete"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn putTargetUsers(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try inviteSubPath(buffer, code, "target-users"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn putTargetUser(
    client: *client_mod.Client,
    buffer: []u8,
    code: []const u8,
    user_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try targetUserPath(buffer, code, user_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}
