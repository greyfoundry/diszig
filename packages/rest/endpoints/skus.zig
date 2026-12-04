//! Application SKU listing endpoint.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const list_skus = routes.Route{
    .method = .GET,
    .template = "/applications/{}/skus",
    .major = .none,
};

pub fn listSkusPath(buffer: []u8, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{application_id.toU64()}) catch return error.PathTooLong);
    try path.segment("skus");
    return path.done();
}

pub fn listSkus(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
) !client_mod.Response {
    const path = try listSkusPath(buffer, application_id);
    // The response is a raw SKU array. `Client.listSkus` owns typed projection
    // and treats 404 as an error rather than an empty list.
    return client.sendRetry(.GET, path, .{}, .safe, .{});
}
