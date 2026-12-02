//! Gateway discovery endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");

pub const get_gateway = routes.Route{ .method = .GET, .template = "/gateway", .major = .none, .auth = .none };
pub const get_gateway_bot = routes.Route{ .method = .GET, .template = "/gateway/bot", .major = .none, .auth = .bot };

pub fn gatewayPath(buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("gateway");
    return path.done();
}

pub fn gatewayBotPath(buffer: []u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal("gateway/bot");
    return path.done();
}

pub fn getGateway(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try gatewayPath(buffer), .{}, .safe, .{});
}

pub fn getGatewayBot(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try gatewayBotPath(buffer), .{}, .safe, .{});
}
