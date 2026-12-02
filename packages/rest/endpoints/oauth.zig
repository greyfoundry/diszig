//! OAuth2 read endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");

pub const get_current = routes.Route{ .method = .GET, .template = "/oauth2/@me", .major = .none, .auth = .bearer };
pub const get_application = routes.Route{
    .method = .GET,
    .template = "/oauth2/applications/@me",
    .major = .application,
    .auth = .bot,
};
pub const get_keys = routes.Route{ .method = .GET, .template = "/oauth2/keys", .major = .none, .auth = .none };
pub const get_userinfo = routes.Route{ .method = .GET, .template = "/oauth2/userinfo", .major = .none, .auth = .bearer };

fn literalPath(buffer: []u8, text: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    try path.literal(text);
    return path.done();
}

pub fn getCurrent(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try literalPath(buffer, "oauth2/@me"), .{}, .safe, .{});
}

pub fn getApplication(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try literalPath(buffer, "oauth2/applications/@me"), .{}, .safe, .{});
}

pub fn getKeys(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try literalPath(buffer, "oauth2/keys"), .{}, .safe, .{});
}

pub fn getUserinfo(client: *client_mod.Client, buffer: []u8) !client_mod.Response {
    return client.sendRetry(.GET, try literalPath(buffer, "oauth2/userinfo"), .{}, .safe, .{});
}

test "oauth paths keep @me literal" {
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("/oauth2/@me", try literalPath(&buffer, "oauth2/@me"));
}
