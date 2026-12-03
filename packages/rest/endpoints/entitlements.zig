//! Application entitlement endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_entitlement = routes.Route{
    .method = .DELETE,
    .template = "/applications/{}/entitlements/{}",
    .major = .none,
};
pub const list_entitlements = routes.Route{
    .method = .GET,
    .template = "/applications/{}/entitlements",
    .major = .none,
};
pub const get_entitlement = routes.Route{
    .method = .GET,
    .template = "/applications/{}/entitlements/{}",
    .major = .none,
};
pub const list_user_entitlements = routes.Route{
    .method = .GET,
    .template = "/users/@me/applications/{}/entitlements",
    .major = .none,
    .auth = .bearer,
};
pub const create_entitlement = routes.Route{
    .method = .POST,
    .template = "/applications/{}/entitlements",
    .major = .none,
};
pub const consume_entitlement = routes.Route{
    .method = .POST,
    .template = "/applications/{}/entitlements/{}/consume",
    .major = .none,
};

pub const Query = struct {
    sku_ids: ?[]const u8 = null,
    exclude_ended: ?bool = null,
    exclude_deleted: ?bool = null,
    only_active: ?bool = null,
    before: ?Snowflake = null,
    after: ?Snowflake = null,
    limit: ?u16 = null,
    guild_id: ?Snowflake = null,
    user_id: ?Snowflake = null,
    exclude_consumed: ?bool = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

fn appendQuery(writer: *std.Io.Writer, query: Query, include_consumed: bool) !void {
    var q = request.QueryBuilder{ .writer = writer };
    var id_buffer: [20]u8 = undefined;
    if (query.sku_ids) |value| try q.add("sku_ids", value);
    if (query.exclude_ended) |value| try q.add("exclude_ended", if (value) "true" else "false");
    if (query.exclude_deleted) |value| try q.add("exclude_deleted", if (value) "true" else "false");
    if (query.only_active) |value| try q.add("only_active", if (value) "true" else "false");
    if (query.before) |value| {
        try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.after) |value| {
        try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.guild_id) |value| {
        try q.add("guild_id", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.user_id) |value| {
        try q.add("user_id", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (include_consumed) {
        if (query.exclude_consumed) |value| try q.add("exclude_consumed", if (value) "true" else "false");
    }
}

pub fn entitlementsPath(buffer: []u8, application_id: Snowflake, query: Query) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("entitlements");
    try appendQuery(&writer, query, false);
    return path.done();
}

pub fn entitlementPath(
    buffer: []u8,
    application_id: Snowflake,
    entitlement_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("entitlements");
    try appendId(&path, &id_buffer, entitlement_id);
    return path.done();
}

pub fn consumePath(
    buffer: []u8,
    application_id: Snowflake,
    entitlement_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("entitlements");
    try appendId(&path, &id_buffer, entitlement_id);
    try path.segment("consume");
    return path.done();
}

pub fn userEntitlementsPath(
    buffer: []u8,
    application_id: Snowflake,
    query: Query,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.literal("users/@me/applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("entitlements");
    try appendQuery(&writer, query, true);
    return path.done();
}

pub fn list(client: *client_mod.Client, buffer: []u8, application_id: Snowflake, query: Query) !client_mod.Response {
    return client.sendRetry(.GET, try entitlementsPath(buffer, application_id, query), .{}, .safe, .{});
}

pub fn get(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    entitlement_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .GET,
        try entitlementPath(buffer, application_id, entitlement_id),
        .{},
        .safe,
        .{},
    );
}

pub fn listForUser(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    query: Query,
) !client_mod.Response {
    return client.sendRetry(.GET, try userEntitlementsPath(buffer, application_id, query), .{}, .safe, .{});
}

pub fn create(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try entitlementsPath(buffer, application_id, .{}), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

pub fn consume(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    entitlement_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .POST,
        try consumePath(buffer, application_id, entitlement_id),
        .{},
        .non_idempotent,
        .{},
    );
}

pub fn delete(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    entitlement_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(
        .DELETE,
        try entitlementPath(buffer, application_id, entitlement_id),
        .{},
        .idempotent,
        .{},
    );
}
