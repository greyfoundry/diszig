//! Application identity and game-profile endpoints.
//!
//! These operations are documented in prose only (no OpenAPI schema refs), so
//! the typed surface is the request path/route contract; responses are returned
//! as bounded `rest.Client.Response` bodies for caller parsing. All calls go
//! through the shared retry/scheduler and never infer credentials.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const retry = @import("../retry.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const get_identity = routes.Route{
    .method = .GET,
    .template = "/applications/{}/application-identities/{}/{}",
    .major = .application,
};
pub const get_profile = routes.Route{
    .method = .GET,
    .template = "/applications/{}/users/{}/identities/{}/profile",
    .major = .application,
};
pub const get_user_identity = routes.Route{
    .method = .GET,
    .template = "/users/{}/application-identities/{}",
    .major = .application,
};
pub const update_profile = routes.Route{
    .method = .PATCH,
    .template = "/applications/{}/users/{}/identities/{}/profile",
    .major = .application,
};
pub const delete_identity = routes.Route{
    .method = .POST,
    .template = "/users/{}/application-identities/{}/{}/{}/delete",
    .major = .application,
};

fn idText(buffer: []u8, id: Snowflake) ![]const u8 {
    return std.fmt.bufPrint(buffer, "{d}", .{id.toU64()}) catch error.PathTooLong;
}

pub fn getIdentityPath(
    buffer: []u8,
    application_id: Snowflake,
    provider_type: []const u8,
    provider_issued_user_id: []const u8,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try idText(&id_buffer, application_id));
    try path.segment("application-identities");
    try path.segment(provider_type);
    try path.segment(provider_issued_user_id);
    return path.done();
}

pub fn getProfilePath(
    buffer: []u8,
    application_id: Snowflake,
    user_id: Snowflake,
    provider_issued_user_id: []const u8,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("applications");
    try path.segment(try idText(&id_buffer, application_id));
    try path.segment("users");
    try path.segment(try idText(&id_buffer, user_id));
    try path.segment("identities");
    try path.segment(provider_issued_user_id);
    try path.segment("profile");
    return path.done();
}

pub fn getUserIdentityPath(buffer: []u8, user_id: Snowflake, application_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("users");
    try path.segment(try idText(&id_buffer, user_id));
    try path.segment("application-identities");
    try path.segment(try idText(&id_buffer, application_id));
    return path.done();
}

pub fn deleteIdentityPath(
    buffer: []u8,
    user_id: Snowflake,
    application_id: Snowflake,
    provider_type: []const u8,
    provider_issued_user_id: []const u8,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("users");
    try path.segment(try idText(&id_buffer, user_id));
    try path.segment("application-identities");
    try path.segment(try idText(&id_buffer, application_id));
    try path.segment(provider_type);
    try path.segment(provider_issued_user_id);
    try path.segment("delete");
    return path.done();
}

pub fn getIdentity(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    provider_type: []const u8,
    provider_issued_user_id: []const u8,
) !client_mod.Response {
    const path = try getIdentityPath(buffer, application_id, provider_type, provider_issued_user_id);
    return client.sendRetry(.GET, path, .{}, .safe, .{});
}

pub fn getProfile(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    user_id: Snowflake,
    provider_issued_user_id: []const u8,
) !client_mod.Response {
    const path = try getProfilePath(buffer, application_id, user_id, provider_issued_user_id);
    return client.sendRetry(.GET, path, .{}, .safe, .{});
}

pub fn getUserIdentity(
    client: *client_mod.Client,
    buffer: []u8,
    user_id: Snowflake,
    application_id: Snowflake,
) !client_mod.Response {
    const path = try getUserIdentityPath(buffer, user_id, application_id);
    return client.sendRetry(.GET, path, .{}, .safe, .{});
}

pub fn updateProfile(
    client: *client_mod.Client,
    buffer: []u8,
    application_id: Snowflake,
    user_id: Snowflake,
    provider_issued_user_id: []const u8,
    json_body: []const u8,
) !client_mod.Response {
    const path = try getProfilePath(buffer, application_id, user_id, provider_issued_user_id);
    return client.sendRetry(.PATCH, path, .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn deleteIdentity(
    client: *client_mod.Client,
    buffer: []u8,
    user_id: Snowflake,
    application_id: Snowflake,
    provider_type: []const u8,
    provider_issued_user_id: []const u8,
) !client_mod.Response {
    const path = try deleteIdentityPath(
        buffer,
        user_id,
        application_id,
        provider_type,
        provider_issued_user_id,
    );
    return client.sendRetry(.POST, path, .{}, .idempotent, .{});
}
