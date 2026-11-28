//! Soundboard Gateway batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "soundboard events decode through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const created = try events.decode(
        arena.allocator(),
        "GUILD_SOUNDBOARD_SOUND_CREATE",
        1,
        "{\"op\":0,\"t\":\"GUILD_SOUNDBOARD_SOUND_CREATE\",\"s\":1,\"d\":{\"name\":\"a\",\"sound_id\":\"1\",\"volume\":1.0,\"available\":true}}",
        1024,
    );
    try std.testing.expect(created == .guild_soundboard_sound_create);
    try std.testing.expectEqualStrings("a", created.guild_soundboard_sound_create.name);

    const deleted = try events.decode(
        arena.allocator(),
        "GUILD_SOUNDBOARD_SOUND_DELETE",
        2,
        "{\"op\":0,\"t\":\"GUILD_SOUNDBOARD_SOUND_DELETE\",\"s\":2,\"d\":{\"sound_id\":\"1\",\"guild_id\":\"2\"}}",
        512,
    );
    try std.testing.expect(deleted == .guild_soundboard_sound_delete);

    const sounds = try events.decode(
        arena.allocator(),
        "SOUNDBOARD_SOUNDS",
        3,
        "{\"op\":0,\"t\":\"SOUNDBOARD_SOUNDS\",\"s\":3,\"d\":{\"guild_id\":\"1\",\"soundboard_sounds\":[]}}",
        512,
    );
    try std.testing.expect(sounds == .soundboard_sounds);
}

test "unknown soundboard-like names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "GUILD_SOUNDBOARD_FUTURE",
        4,
        "{\"op\":0,\"t\":\"GUILD_SOUNDBOARD_FUTURE\",\"s\":4,\"d\":{}}",
        256,
    );
    try std.testing.expect(event == .raw);
}
