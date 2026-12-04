//! Auto-moderation wire contracts.
//!
//! Integer values follow the pinned Discord API documentation for the
//! auto-moderation rule object. The canonical enum declarations live in
//! `shared.zig` because audit-log, message and user models reuse them; this
//! module re-exports the same declarations so rule consumers have one import.
//!
//! Inbound event and trigger types are wrapped in `json.InboundEnum`: an
//! unknown future integer is retained (and `known()` returns null) instead of
//! failing the whole rule. Outbound code must use the strict enum types.

const std = @import("std");
const json = @import("../json.zig");
const shared = @import("shared.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;

/// Rule event type: 1 = `message_send`, 2 = `guild_member_join_or_update`.
pub const AutomodEventType = shared.AutomodEventType;

/// Rule trigger type: 1 = `keyword`, 3 = `ml_spam`, 4 = `default_keyword_list`,
/// 5 = `mention_spam`, 6 = `user_profile`.
pub const AutomodTriggerType = shared.AutomodTriggerType;

/// Action type: 1 = `block_message`, 2 = `flag_to_channel`,
/// 3 = `user_communication_disabled`, 4 = `quarantine_user`.
pub const AutomodActionType = shared.AutomodActionType;

/// Predefined keyword list: 1 = `profanity`, 2 = `sexual_content`,
/// 3 = `slurs`.
pub const AutomodKeywordPresetType = shared.AutomodKeywordPresetType;

/// One auto-moderation rule. `trigger_metadata` and `actions` stay as raw JSON
/// because their shape is a documented one-of selected by trigger/action type;
/// consumers that need typed fields must branch on the type first.
pub const AutoModerationRuleResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: []const u8,
    creator_id: Snowflake,
    /// Unknown values are retained; `known()` returns null.
    event_type: json.InboundEnum(AutomodEventType),
    /// Unknown values are retained; `known()` returns null.
    trigger_type: json.InboundEnum(AutomodTriggerType),
    /// Trigger-specific object. Null when the response omits it.
    trigger_metadata: ?std.json.Value = null,
    actions: []std.json.Value,
    enabled: bool,
    exempt_roles: []Snowflake,
    exempt_channels: []Snowflake,
};

test "automod enums keep documented integer values" {
    try std.testing.expectEqual(@as(i32, 1), @backingInt(AutomodEventType.message_send));
    try std.testing.expectEqual(@as(i32, 2), @backingInt(AutomodEventType.guild_member_join_or_update));
    try std.testing.expectEqual(@as(i32, 1), @backingInt(AutomodTriggerType.keyword));
    try std.testing.expectEqual(@as(i32, 5), @backingInt(AutomodTriggerType.mention_spam));
    try std.testing.expectEqual(@as(i32, 6), @backingInt(AutomodTriggerType.user_profile));
    try std.testing.expectEqual(@as(i32, 4), @backingInt(AutomodActionType.quarantine_user));
    try std.testing.expectEqual(@as(i32, 3), @backingInt(AutomodKeywordPresetType.slurs));
}

test "automod rule responses parse ids, raw branches and exemptions" {
    var parsed = try std.json.parseFromSlice(AutoModerationRuleResponse, std.testing.allocator,
        \\{"id":"20","guild_id":"1","name":"spam","creator_id":"2","event_type":1,
        \\"trigger_type":1,"trigger_metadata":{"keyword_filter":["bad"]},
        \\"actions":[{"type":1,"metadata":{}}],"enabled":true,
        \\"exempt_roles":["3"],"exempt_channels":["4"]}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();

    try std.testing.expectEqual(@as(u64, 20), parsed.value.id.toU64());
    try std.testing.expectEqual(@as(u64, 1), parsed.value.guild_id.toU64());
    try std.testing.expectEqual(@as(u64, 2), parsed.value.creator_id.toU64());
    try std.testing.expectEqual(AutomodEventType.message_send, parsed.value.event_type.known().?);
    try std.testing.expectEqual(AutomodTriggerType.keyword, parsed.value.trigger_type.known().?);
    try std.testing.expect(parsed.value.trigger_metadata != null);
    try std.testing.expectEqual(@as(usize, 1), parsed.value.actions.len);
    try std.testing.expect(parsed.value.enabled);
    try std.testing.expectEqual(@as(usize, 1), parsed.value.exempt_roles.len);
    try std.testing.expectEqual(@as(u64, 4), parsed.value.exempt_channels[0].toU64());
}

test "automod rule tolerates unknown types and absent trigger metadata" {
    var parsed = try std.json.parseFromSlice(AutoModerationRuleResponse, std.testing.allocator,
        \\{"id":"20","guild_id":"1","name":"future","creator_id":"2","event_type":99,
        \\"trigger_type":42,"actions":[],"enabled":false,
        \\"exempt_roles":[],"exempt_channels":[]}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();

    try std.testing.expectEqual(@as(?AutomodEventType, null), parsed.value.event_type.known());
    try std.testing.expectEqual(@as(?AutomodTriggerType, null), parsed.value.trigger_type.known());
    try std.testing.expect(parsed.value.trigger_metadata == null);
}
