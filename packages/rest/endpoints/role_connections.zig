//! Application role-connection metadata and current-user role endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_user_connection = routes.Route{
    .method = .DELETE,
    .template = "/users/@me/applications/{}/role-connection",
    .major = .application,
    .auth = .bearer,
};
pub const get_metadata = routes.Route{
    .method = .GET,
    .template = "/applications/{}/role-connections/metadata",
    .major = .application,
};
pub const get_user_connection = routes.Route{
    .method = .GET,
    .template = "/users/@me/applications/{}/role-connection",
    .major = .application,
    .auth = .bearer,
};
pub const put_metadata = routes.Route{
    .method = .PUT,
    .template = "/applications/{}/role-connections/metadata",
    .major = .application,
};
pub const put_user_connection = routes.Route{
    .method = .PUT,
    .template = "/users/@me/applications/{}/role-connection",
    .major = .application,
    .auth = .bearer,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn metadataPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("role-connections");
    try path.segment("metadata");
    return path.done();
}

pub fn userConnectionPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.literal("users/@me/applications");
    try appendId(&path, &id_buffer, application_id);
    try path.segment("role-connection");
    return path.done();
}

pub fn getMetadata(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try metadataPath(buffer, application_id), .{}, .safe, .{});
}

pub fn putMetadata(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try metadataPath(buffer, application_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn getUserConnection(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.GET, try userConnectionPath(buffer, application_id), .{}, .safe, .{});
}

pub fn putUserConnection(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try userConnectionPath(buffer, application_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteUserConnection(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try userConnectionPath(buffer, application_id), .{}, .idempotent, .{});
}
