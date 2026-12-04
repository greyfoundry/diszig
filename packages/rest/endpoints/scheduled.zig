//! Guild scheduled-event endpoints, including recurrence exceptions.

const std = @import("std");
const audit = @import("../audit.zig");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_event = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/scheduled-events/{}",
    .major = .guild,
};
pub const delete_exception = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/scheduled-events/{}/exceptions/{}",
    .major = .guild,
};
pub const list_events = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/scheduled-events",
    .major = .guild,
};
pub const get_event = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/scheduled-events/{}",
    .major = .guild,
};
pub const list_users = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/scheduled-events/{}/users",
    .major = .guild,
};
pub const user_counts = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/scheduled-events/{}/users/counts",
    .major = .guild,
};
pub const exception_users = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/scheduled-events/{}/{}/users",
    .major = .guild,
};
pub const patch_event = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/scheduled-events/{}",
    .major = .guild,
};

pub const ListQuery = struct {
    with_user_count: ?bool = null,
};

pub const EventQuery = struct {
    with_user_count: ?bool = null,
};

pub const CountsQuery = struct {
    guild_scheduled_event_exception_ids: ?[]const u8 = null,
};

pub const UsersQuery = struct {
    limit: ?u16 = null,
    with_member: ?bool = null,
    before: ?Snowflake = null,
    after: ?Snowflake = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn eventsPath(buffer: []u8, guild_id: Snowflake, query: ListQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.with_user_count) |value| try q.add("with_user_count", if (value) "true" else "false");
    return path.done();
}

pub fn eventPath(buffer: []u8, guild_id: Snowflake, event_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    return path.done();
}

pub fn eventQueryPath(
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    query: EventQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.with_user_count) |value| try q.add("with_user_count", if (value) "true" else "false");
    return path.done();
}

pub fn exceptionPath(
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    exception_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    try path.segment("exceptions");
    try appendId(&path, &id_buffer, exception_id);
    return path.done();
}

pub fn usersPath(
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    query: UsersQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    try path.segment("users");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.with_member) |value| try q.add("with_member", if (value) "true" else "false");
    if (query.before) |value| {
        try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.after) |value| {
        try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn countsPath(
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    query: CountsQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    try path.segment("users");
    try path.segment("counts");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.guild_scheduled_event_exception_ids) |value| {
        try q.add("guild_scheduled_event_exception_ids", value);
    }
    return path.done();
}

pub fn exceptionUsersPath(
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    exception_id: Snowflake,
    query: UsersQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    try appendId(&path, &id_buffer, exception_id);
    try path.segment("users");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.limit) |value| try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    if (query.with_member) |value| try q.add("with_member", if (value) "true" else "false");
    if (query.before) |value| try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    if (query.after) |value| try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    return path.done();
}

fn reasonHeader(buffer: []u8, reason: ?[]const u8) !?[]const u8 {
    const value = reason orelse return null;
    var writer = std.Io.Writer.fixed(buffer);
    audit.encode(&writer, value) catch return error.InvalidReason;
    return writer.buffered();
}

pub fn list(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake, query: ListQuery) !client_mod.Response {
    return client.sendRetry(.GET, try eventsPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn get(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    query: EventQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try eventQueryPath(buffer, guild_id, event_id, query), .{}, .safe, .{});
}

pub fn getUsers(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    query: UsersQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try usersPath(buffer, guild_id, event_id, query), .{}, .safe, .{});
}

pub fn getCounts(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    query: CountsQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try countsPath(buffer, guild_id, event_id, query), .{}, .safe, .{});
}

pub fn getExceptionUsers(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    exception_id: Snowflake,
    query: UsersQuery,
) !client_mod.Response {
    return client.sendRetry(
        .GET,
        try exceptionUsersPath(buffer, guild_id, event_id, exception_id, query),
        .{},
        .safe,
        .{},
    );
}

pub fn patch(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.PATCH, try eventPath(buffer, guild_id, event_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try eventPath(buffer, guild_id, event_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn delete(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.DELETE, try eventPath(buffer, guild_id, event_id), .{
            .extra_headers = &.{.{ .name = "X-Audit-Log-Reason", .value = value }},
        }, .idempotent, .{});
    }
    return client.sendRetry(.DELETE, try eventPath(buffer, guild_id, event_id), .{}, .idempotent, .{});
}

pub fn deleteException(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    exception_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .DELETE,
        try exceptionPath(buffer, guild_id, event_id, exception_id),
        .{},
        .idempotent,
        .{},
    );
}

pub const create_event = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/scheduled-events",
    .major = .guild,
};
pub const create_exception = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/scheduled-events/{}/exceptions",
    .major = .guild,
};
pub const patch_exception = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/scheduled-events/{}/exceptions/{}",
    .major = .guild,
};

pub fn exceptionsPath(buffer: []u8, guild_id: Snowflake, event_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("scheduled-events");
    try appendId(&path, &id_buffer, event_id);
    try path.segment("exceptions");
    return path.done();
}

pub fn createEvent(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    const encoded = try reasonHeader(&reason_buffer, reason);
    if (encoded) |value| {
        return client.sendRetry(.POST, try eventsPath(buffer, guild_id, .{}), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = value },
            },
        }, .non_idempotent, .{});
    }
    return client.sendRetry(.POST, try eventsPath(buffer, guild_id, .{}), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn createException(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try exceptionsPath(buffer, guild_id, event_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn patchException(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    event_id: Snowflake,
    exception_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(
        .PATCH,
        try exceptionPath(buffer, guild_id, event_id, exception_id),
        .{
            .body = json_body,
            .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
        },
        .idempotent,
        .{},
    );
}
