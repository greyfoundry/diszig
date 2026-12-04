//! Guild read/integration/preview/prune endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const delete_guild = routes.Route{ .method = .DELETE, .template = "/guilds/{}", .major = .guild };
pub const delete_integration = routes.Route{
    .method = .DELETE,
    .template = "/guilds/{}/integrations/{}",
    .major = .guild,
};
pub const get_guild = routes.Route{ .method = .GET, .template = "/guilds/{}", .major = .guild };
pub const get_channels = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/channels",
    .major = .guild,
};
pub const get_integrations = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/integrations",
    .major = .guild,
};
pub const get_welcome = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/new-member-welcome",
    .major = .guild,
};
pub const get_onboarding = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/onboarding",
    .major = .guild,
};
pub const get_preview = routes.Route{ .method = .GET, .template = "/guilds/{}/preview", .major = .guild };
pub const get_prune = routes.Route{ .method = .GET, .template = "/guilds/{}/prune", .major = .guild };

pub const PruneQuery = struct {
    days: ?u16 = null,
    include_roles: ?[]const u8 = null,
    compute_prune_count: ?bool = null,
};

pub const GuildQuery = struct {
    with_counts: ?bool = null,
};

pub const WidgetStyle = enum { shield, banner1, banner2, banner3, banner4 };

pub const WidgetPngQuery = struct {
    style: ?WidgetStyle = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn guildPath(buffer: []u8, guild_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    return path.done();
}

pub fn guildQueryPath(buffer: []u8, guild_id: Snowflake, query: GuildQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.with_counts) |value| try q.add("with_counts", if (value) "true" else "false");
    return path.done();
}

pub fn widgetPngPath(buffer: []u8, guild_id: Snowflake, query: WidgetPngQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("widget.png");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.style) |value| try q.add("style", @tagName(value));
    return path.done();
}

pub fn guildSubPath(buffer: []u8, guild_id: Snowflake, leaf: []const u8) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment(leaf);
    return path.done();
}

pub fn integrationPath(buffer: []u8, guild_id: Snowflake, integration_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("integrations");
    try appendId(&path, &id_buffer, integration_id);
    return path.done();
}

pub fn prunePath(buffer: []u8, guild_id: Snowflake, query: PruneQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("prune");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.days) |days| try q.add("days", std.fmt.bufPrint(&id_buffer, "{d}", .{days}) catch return error.PathTooLong);
    if (query.include_roles) |roles| try q.add("include_roles", roles);
    if (query.compute_prune_count) |value| try q.add("compute_prune_count", if (value) "true" else "false");
    return path.done();
}

pub fn getGuild(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: GuildQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try guildQueryPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn getChannels(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "channels"), .{}, .safe, .{});
}

pub fn getIntegrations(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "integrations"), .{}, .safe, .{});
}

pub fn deleteIntegration(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    integration_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.DELETE, try integrationPath(buffer, guild_id, integration_id), .{}, .idempotent, .{});
}

/// Deletes a guild. Discord restricts this to guilds owned by the bot. The
/// operation is not replayed after an ambiguous transport failure even though
/// a repeated delete normally settles at 404.
pub fn deleteGuild(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.DELETE, try guildPath(buffer, guild_id), .{}, .non_idempotent, .{});
}

pub fn getWelcome(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "new-member-welcome"), .{}, .safe, .{});
}

pub fn getOnboarding(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "onboarding"), .{}, .safe, .{});
}

pub fn getPreview(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "preview"), .{}, .safe, .{});
}

pub fn getPrune(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: PruneQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try prunePath(buffer, guild_id, query), .{}, .safe, .{});
}

pub const get_regions = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/regions",
    .major = .guild,
};
pub const get_requests = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/requests",
    .major = .guild,
};
pub const get_vanity = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/vanity-url",
    .major = .guild,
};
pub const get_welcome_screen = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/welcome-screen",
    .major = .guild,
};
pub const get_widget = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/widget",
    .major = .guild,
};
pub const get_widget_json = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/widget.json",
    .major = .guild,
    .auth = .none,
};
pub const get_widget_png = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/widget.png",
    .major = .guild,
    .auth = .none,
};
pub const patch_guild = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}",
    .major = .guild,
};
pub const update_request = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/requests/{}",
    .major = .guild,
};
pub const update_channels = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/channels",
    .major = .guild,
};
pub const create_channel = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/channels",
    .major = .guild,
};
pub const patch_welcome_screen = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/welcome-screen",
    .major = .guild,
};
pub const patch_widget = routes.Route{
    .method = .PATCH,
    .template = "/guilds/{}/widget",
    .major = .guild,
};
pub const begin_prune = routes.Route{
    .method = .POST,
    .template = "/guilds/{}/prune",
    .major = .guild,
};
pub const incident_actions = routes.Route{
    .method = .PUT,
    .template = "/guilds/{}/incident-actions",
    .major = .guild,
};
pub const put_onboarding = routes.Route{
    .method = .PUT,
    .template = "/guilds/{}/onboarding",
    .major = .guild,
};

