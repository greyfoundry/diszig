//! Scheduled-event wire models used by the scheduled-event Gateway events.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const guilds = @import("../models/guilds.zig");

pub const EntityType = json.InboundEnum(guilds.GuildScheduledEventEntityTypes);
pub const PrivacyLevel = json.InboundEnum(guilds.GuildScheduledEventPrivacyLevels);
pub const Status = json.InboundEnum(guilds.GuildScheduledEventStatuses);

/// Documented subset; entity metadata, creator, recurrence and exceptions stay
/// raw in this batch.
pub const ScheduledEvent = struct {
    id: Snowflake,
    guild_id: Snowflake,
    channel_id: ?Snowflake = null,
    name: []const u8,
    description: ?[]const u8 = null,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8 = null,
    privacy_level: PrivacyLevel,
    status: Status,
    entity_type: EntityType,
    entity_id: ?Snowflake = null,
    entity_metadata: ?std.json.Value = null,
    creator_id: ?Snowflake = null,
    creator: ?std.json.Value = null,
    user_count: ?i64 = null,
    image: ?[]const u8 = null,
    recurrence_rule: ?std.json.Value = null,
    guild_scheduled_event_exceptions: ?std.json.Value = null,
};

pub const UserAdd = struct {
    guild_scheduled_event_id: Snowflake,
    user_id: Snowflake,
    guild_id: Snowflake,
};

pub const UserRemove = UserAdd;

test "scheduled event parses typed enums and raw metadata" {
    var parsed = try std.json.parseFromSlice(ScheduledEvent, std.testing.allocator,
        \\{"id":"1","guild_id":"2","name":"Event","scheduled_start_time":"2026-01-01T00:00:00+00:00","privacy_level":2,"status":1,"entity_type":3,"entity_metadata":{"location":"Somewhere"},"user_count":10}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(guilds.GuildScheduledEventEntityTypes.external, parsed.value.entity_type.known().?);
    try std.testing.expectEqual(@as(i64, 10), parsed.value.user_count.?);
    try std.testing.expect(parsed.value.entity_metadata.?.object.get("location") != null);
}

test "scheduled user add/remove fields" {
    var parsed = try std.json.parseFromSlice(UserAdd, std.testing.allocator,
        \\{"guild_scheduled_event_id":"1","user_id":"2","guild_id":"3"}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u64, 2), parsed.value.user_id.toU64());
}
