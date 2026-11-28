//! Typed webhook Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.webhooks;

pub const WebhooksUpdate = models.WebhooksUpdate;

pub const Event = union(enum) {
    update: WebhooksUpdate,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (!std.mem.eql(u8, name, "WEBHOOKS_UPDATE")) return null;
    if (envelope.len > max_bytes) return error.InputTooLarge;
    try protocol.json.checkDepth(envelope, 128);
    const Wire = struct { d: WebhooksUpdate };
    const wire = try std.json.parseFromSliceLeaky(Wire, allocator, envelope, .{
        .ignore_unknown_fields = true,
    });
    return .{ .update = wire.d };
}

test "webhooks update decodes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const event = (try decode(
        arena.allocator(),
        "WEBHOOKS_UPDATE",
        "{\"op\":0,\"t\":\"WEBHOOKS_UPDATE\",\"s\":1,\"d\":{\"guild_id\":\"1\",\"channel_id\":\"2\"}}",
        512,
    )).?;
    try std.testing.expect(event == .update);
    try std.testing.expectEqual(@as(u64, 1), event.update.guild_id.toU64());
}
