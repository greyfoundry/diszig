//! Scheduled-event Gateway batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "scheduled events decode through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const created = try events.decode(
        arena.allocator(),
        "GUILD_SCHEDULED_EVENT_CREATE",
        1,
        "{\"op\":0,\"t\":\"GUILD_SCHEDULED_EVENT_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"name\":\"E\",\"scheduled_start_time\":\"2026-01-01T00:00:00+00:00\",\"privacy_level\":2,\"status\":1,\"entity_type\":3}}",
        2048,
    );
    try std.testing.expect(created == .guild_scheduled_event_create);
    try std.testing.expectEqualStrings("E", created.guild_scheduled_event_create.name);

    const removed = try events.decode(
        arena.allocator(),
        "GUILD_SCHEDULED_EVENT_USER_REMOVE",
        2,
        "{\"op\":0,\"t\":\"GUILD_SCHEDULED_EVENT_USER_REMOVE\",\"s\":2,\"d\":{\"guild_scheduled_event_id\":\"1\",\"user_id\":\"2\",\"guild_id\":\"3\"}}",
        1024,
    );
    try std.testing.expect(removed == .guild_scheduled_event_user_remove);
}

test "unknown scheduled-like names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "GUILD_SCHEDULED_EVENT_FUTURE",
        3,
        "{\"op\":0,\"t\":\"GUILD_SCHEDULED_EVENT_FUTURE\",\"s\":3,\"d\":{}}",
        512,
    );
    try std.testing.expect(event == .raw);
}
