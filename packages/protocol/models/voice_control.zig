//! Voice Control wire contracts, dependency layer 0, batch 1.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const shared = @import("shared.zig");
const users = @import("users.zig");
const resources = @import("resources.zig");

/// Target metadata for a stage-instance entity. The pinned schema defines no
/// properties, so the struct is a marker with room for additive fields later.
pub const EntityMetadataStageInstance = struct {};

/// Response variant of `EntityMetadataStageInstance`; also currently empty.
pub const EntityMetadataStageInstanceResponse = struct {};

/// Target metadata for a voice entity. The pinned schema defines no properties.
pub const EntityMetadataVoice = struct {};

/// Response variant of `EntityMetadataVoice`; also currently empty.
pub const EntityMetadataVoiceResponse = struct {};

pub const StageInstancesPrivacyLevels = enum(u8) {
    /// Public is retained for compatibility but is deprecated by Discord.
    public = 1,
    guild_only = 2,
};

pub const InboundStageInstancesPrivacyLevels = json.InboundEnum(StageInstancesPrivacyLevels);

pub const VoiceRegionResponse = struct {
    id: []const u8,
    name: []const u8,
    custom: bool,
    deprecated: bool,
    optimal: bool,
};

test "voice control enum values" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(StageInstancesPrivacyLevels.public));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(StageInstancesPrivacyLevels.guild_only));
}

test "voice region requires every documented field" {
    var parsed = try std.json.parseFromSlice(VoiceRegionResponse, std.testing.allocator,
        \\{"id":"us-east","name":"US East","custom":false,"deprecated":false,"optimal":true}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqualStrings("us-east", parsed.value.id);
    try std.testing.expect(parsed.value.optimal);
    try std.testing.expect(!parsed.value.custom);

    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(VoiceRegionResponse, std.testing.allocator,
            \\{"id":"us-east","name":"US East","custom":false,"deprecated":false}
        , .{}),
    );
}

test "unknown inbound privacy level is retained" {
    var parsed = try std.json.parseFromSlice(InboundStageInstancesPrivacyLevels, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?StageInstancesPrivacyLevels, null), parsed.value.known());
    try std.testing.expectEqual(@as(i64, 99), parsed.value.raw.integer);
}

pub const SoundboardCreateRequest = struct {
    name: []const u8,
    sound: []const u8,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    volume: ?f64 = null,
};

pub const SoundboardPatchRequestPartial = struct {
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    name: ?[]const u8 = null,
    volume: ?f64 = null,
};

pub const SoundboardSoundSendRequest = struct {
    sound_id: Snowflake,
    source_guild_id: ?Snowflake = null,
};

pub const StageInstanceResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    channel_id: Snowflake,
    topic: []const u8,
    privacy_level: InboundStageInstancesPrivacyLevels,
    discoverable_disabled: bool,
    guild_scheduled_event_id: ?Snowflake = null,
};

pub const UpdateSelfVoiceStateRequestPartial = struct {
    channel_id: ?Snowflake = null,
    request_to_speak_timestamp: ?[]const u8 = null,
    suppress: ?bool = null,
};

pub const UpdateVoiceStateRequestPartial = struct {
    channel_id: ?Snowflake = null,
    suppress: ?bool = null,
};

pub const StageScheduledEventCreateRequest = struct {
    name: []const u8,
    scheduled_start_time: []const u8,
    privacy_level: i32,
    entity_type: i32,
    channel_id: ?Snowflake = null,
    description: ?[]const u8 = null,
    entity_metadata: ?EntityMetadataStageInstance = null,
    image: ?[]const u8 = null,
    recurrence_rule: ?shared.RecurrenceRule = null,
    scheduled_end_time: ?[]const u8 = null,
};

pub const StageScheduledEventPatchRequestPartial = struct {
    channel_id: ?Snowflake = null,
    description: ?[]const u8 = null,
    entity_metadata: ?EntityMetadataStageInstance = null,
    entity_type: ?i32 = null,
    image: ?[]const u8 = null,
    name: ?[]const u8 = null,
    privacy_level: ?i32 = null,
    recurrence_rule: ?shared.RecurrenceRule = null,
    scheduled_end_time: ?[]const u8 = null,
    scheduled_start_time: ?[]const u8 = null,
    status: ?i32 = null,
};

pub const VoiceScheduledEventCreateRequest = struct {
    name: []const u8,
    scheduled_start_time: []const u8,
    privacy_level: i32,
    entity_type: i32,
    channel_id: ?Snowflake = null,
    description: ?[]const u8 = null,
    entity_metadata: ?EntityMetadataVoice = null,
    image: ?[]const u8 = null,
    recurrence_rule: ?shared.RecurrenceRule = null,
    scheduled_end_time: ?[]const u8 = null,
};

pub const VoiceScheduledEventPatchRequestPartial = struct {
    channel_id: ?Snowflake = null,
    description: ?[]const u8 = null,
    entity_metadata: ?EntityMetadataVoice = null,
    entity_type: ?i32 = null,
    image: ?[]const u8 = null,
    name: ?[]const u8 = null,
    privacy_level: ?i32 = null,
    recurrence_rule: ?shared.RecurrenceRule = null,
    scheduled_end_time: ?[]const u8 = null,
    scheduled_start_time: ?[]const u8 = null,
    status: ?i32 = null,
};

pub const SoundboardSoundResponse = struct {
    name: []const u8,
    sound_id: Snowflake,
    volume: f64,
    emoji_id: ?Snowflake,
    emoji_name: ?[]const u8,
    available: bool,
    guild_id: ?Snowflake = null,
    user: ?users.UserResponse = null,
};

pub const VoiceStateResponse = struct {
    channel_id: ?Snowflake,
    deaf: bool,
    guild_id: ?Snowflake,
    mute: bool,
    request_to_speak_timestamp: ?[]const u8,
    suppress: bool,
    self_stream: ?bool,
    self_deaf: bool,
    self_mute: bool,
    self_video: bool,
    session_id: []const u8,
    user_id: Snowflake,
    /// Raw map mapped to `guilds.GuildMemberResponse`.
    member: ?std.json.Value = null,
};

pub const StageScheduledEventResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: []const u8,
    description: ?[]const u8,
    channel_id: ?Snowflake,
    creator_id: ?Snowflake,
    image: ?[]const u8,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8,
    status: i32,
    entity_type: i32,
    entity_id: ?Snowflake,
    recurrence_rule: ?shared.RecurrenceRuleResponse,
    privacy_level: i32,
    /// Raw maps mapped to guilds.GuildScheduledEventExceptionResponse.
    guild_scheduled_event_exceptions: ?[]std.json.Value,
    entity_metadata: ?EntityMetadataStageInstanceResponse,
    creator: ?users.UserResponse = null,
    user_count: ?i32 = null,
    user_rsvp: ?resources.ScheduledEventUserResponse = null,
};

pub const VoiceScheduledEventResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: []const u8,
    description: ?[]const u8,
    channel_id: ?Snowflake,
    creator_id: ?Snowflake,
    image: ?[]const u8,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8,
    status: i32,
    entity_type: i32,
    entity_id: ?Snowflake,
    recurrence_rule: ?shared.RecurrenceRuleResponse,
    privacy_level: i32,
    /// Raw maps mapped to guilds.GuildScheduledEventExceptionResponse.
    guild_scheduled_event_exceptions: ?[]std.json.Value,
    entity_metadata: ?EntityMetadataVoiceResponse,
    creator: ?users.UserResponse = null,
    user_count: ?i32 = null,
    user_rsvp: ?resources.ScheduledEventUserResponse = null,
};
