//! Voice-related Gateway batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "voice-related events decode through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const stage = try events.decode(
        arena.allocator(),
        "STAGE_INSTANCE_CREATE",
        1,
        "{\"op\":0,\"t\":\"STAGE_INSTANCE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"channel_id\":\"3\",\"topic\":\"live\",\"privacy_level\":2}}",
        1024,
    );
    try std.testing.expect(stage == .stage_instance_create);

    const status = try events.decode(
        arena.allocator(),
        "VOICE_CHANNEL_STATUS_UPDATE",
        2,
        "{\"op\":0,\"t\":\"VOICE_CHANNEL_STATUS_UPDATE\",\"s\":2,\"d\":{\"id\":\"1\",\"guild_id\":\"2\",\"status\":null}}",
        512,
    );
    try std.testing.expect(status == .voice_channel_status_update);
    try std.testing.expect(status.voice_channel_status_update.status.isNull());

    const effect = try events.decode(
        arena.allocator(),
        "VOICE_CHANNEL_EFFECT_SEND",
        3,
        "{\"op\":0,\"t\":\"VOICE_CHANNEL_EFFECT_SEND\",\"s\":3,\"d\":{\"channel_id\":\"1\",\"guild_id\":\"2\",\"user_id\":\"3\",\"sound_volume\":1.0}}",
        512,
    );
    try std.testing.expect(effect == .voice_channel_effect_send);
}

test "unknown voice-like names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "VOICE_CHANNEL_FUTURE",
        4,
        "{\"op\":0,\"t\":\"VOICE_CHANNEL_FUTURE\",\"s\":4,\"d\":{}}",
        256,
    );
    try std.testing.expect(event == .raw);
}
