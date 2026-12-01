//! Application endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const get_current = routes.Route{ .method = .GET, .template = "/applications/@me", .major = .application };
pub const get_application = routes.Route{ .method = .GET, .template = "/applications/{}", .major = .application };
pub const get_activity_instance = routes.Route{
    .method = .GET,
    .template = "/applications/{}/activity-instances/{}",
    .major = .application,
};
pub const update_current = routes.Route{ .method = .PATCH, .template = "/applications/@me", .major = .application };
pub const update_application = routes.Route{ .method = .PATCH, .template = "/applications/{}", .major = .application };
pub const create_attachment = routes.Route{
    .method = .POST,
    .template = "/applications/{}/attachment",
    .major = .application,
};

fn idText(buffer: []u8, id: Snowflake) ![]const u8 {
    return std.fmt.bufPrint(buffer, "{d}", .{id.toU64()}) catch error.PathTooLong;
}

pub fn currentPath(buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("applications/@me");
    return path.done();
}

pub fn applicationPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try idText(&id_buffer, application_id));
    return path.done();
}

pub fn activityInstancePath(buffer: []u8, application_id: Snowflake, instance_id: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try idText(&id_buffer, application_id));
    try path.segment("activity-instances");
    try path.segment(instance_id);
    return path.done();
}

pub fn attachmentPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try idText(&id_buffer, application_id));
    try path.segment("attachment");
    return path.done();
}

pub fn getCurrent(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try currentPath(buffer), .{}, .safe, .{});
}

pub fn getApplication(client: *client_mod.Client, buffer: []u8, id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try applicationPath(buffer, id), .{}, .safe, .{});
}

pub fn getActivityInstance(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    instance_id: []const u8,
) !client_mod.Response {
    return client.sendRetry(.GET, try activityInstancePath(buffer, application_id, instance_id), .{}, .safe, .{});
}

pub fn updateCurrent(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.PATCH, try currentPath(buffer), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn updateApplication(
    client: *client_mod.Client,
    buffer: []u8,
    id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try applicationPath(buffer, id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn createAttachment(
    client: *client_mod.Client,
    buffer: []u8,
    id: Snowflake,
    body: []const u8,
    content_type: []const u8,
) !client_mod.Response {
    return client.sendRetry(.POST, try attachmentPath(buffer, id), .{
        .body = body,
        .extra_headers = &.{.{ .name = "content-type", .value = content_type }},
    }, .non_idempotent, .{});
}
