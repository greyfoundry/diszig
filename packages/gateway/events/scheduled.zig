//! Typed scheduled-event Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.scheduled;

pub const ScheduledEvent = models.ScheduledEvent;
pub const UserAdd = models.UserAdd;
pub const UserRemove = models.UserRemove;

pub const Event = union(enum) {
    create: ScheduledEvent,
    update: ScheduledEvent,
    delete: ScheduledEvent,
    user_add: UserAdd,
    user_remove: UserRemove,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (std.mem.eql(u8, name, "GUILD_SCHEDULED_EVENT_CREATE")) {
        return .{ .create = try parseD(ScheduledEvent, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SCHEDULED_EVENT_UPDATE")) {
        return .{ .update = try parseD(ScheduledEvent, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SCHEDULED_EVENT_DELETE")) {
        return .{ .delete = try parseD(ScheduledEvent, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SCHEDULED_EVENT_USER_ADD")) {
        return .{ .user_add = try parseD(UserAdd, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SCHEDULED_EVENT_USER_REMOVE")) {
        return .{ .user_remove = try parseD(UserRemove, allocator, envelope, max_bytes) };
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

test "scheduled events decode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const created = (try decode(
        aa,
        "GUILD_SCHEDULED_EVENT_CREATE",
        "{\"op\":0,\"t\":\"GUILD_SCHEDULED_EVENT_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"name\":\"E\",\"scheduled_start_time\":\"2026-01-01T00:00:00+00:00\",\"privacy_level\":2,\"status\":1,\"entity_type\":3}}",
        2048,
    )).?;
    try std.testing.expect(created == .create);

    const added = (try decode(
        aa,
        "GUILD_SCHEDULED_EVENT_USER_ADD",
        "{\"op\":0,\"t\":\"GUILD_SCHEDULED_EVENT_USER_ADD\",\"s\":2,\"d\":{\"guild_scheduled_event_id\":\"1\",\"user_id\":\"2\",\"guild_id\":\"3\"}}",
        1024,
    )).?;
    try std.testing.expect(added == .user_add);
}
