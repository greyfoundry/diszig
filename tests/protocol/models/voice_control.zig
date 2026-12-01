//! Voice Control model batch 1 contracts.

const std = @import("std");
const diszig = @import("diszig");
const voice_control = diszig.protocol.models.voice_control;

test "every listed schema is exported" {
    _ = voice_control.EntityMetadataStageInstance;
    _ = voice_control.EntityMetadataStageInstanceResponse;
    _ = voice_control.EntityMetadataVoice;
    _ = voice_control.EntityMetadataVoiceResponse;
    _ = voice_control.StageInstancesPrivacyLevels;
    _ = voice_control.VoiceRegionResponse;
}

test "enum values match the pinned schema" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(voice_control.StageInstancesPrivacyLevels.public));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(voice_control.StageInstancesPrivacyLevels.guild_only));
}

test "voice region parses and requires all fields" {
    var parsed = try std.json.parseFromSlice(voice_control.VoiceRegionResponse, std.testing.allocator,
        \\{"id":"eu-central","name":"EU Central","custom":true,"deprecated":false,"optimal":false}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqualStrings("EU Central", parsed.value.name);
    try std.testing.expect(parsed.value.custom);
    try std.testing.expect(!parsed.value.deprecated);

    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(voice_control.VoiceRegionResponse, std.testing.allocator,
            \\{"id":"eu-central","name":"EU Central","custom":true,"deprecated":false}
        , .{}),
    );
}

test "empty entity metadata accepts unknown additive fields" {
    var parsed = try std.json.parseFromSlice(voice_control.EntityMetadataVoice, std.testing.allocator,
        \\{"future_field":1}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();

    var response = try std.json.parseFromSlice(voice_control.EntityMetadataStageInstanceResponse, std.testing.allocator,
        \\{}
    , .{ .ignore_unknown_fields = true });
    defer response.deinit();
}

test "unknown inbound privacy level is retained" {
    var parsed = try std.json.parseFromSlice(voice_control.InboundStageInstancesPrivacyLevels, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?voice_control.StageInstancesPrivacyLevels, null), parsed.value.known());
}

fn parseRegion(allocator: std.mem.Allocator, payload: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    _ = try std.json.parseFromSliceLeaky(voice_control.VoiceRegionResponse, arena.allocator(), payload, .{
        .ignore_unknown_fields = true,
    });
}

test "allocation failure while parsing a voice region is leak free" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        parseRegion,
        .{"{\"id\":\"us-east\",\"name\":\"US East\",\"custom\":false,\"deprecated\":false,\"optimal\":true}"},
    );
}

test "voice control batch 2 soundboard and stage models" {
    const create = voice_control.SoundboardCreateRequest{ .name = "Thunder", .sound = "https://x/t.mp3" };
    try std.testing.expectEqualStrings("Thunder", create.name);

    var stage = try std.json.parseFromSlice(voice_control.StageInstanceResponse, std.testing.allocator,
        \\{"id":"1","guild_id":"2","channel_id":"3","topic":"Live","privacy_level":2,"discoverable_disabled":false,"guild_scheduled_event_id":null}
    , .{ .ignore_unknown_fields = true });
    defer stage.deinit();
    try std.testing.expectEqual(voice_control.StageInstancesPrivacyLevels.guild_only, stage.value.privacy_level.known().?);

    const update = voice_control.UpdateSelfVoiceStateRequestPartial{ .channel_id = null, .suppress = true };
    try std.testing.expectEqual(true, update.suppress.?);
}

test "voice control batch 3 scheduled event requests" {
    const stage = voice_control.StageScheduledEventCreateRequest{
        .name = "Stage",
        .scheduled_start_time = "2024-01-01T00:00:00Z",
        .privacy_level = 2,
        .entity_type = 1,
    };
    try std.testing.expectEqualStrings("Stage", stage.name);

    const patch = voice_control.VoiceScheduledEventPatchRequestPartial{ .name = "New", .status = 2 };
    try std.testing.expectEqual(@as(i32, 2), patch.status.?);
}

test "voice control batch 4 soundboard sound response" {
    var sound = try std.json.parseFromSlice(voice_control.SoundboardSoundResponse, std.testing.allocator,
        \\{"name":"Thunder","sound_id":"1","volume":1.0,"emoji_id":null,"emoji_name":null,"available":true}
    , .{ .ignore_unknown_fields = true });
    defer sound.deinit();
    try std.testing.expectEqualStrings("Thunder", sound.value.name);
}

test "voice control batch 5 voice state response" {
    var state = try std.json.parseFromSlice(voice_control.VoiceStateResponse, std.testing.allocator,
        \\{"channel_id":null,"deaf":false,"guild_id":"1","mute":false,"request_to_speak_timestamp":null,"suppress":false,"self_stream":null,"self_deaf":false,"self_mute":true,"self_video":false,"session_id":"s","user_id":"2"}
    , .{ .ignore_unknown_fields = true });
    defer state.deinit();
    try std.testing.expect(state.value.channel_id == null);
}

test "voice control batch 6 stage scheduled event response" {
    var event = try std.json.parseFromSlice(voice_control.StageScheduledEventResponse, std.testing.allocator,
        \\{"id":"1","guild_id":"2","name":"Stage","description":null,"channel_id":null,"creator_id":null,"image":null,"scheduled_start_time":"2024-01-01T00:00:00Z","scheduled_end_time":null,"status":1,"entity_type":1,"entity_id":null,"recurrence_rule":null,"privacy_level":2,"guild_scheduled_event_exceptions":[],"entity_metadata":null}
    , .{ .ignore_unknown_fields = true });
    defer event.deinit();
    try std.testing.expectEqualStrings("Stage", event.value.name);
}
