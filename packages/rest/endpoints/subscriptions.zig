//! SKU subscription read endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const list_subscriptions = routes.Route{
    .method = .GET,
    .template = "/skus/{}/subscriptions",
    .major = .none,
};
pub const get_subscription = routes.Route{
    .method = .GET,
    .template = "/skus/{}/subscriptions/{}",
    .major = .none,
};

pub const Query = struct {
    before: ?Snowflake = null,
    after: ?Snowflake = null,
    limit: ?u16 = null,
    user_id: ?Snowflake = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn subscriptionsPath(buffer: []u8, sku_id: Snowflake, query: Query) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("skus");
    try appendId(&path, &id_buffer, sku_id);
    try path.segment("subscriptions");
    var query_builder = request.QueryBuilder{ .writer = &writer };
    if (query.before) |value| {
        try query_builder.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.after) |value| {
        try query_builder.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.limit) |value| {
        try query_builder.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.user_id) |value| {
        try query_builder.add("user_id", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn subscriptionPath(buffer: []u8, sku_id: Snowflake, subscription_id: Snowflake, query: Query) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("skus");
    try appendId(&path, &id_buffer, sku_id);
    try path.segment("subscriptions");
    try appendId(&path, &id_buffer, subscription_id);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.user_id) |value| {
        try q.add("user_id", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn listSubscriptions(
    client: *client_mod.Client,
    buffer: []u8,
    sku_id: Snowflake,
    query: Query,
) !client_mod.Response {
    return client.sendRetry(.GET, try subscriptionsPath(buffer, sku_id, query), .{}, .safe, .{});
}

pub fn getSubscription(
    client: *client_mod.Client,
    buffer: []u8,
    sku_id: Snowflake,
    subscription_id: Snowflake,
    query: Query,
) !client_mod.Response {
    return client.sendRetry(.GET, try subscriptionPath(buffer, sku_id, subscription_id, query), .{}, .safe, .{});
}
