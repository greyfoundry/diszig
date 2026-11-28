//! Typed guild update Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.guild_updates;

pub const EmojisUpdate = models.EmojisUpdate;
pub const StickersUpdate = models.StickersUpdate;
pub const IntegrationsUpdate = models.IntegrationsUpdate;

pub const Event = union(enum) {
    emojis: EmojisUpdate,
    stickers: StickersUpdate,
    integrations: IntegrationsUpdate,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (std.mem.eql(u8, name, "GUILD_EMOJIS_UPDATE")) {
        return .{ .emojis = try parseD(EmojisUpdate, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_STICKERS_UPDATE")) {
        return .{ .stickers = try parseD(StickersUpdate, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "GUILD_INTEGRATIONS_UPDATE")) {
        return .{ .integrations = try parseD(IntegrationsUpdate, allocator, envelope, max_bytes) };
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

test "guild update events decode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const emojis = (try decode(
        aa,
        "GUILD_EMOJIS_UPDATE",
        "{\"op\":0,\"t\":\"GUILD_EMOJIS_UPDATE\",\"s\":1,\"d\":{\"guild_id\":\"1\",\"emojis\":[]}}",
        1024,
    )).?;
    try std.testing.expect(emojis == .emojis);

    const integrations = (try decode(
        aa,
        "GUILD_INTEGRATIONS_UPDATE",
        "{\"op\":0,\"t\":\"GUILD_INTEGRATIONS_UPDATE\",\"s\":2,\"d\":{\"guild_id\":\"1\"}}",
        512,
    )).?;
    try std.testing.expect(integrations == .integrations);
}
