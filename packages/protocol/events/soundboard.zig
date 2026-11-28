//! Soundboard wire models used by the soundboard Gateway events.

const std = @import("std");
const Snowflake = @import("../snowflake.zig").Snowflake;

pub const SoundboardSound = struct {
    name: []const u8,
    sound_id: Snowflake,
    /// 0.0-1.0.
    volume: f64,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    guild_id: ?Snowflake = null,
    available: bool,
    /// Creator user; raw in this batch.
    user: ?std.json.Value = null,
};

pub const SoundDelete = struct {
    sound_id: Snowflake,
    guild_id: Snowflake,
};

pub const SoundsUpdate = struct {
    soundboard_sounds: []SoundboardSound,
    guild_id: Snowflake,
};

pub const Sounds = SoundsUpdate;

test "soundboard sound and list events parse" {
    var sound = try std.json.parseFromSlice(SoundboardSound, std.testing.allocator,
        \\{"name":"boop","sound_id":"1","volume":0.5,"emoji_id":null,"emoji_name":"👀","guild_id":"2","available":true}
    , .{ .ignore_unknown_fields = true });
    defer sound.deinit();
    try std.testing.expectEqual(@as(f64, 0.5), sound.value.volume);
    try std.testing.expect(sound.value.available);

    var list = try std.json.parseFromSlice(Sounds, std.testing.allocator,
        \\{"guild_id":"1","soundboard_sounds":[{"name":"a","sound_id":"2","volume":1.0,"available":false}]}
    , .{ .ignore_unknown_fields = true });
    defer list.deinit();
    try std.testing.expectEqual(@as(usize, 1), list.value.soundboard_sounds.len);
}
