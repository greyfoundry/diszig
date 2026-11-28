//! Auto-moderation Gateway batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "moderation events decode through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const created = try events.decode(
        arena.allocator(),
        "AUTO_MODERATION_RULE_CREATE",
        1,
        "{\"op\":0,\"t\":\"AUTO_MODERATION_RULE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"name\":\"r\",\"creator_id\":\"3\",\"event_type\":1,\"trigger_type\":1,\"trigger_metadata\":{},\"actions\":[],\"enabled\":true,\"exempt_roles\":[],\"exempt_channels\":[]}}",
        2048,
    );
    try std.testing.expect(created == .auto_moderation_rule_create);
    try std.testing.expectEqualStrings("r", created.auto_moderation_rule_create.name);

    const executed = try events.decode(
        arena.allocator(),
        "AUTO_MODERATION_ACTION_EXECUTION",
        2,
        "{\"op\":0,\"t\":\"AUTO_MODERATION_ACTION_EXECUTION\",\"s\":2,\"d\":{\"guild_id\":\"1\",\"action\":{\"type\":1},\"rule_id\":\"2\",\"rule_trigger_type\":1,\"user_id\":\"3\",\"matched_keyword\":\"bad\"}}",
        1024,
    );
    try std.testing.expect(executed == .auto_moderation_action_execution);
    try std.testing.expectEqualStrings("bad", executed.auto_moderation_action_execution.matched_keyword.?);
}

test "unknown moderation-like names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "AUTO_MODERATION_FUTURE",
        3,
        "{\"op\":0,\"t\":\"AUTO_MODERATION_FUTURE\",\"s\":3,\"d\":{}}",
        256,
    );
    try std.testing.expect(event == .raw);
}
