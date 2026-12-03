//! Guild audit-log read endpoint with typed response parsing.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;
const models = protocol.models;

pub const get_audit_log = routes.Route{
    .method = .GET,
    .template = "/guilds/{}/audit-logs",
    .major = .guild,
};

pub const Query = struct {
    user_id: ?Snowflake = null,
    target_id: ?Snowflake = null,
    action_type: ?u16 = null,
    before: ?Snowflake = null,
    after: ?Snowflake = null,
    limit: ?u16 = null,
};

pub fn auditLogPath(buffer: []u8, guild_id: Snowflake, query: Query) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("guilds");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{guild_id.toU64()}) catch return error.PathTooLong);
    try path.segment("audit-logs");

    var query_builder = request.QueryBuilder{ .writer = &writer };
    if (query.user_id) |id| {
        const text = std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong;
        try query_builder.add("user_id", text);
    }
    if (query.target_id) |id| {
        const text = std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong;
        try query_builder.add("target_id", text);
    }
    if (query.action_type) |value| {
        const text = std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong;
        try query_builder.add("action_type", text);
    }
    if (query.before) |id| {
        const text = std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong;
        try query_builder.add("before", text);
    }
    if (query.after) |id| {
        const text = std.fmt.bufPrint(&id_buffer, "{d}", .{id.toU64()}) catch return error.PathTooLong;
        try query_builder.add("after", text);
    }
    if (query.limit) |value| {
        const text = std.fmt.bufPrint(&id_buffer, "{d}", .{value}) catch return error.PathTooLong;
        try query_builder.add("limit", text);
    }
    return path.done();
}

pub const Result = struct {
    arena: std.heap.ArenaAllocator,
    value: models.guilds.GuildAuditLogResponse,

    pub fn deinit(self: *Result) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub fn getAuditLog(
    client: *client_mod.Client,
    allocator: std.mem.Allocator,
    buffer: []u8,
    guild_id: Snowflake,
    query: Query,
) !Result {
    const path = try auditLogPath(buffer, guild_id, query);
    var response = try client.sendRetry(.GET, path, .{}, .safe, .{});
    defer response.deinit();

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const value = std.json.parseFromSliceLeaky(
        models.guilds.GuildAuditLogResponse,
        arena.allocator(),
        response.body,
        .{ .ignore_unknown_fields = true },
    ) catch return error.InvalidResponse;
    return .{ .arena = arena, .value = value };
}
