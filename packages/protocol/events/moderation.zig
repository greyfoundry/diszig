//! Auto-moderation wire models used by the moderation Gateway events.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const shared = @import("../models/shared.zig");

pub const EventType = json.InboundEnum(shared.AutomodEventType);
pub const TriggerType = json.InboundEnum(shared.AutomodTriggerType);

/// Documented rule subset. Trigger metadata and actions stay raw because their
/// shape depends on the trigger/action type.
pub const Rule = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: []const u8,
    creator_id: Snowflake,
    event_type: EventType,
    trigger_type: TriggerType,
    trigger_metadata: std.json.Value,
    actions: []std.json.Value,
    enabled: bool,
    exempt_roles: []Snowflake,
    exempt_channels: []Snowflake,
};

pub const ActionExecution = struct {
    guild_id: Snowflake,
    /// Action object; raw because it varies by action type.
    action: std.json.Value,
    rule_id: Snowflake,
    rule_trigger_type: TriggerType,
    user_id: Snowflake,
    channel_id: ?Snowflake = null,
    message_id: ?Snowflake = null,
    alert_system_message_id: ?Snowflake = null,
    /// Requires the message-content intent.
    content: ?[]const u8 = null,
    matched_keyword: ?[]const u8 = null,
    matched_content: ?[]const u8 = null,
};

test "moderation rule and action execution parse" {
    var rule = try std.json.parseFromSlice(Rule, std.testing.allocator,
        \\{"id":"1","guild_id":"2","name":"r","creator_id":"3","event_type":1,"trigger_type":1,"trigger_metadata":{"keyword_filter":["bad"]},"actions":[{"type":1}],"enabled":true,"exempt_roles":[],"exempt_channels":["4"]}
    , .{ .ignore_unknown_fields = true });
    defer rule.deinit();
    try std.testing.expectEqual(shared.AutomodTriggerType.keyword, rule.value.trigger_type.known().?);
    try std.testing.expectEqual(@as(usize, 1), rule.value.exempt_channels.len);

    var execution = try std.json.parseFromSlice(ActionExecution, std.testing.allocator,
        \\{"guild_id":"1","action":{"type":1},"rule_id":"2","rule_trigger_type":1,"user_id":"3","channel_id":"4","message_id":"5","content":"bad words","matched_keyword":"bad"}
    , .{ .ignore_unknown_fields = true });
    defer execution.deinit();
    try std.testing.expectEqualStrings("bad", execution.value.matched_keyword.?);
}
