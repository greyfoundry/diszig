//! Typed soundboard Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.soundboard;

pub const SoundboardSound = models.SoundboardSound;
pub const SoundDelete = models.SoundDelete;
pub const SoundsUpdate = models.SoundsUpdate;

pub const Event = union(enum) {
    create: SoundboardSound,
    update: SoundboardSound,
    delete: SoundDelete,
    sounds_update: SoundsUpdate,
    sounds: models.Sounds,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (std.mem.eql(u8, name, "GUILD_SOUNDBOARD_SOUND_CREATE")) {
        return .{ .create = try parseD(SoundboardSound, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SOUNDBOARD_SOUND_UPDATE")) {
        return .{ .update = try parseD(SoundboardSound, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SOUNDBOARD_SOUND_DELETE")) {
        return .{ .delete = try parseD(SoundDelete, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_SOUNDBOARD_SOUNDS_UPDATE")) {
        return .{ .sounds_update = try parseD(SoundsUpdate, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "SOUNDBOARD_SOUNDS")) {
        return .{ .sounds = try parseD(models.Sounds, allocator, envelope, max_bytes) };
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

test "soundboard events decode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const created = (try decode(
        aa,
        "GUILD_SOUNDBOARD_SOUND_CREATE",
        "{\"op\":0,\"t\":\"GUILD_SOUNDBOARD_SOUND_CREATE\",\"s\":1,\"d\":{\"name\":\"a\",\"sound_id\":\"1\",\"volume\":1.0,\"available\":true}}",
        1024,
    )).?;
    try std.testing.expect(created == .create);

    const sounds = (try decode(
        aa,
        "SOUNDBOARD_SOUNDS",
        "{\"op\":0,\"t\":\"SOUNDBOARD_SOUNDS\",\"s\":2,\"d\":{\"guild_id\":\"1\",\"soundboard_sounds\":[]}}",
        1024,
    )).?;
    try std.testing.expect(sounds == .sounds);
}