pub const RequestQuery = struct {
    status: ?[]const u8 = null,
    limit: ?u16 = null,
    before: ?Snowflake = null,
    after: ?Snowflake = null,
};

pub fn requestsPath(buffer: []u8, guild_id: Snowflake, query: RequestQuery) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("requests");
    var q = request.QueryBuilder{ .writer = &writer };
    if (query.status) |value| try q.add("status", value);
    if (query.limit) |value| {
        try q.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong);
    }
    if (query.before) |value| {
        try q.add("before", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    if (query.after) |value| {
        try q.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn getRegions(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "regions"), .{}, .safe, .{});
}

pub fn getRequests(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: RequestQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try requestsPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn getVanity(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "vanity-url"), .{}, .safe, .{});
}

pub fn getWelcomeScreen(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "welcome-screen"), .{}, .safe, .{});
}

pub fn getWidget(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "widget"), .{}, .safe, .{});
}

pub fn getWidgetJson(client: *client_mod.Client, buffer: []u8, guild_id: Snowflake) !client_mod.Response {
    return client.sendRetry(.GET, try guildSubPath(buffer, guild_id, "widget.json"), .{}, .safe, .{});
}

pub fn getWidgetPng(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    query: WidgetPngQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try widgetPngPath(buffer, guild_id, query), .{}, .safe, .{});
}

pub fn updateGuild(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var reason_buffer: [768]u8 = undefined;
    if (reason) |value| {
        var writer = std.Io.Writer.fixed(&reason_buffer);
        @import("../audit.zig").encode(&writer, value) catch return error.InvalidReason;
        return client.sendRetry(.PATCH, try guildPath(buffer, guild_id), .{
            .body = json_body,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "X-Audit-Log-Reason", .value = writer.buffered() },
            },
        }, .idempotent, .{});
    }
    return client.sendRetry(.PATCH, try guildPath(buffer, guild_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

fn appendReasonHeader(
    headers: []std.http.Header,
    buffer: []u8,
    reason: ?[]const u8,
) ![]const std.http.Header {
    const value = reason orelse return headers;
    var writer = std.Io.Writer.fixed(buffer);
    @import("../audit.zig").encode(&writer, value) catch return error.InvalidReason;
    headers[1] = .{ .name = "X-Audit-Log-Reason", .value = writer.buffered() };
    return headers[0..2];
}

pub fn requestsItemPath(
    buffer: []u8,
    guild_id: Snowflake,
    request_id: Snowflake,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try appendId(&path, &id_buffer, guild_id);
    try path.segment("requests");
    try appendId(&path, &id_buffer, request_id);
    return path.done();
}

pub fn updateChannelPositions(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "", .value = "" },
    };
    var reason_buffer: [768]u8 = undefined;
    const chosen = try appendReasonHeader(&headers, &reason_buffer, reason);
    return client.sendRetry(.PATCH, try guildSubPath(buffer, guild_id, "channels"), .{
        .body = json_body,
        .extra_headers = chosen,
    }, .idempotent, .{});
}

pub fn createChannel(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "", .value = "" },
    };
    var reason_buffer: [768]u8 = undefined;
    const chosen = try appendReasonHeader(&headers, &reason_buffer, reason);
    return client.sendRetry(.POST, try guildSubPath(buffer, guild_id, "channels"), .{
        .body = json_body,
        .extra_headers = chosen,
    }, .non_idempotent, .{});
}

pub fn updateJoinRequest(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    request_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try requestsItemPath(buffer, guild_id, request_id), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn patchWelcomeScreen(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PATCH, try guildSubPath(buffer, guild_id, "welcome-screen"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn patchWidget(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "", .value = "" },
    };
    var reason_buffer: [768]u8 = undefined;
    const chosen = try appendReasonHeader(&headers, &reason_buffer, reason);
    return client.sendRetry(.PATCH, try guildSubPath(buffer, guild_id, "widget"), .{
        .body = json_body,
        .extra_headers = chosen,
    }, .idempotent, .{});
}

pub fn beginPrune(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
    reason: ?[]const u8,
) !client_mod.Response {
    var headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "", .value = "" },
    };
    var reason_buffer: [768]u8 = undefined;
    const chosen = try appendReasonHeader(&headers, &reason_buffer, reason);
    return client.sendRetry(.POST, try guildSubPath(buffer, guild_id, "prune"), .{
        .body = json_body,
        .extra_headers = chosen,
    }, .non_idempotent, .{});
}

pub fn incidentActions(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try guildSubPath(buffer, guild_id, "incident-actions"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}

pub fn putOnboarding(
    client: *client_mod.Client,
    buffer: []u8,
    guild_id: Snowflake,
    json_body: []const u8,
) !client_mod.Response {
    return client.sendRetry(.PUT, try guildSubPath(buffer, guild_id, "onboarding"), .{
        .body = json_body,
        .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
    }, .idempotent, .{});
}
