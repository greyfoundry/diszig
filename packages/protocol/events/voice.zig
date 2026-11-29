//! Voice-related Gateway wire models (stage instances, voice channel effects).

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const voice_control = @import("../models/voice_control.zig");
const shared = @import("shared.zig");

pub const PrivacyLevel = json.InboundEnum(voice_control.StageInstancesPrivacyLevels);

pub const StageInstance = struct {
    id: Snowflake,
    guild_id: Snowflake,
    channel_id: Snowflake,
    topic: []const u8,
    privacy_level: PrivacyLevel,
    /// Deprecated by Discord but still present.
    discoverable_disabled: ?bool = null,
    guild_scheduled_event_id: ?Snowflake = null,
};

pub const ChannelStatusUpdate = struct {
    id: Snowflake,
    guild_id: Snowflake,
    /// Omitted means unchanged; explicit null means cleared.
    status: json.Presence([]const u8) = .absent,
};

pub const ChannelStartTimeUpdate = struct {
    id: Snowflake,
    guild_id: Snowflake,
    voice_start_time: ?i64 = null,
};

pub const ChannelEffectSend = struct {
    channel_id: Snowflake,
    guild_id: Snowflake,
    user_id: Snowflake,
    /// Partial emoji object; raw in this batch.
    emoji: ?std.json.Value = null,
    animation_type: ?i64 = null,
    animation_id: ?i64 = null,
    /// Snowflake or integer per the docs, so the raw value is retained.
    sound_id: ?std.json.Value = null,
    sound_volume: ?f64 = null,
};

/// Sent when someone joins, leaves or moves voice channels. `channel_id` is
/// explicitly null when the user is disconnected; `guild_id` is absent for
/// direct-message calls.
pub const VoiceState = struct {
    guild_id: ?Snowflake = null,
    channel_id: ?Snowflake = null,
    user_id: Snowflake,
    member: ?shared.Member = null,
    session_id: []const u8,
    deaf: bool,
    mute: bool,
    self_deaf: bool,
    self_mute: bool,
    self_stream: ?bool = null,
    self_video: bool,
    suppress: bool,
    request_to_speak_timestamp: ?[]const u8 = null,
};

/// Sent when a guild's voice server changes. A null endpoint means the current
/// allocation is gone; callers must disconnect and wait for a new update. The
/// token is a credential and must never be logged.
pub const VoiceServerUpdate = struct {
    token: []const u8,
    guild_id: Snowflake,
    endpoint: ?[]const u8,
};

test "voice state and server updates parse nullable and partial fields" {
    var state = try std.json.parseFromSlice(VoiceState, std.testing.allocator,
        \\{"channel_id":null,"user_id":"1","session_id":"s","deaf":false,"mute":false,"self_deaf":false,"self_mute":true,"self_video":false,"suppress":false,"request_to_speak_timestamp":null}
    , .{ .ignore_unknown_fields = true });
    defer state.deinit();
    try std.testing.expect(state.value.channel_id == null);
    try std.testing.expect(state.value.request_to_speak_timestamp == null);

    var server = try std.json.parseFromSlice(VoiceServerUpdate, std.testing.allocator,
        \\{"token":"t","guild_id":"1","endpoint":null}
    , .{ .ignore_unknown_fields = true });
    defer server.deinit();
    try std.testing.expect(server.value.endpoint == null);
    try std.testing.expectEqualStrings("t", server.value.token);
}

test "stage instance and voice channel updates parse" {
    var stage = try std.json.parseFromSlice(StageInstance, std.testing.allocator,
        \\{"id":"1","guild_id":"2","channel_id":"3","topic":"live","privacy_level":2,"discoverable_disabled":false,"guild_scheduled_event_id":null}
    , .{ .ignore_unknown_fields = true });
    defer stage.deinit();
    try std.testing.expectEqual(voice_control.StageInstancesPrivacyLevels.guild_only, stage.value.privacy_level.known().?);

    var status = try std.json.parseFromSlice(ChannelStatusUpdate, std.testing.allocator,
        \\{"id":"1","guild_id":"2","status":null}
    , .{ .ignore_unknown_fields = true });
    defer status.deinit();
    try std.testing.expect(status.value.status.isNull());

    var effect = try std.json.parseFromSlice(ChannelEffectSend, std.testing.allocator,
        \\{"channel_id":"1","guild_id":"2","user_id":"3","emoji":{"name":"x"},"animation_type":1,"sound_id":"4","sound_volume":0.5}
    , .{ .ignore_unknown_fields = true });
    defer effect.deinit();
    try std.testing.expectEqual(@as(f64, 0.5), effect.value.sound_volume.?);
}
