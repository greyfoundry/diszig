//! Typed auto-moderation Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.moderation;

pub const Rule = models.Rule;
pub const ActionExecution = models.ActionExecution;

pub const Event = union(enum) {
    rule_create: Rule,
    rule_update: Rule,
    rule_delete: Rule,
    action_execution: ActionExecution,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (std.mem.eql(u8, name, "AUTO_MODERATION_RULE_CREATE")) {
        return .{ .rule_create = try parseD(Rule, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "AUTO_MODERATION_RULE_UPDATE")) {
        return .{ .rule_update = try parseD(Rule, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "AUTO_MODERATION_RULE_DELETE")) {
        return .{ .rule_delete = try parseD(Rule, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "AUTO_MODERATION_ACTION_EXECUTION")) {
        return .{ .action_execution = try parseD(ActionExecution, allocator, envelope, max_bytes) };
    }
    return null;
}

fn parseD(
    comptime T: type,
    allocator: std.mem.Allocator,
    envelope: []const u8,
    max_bytes: usize,
) !T {
    if (envelope.len > max_bytes) return error.InputTooLarge;
    try protocol.json.checkDepth(envelope, 128);
    const Wire = struct { d: T };
    const wire = try std.json.parseFromSliceLeaky(Wire, allocator, envelope, .{
        .ignore_unknown_fields = true,
    });
    return wire.d;
}

test "moderation events decode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const created = (try decode(
        aa,
        "AUTO_MODERATION_RULE_CREATE",
        "{\"op\":0,\"t\":\"AUTO_MODERATION_RULE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"name\":\"r\",\"creator_id\":\"3\",\"event_type\":1,\"trigger_type\":1,\"trigger_metadata\":{},\"actions\":[],\"enabled\":true,\"exempt_roles\":[],\"exempt_channels\":[]}}",
        2048,
    )).?;
    try std.testing.expect(created == .rule_create);

    const executed = (try decode(
        aa,
        "AUTO_MODERATION_ACTION_EXECUTION",
        "{\"op\":0,\"t\":\"AUTO_MODERATION_ACTION_EXECUTION\",\"s\":2,\"d\":{\"guild_id\":\"1\",\"action\":{\"type\":1},\"rule_id\":\"2\",\"rule_trigger_type\":1,\"user_id\":\"3\"}}",
        1024,
    )).?;
    try std.testing.expect(executed == .action_execution);
}
