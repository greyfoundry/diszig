//! Stage instance endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const create_stage = routes.Route{ .method = .POST, .template = "/stage-instances", .major = .none };
pub const get_stage = routes.Route{
    .method = .GET,
    .template = "/stage-instances/{}",
    .major = .channel,
};
pub const update_stage = routes.Route{
    .method = .PATCH,
    .template = "/stage-instances/{}",
    .major = .channel,
};
pub const delete_stage = routes.Route{
    .method = .DELETE,
    .template = "/stage-instances/{}",
    .major = .channel,
};

pub fn stagePath(buffer: []u8, channel_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("stage-instances");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{channel_id.toU64()}) catch return error.PathTooLong);
    return path.done();
}

pub fn createStage(client: *client_mod.Client, buffer: []u8, json_body: []const u8) !client_mod.Response {
    return client.sendRetry(.POST, try stagePathCreate(buffer), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .non_idempotent, .{});
}

fn stagePathCreate(buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("stage-instances");
    return path.done();
}

pub fn getStage(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try stagePath(buffer, channel_id), .{}, .safe, .{});
}

pub fn updateStage(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try stagePath(buffer, channel_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteStage(client: *client_mod.Client, buffer: []u8, channel_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try stagePath(buffer, channel_id), .{}, .idempotent, .{});
}
