//! Typed voice-related Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.voice;

pub const StageInstance = models.StageInstance;
pub const ChannelStatusUpdate = models.ChannelStatusUpdate;
pub const ChannelStartTimeUpdate = models.ChannelStartTimeUpdate;
pub const ChannelEffectSend = models.ChannelEffectSend;
pub const VoiceState = models.VoiceState;
pub const VoiceServerUpdate = models.VoiceServerUpdate;

pub const Event = union(enum) {
    stage_create: StageInstance,
    stage_update: StageInstance,
    stage_delete: StageInstance,
    status_update: ChannelStatusUpdate,
    start_time_update: ChannelStartTimeUpdate,
    effect_send: ChannelEffectSend,
    state_update: VoiceState,
    server_update: VoiceServerUpdate,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (std.mem.eql(u8, name, "STAGE_INSTANCE_CREATE")) {
        return .{ .stage_create = try parseD(StageInstance, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "STAGE_INSTANCE_UPDATE")) {
        return .{ .stage_update = try parseD(StageInstance, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "STAGE_INSTANCE_DELETE")) {
        return .{ .stage_delete = try parseD(StageInstance, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "VOICE_CHANNEL_STATUS_UPDATE")) {
        return .{ .status_update = try parseD(ChannelStatusUpdate, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "VOICE_CHANNEL_START_TIME_UPDATE")) {
        return .{ .start_time_update = try parseD(ChannelStartTimeUpdate, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "VOICE_CHANNEL_EFFECT_SEND")) {
        return .{ .effect_send = try parseD(ChannelEffectSend, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "VOICE_STATE_UPDATE")) {
        return .{ .state_update = try parseD(VoiceState, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "VOICE_SERVER_UPDATE")) {
        return .{ .server_update = try parseD(VoiceServerUpdate, allocator, envelope, max_bytes) };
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

test "voice-related events decode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const stage = (try decode(
        aa,
        "STAGE_INSTANCE_CREATE",
        "{\"op\":0,\"t\":\"STAGE_INSTANCE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"channel_id\":\"3\",\"topic\":\"live\",\"privacy_level\":2}}",
        1024,
    )).?;
    try std.testing.expect(stage == .stage_create);

    const effect = (try decode(
        aa,
        "VOICE_CHANNEL_EFFECT_SEND",
        "{\"op\":0,\"t\":\"VOICE_CHANNEL_EFFECT_SEND\",\"s\":2,\"d\":{\"channel_id\":\"1\",\"guild_id\":\"2\",\"user_id\":\"3\",\"sound_volume\":1.0}}",
        1024,
    )).?;
    try std.testing.expect(effect == .effect_send);
}
