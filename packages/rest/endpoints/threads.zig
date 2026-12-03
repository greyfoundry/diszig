//! Thread member and archived-thread read endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const remove_self = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/thread-members/@me",
    .major = .channel,
};
pub const remove_member = routes.Route{
    .method = .DELETE,
    .template = "/channels/{}/thread-members/{}",
    .major = .channel,
};
pub const list_members = routes.Route{
    .method = .GET,
    .template = "/channels/{}/thread-members",
    .major = .channel,
};
pub const get_member = routes.Route{
    .method = .GET,
    .template = "/channels/{}/thread-members/{}",
    .major = .channel,
};
pub const archived_private = routes.Route{
    .method = .GET,
    .template = "/channels/{}/threads/archived/private",
    .major = .channel,
};
pub const archived_public = routes.Route{
    .method = .GET,
    .template = "/channels/{}/threads/archived/public",
    .major = .channel,
};
pub const search = routes.Route{
    .method = .GET,
    .template = "/channels/{}/threads/search",
    .major = .channel,
};
pub const my_archived_private = routes.Route{
    .method = .GET,
    .template = "/channels/{}/users/@me/threads/archived/private",
    .major = .channel,
};

pub const MembersQuery = struct {
    with_member: ?bool = null,
    limit: ?u16 = null,
    after: ?Snowflake = null,
};

pub const MemberQuery = struct {
    with_member: ?bool = null,
};

pub const TagSetting = enum { match_all, match_some };

pub const ArchivedQuery = struct {
    before: ?[]const u8 = null,
    limit: ?u16 = null,
};

pub const SearchQuery = struct {
    name: ?[]const u8 = null,
    slop: ?u16 = null,
    min_id: ?Snowflake = null,
    max_id: ?Snowflake = null,
    tag: ?[]const u8 = null,
    tag_setting: ?TagSetting = null,
    archived: ?bool = null,
    sort_by: ?[]const u8 = null,
    sort_order: ?[]const u8 = null,
    limit: ?u16 = null,
    offset: ?u16 = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn membersPath(buffer: []u8, channel_id: Snowflake, query: MembersQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("thread-members");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.with_member) |value| try q.add("with_member", if (value) "true" else "false");
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.after) |value| {
        try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn memberPath(buffer: []u8, channel_id: Snowflake, user_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("thread-members");
    try appendId(&path, &id_buffer, user_id);
    return path.done();
}

pub fn memberQueryPath(
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
    query: MemberQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("thread-members");
    try appendId(&path, &id_buffer, user_id);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.with_member) |value| try q.add("with_member", if (value) "true" else "false");
    return path.done();
}

pub fn memberMePath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("thread-members");
    writer.writeAll("/@me") catch return error.PathTooLong;
    return path.done();
}

pub fn archivedPath(
    buffer: []u8,
    channel_id: Snowflake,
    private: bool,
    query: ArchivedQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("threads");
    try path.segment("archived");
    try path.segment(if (private) "private" else "public");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.before) |value| try q.add("before", value);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn myArchivedPath(buffer: []u8, channel_id: Snowflake, query: ArchivedQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("users");
    writer.writeAll("/@me/threads/archived/private") catch return error.PathTooLong;
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.before) |value| try q.add("before", value);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn searchPath(buffer: []u8, channel_id: Snowflake, query: SearchQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("threads");
    try path.segment("search");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.name) |value| try q.add("name", value);
    if (query.slop) |value| {
        try q.add("slop", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.min_id) |value| {
        try q.add("min_id", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.max_id) |value| {
        try q.add("max_id", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.tag) |value| try q.add("tag", value);
    if (query.tag_setting) |value| try q.add("tag_setting", @tagName(value));
    if (query.archived) |value| try q.add("archived", if (value) "true" else "false");
    if (query.sort_by) |value| try q.add("sort_by", value);
    if (query.sort_order) |value| try q.add("sort_order", value);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.offset) |value| {
        try q.add("offset", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn listMembers(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    query: MembersQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try membersPath(buffer, channel_id, query), .{}, .safe, .{});
}

pub fn getMember(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
    query: MemberQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try memberQueryPath(buffer, channel_id, user_id, query), .{}, .safe, .{});
}

pub fn removeSelf(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try memberMePath(buffer, channel_id), .{}, .idempotent, .{});
}

pub fn removeMember(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try memberPath(buffer, channel_id, user_id), .{}, .idempotent, .{});
}

pub fn listArchived(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    private: bool,
    query: ArchivedQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try archivedPath(buffer, channel_id, private, query), .{}, .safe, .{});
}

pub fn listMyArchived(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    query: ArchivedQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try myArchivedPath(buffer, channel_id, query), .{}, .safe, .{});
}

pub fn searchThreads(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    query: SearchQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try searchPath(buffer, channel_id, query), .{}, .safe, .{});
}

pub const active_guild_threads = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/threads/active",
    .major = .guild,
};
pub const thread_from_message = routes.Route{
    .method = .POST,
    .template = "/channels/{}/messages/{}/threads",
    .major = .channel,
};
pub const start_thread = routes.Route{
    .method = .POST,
    .template = "/channels/{}/threads",
    .major = .channel,
};
pub const join_thread = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/thread-members/@me",
    .major = .channel,
};
pub const add_thread_member = routes.Route{
    .method = .PUT,
    .template = "/channels/{}/thread-members/{}",
    .major = .channel,
};

pub fn guildActivePath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("threads");
    try path.segment("active");
    return path.done();
}

pub fn messageThreadsPath(
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("messages");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("threads");
    return path.done();
}

pub fn channelThreadsPath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("threads");
    return path.done();
}

pub fn getActiveGuildThreads(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildActivePath(buffer, guild_id), .{}, .safe, .{});
}

pub fn createFromMessage(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try messageThreadsPath(buffer, channel_id, message_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn startThread(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try channelThreadsPath(buffer, channel_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn join(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.PUT, try memberMePath(buffer, channel_id), .{}, .idempotent, .{});
}

pub fn addMember(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    user_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.PUT, try memberPath(buffer, channel_id, user_id), .{}, .idempotent, .{});
}
