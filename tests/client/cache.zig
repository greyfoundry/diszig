//! Bounded cache and manager contracts.

const std = @import("std");
const diszig = @import("diszig");
const client = diszig.client;

test "cache is bounded and reports miss separately from tombstones" {
    const Value = struct {
        id: u128,
        pub fn clone(self: @This(), allocator: std.mem.Allocator) !@This() {
            _ = allocator;
            return self;
        }
        pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
            _ = allocator;
            self.* = undefined;
        }
    };
    var cache = try client.cache.Cache(Value).init(std.testing.allocator, 1);
    defer cache.deinit();

    try std.testing.expectEqual(client.Lookup.miss, cache.status(1, 0, null));
    cache.put(1, .{ .id = 1 }, .present, 0);
    try std.testing.expectEqual(client.Lookup.present, cache.status(1, 0, null));
    cache.put(2, .{ .id = 2 }, .deleted, 0);
    try std.testing.expectEqual(client.Lookup.miss, cache.status(1, 0, null));
    try std.testing.expectEqual(client.Lookup.deleted, cache.status(2, 0, null));
}

test "managers preserve absent fields and clear explicit nulls" {
    var managers = try client.Managers.init(std.testing.allocator, .{ .messages = 2 });
    defer managers.deinit();

    const created = try std.json.parseFromSlice(
        diszig.protocol.events.messages.Message,
        std.testing.allocator,
        \\{"id":"1","channel_id":"2","content":"hello","pinned":false}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer created.deinit();
    try managers.applyGatewayEvent(.{ .message_create = created.value }, 0);

    const id = try diszig.Snowflake.parse("1");
    try managers.applyMessagePatch(id, .{ .content = .clear }, 10);
    try std.testing.expect(managers.message(id).?.content.get() == null);
    try std.testing.expectEqual(false, managers.message(id).?.pinned.?);
}

test "unavailable guild is a state, not deletion, and misses stay local" {
    var managers = try client.Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild_id = try diszig.Snowflake.parse("9");
    try std.testing.expectEqual(client.Lookup.miss, managers.guildStatus(guild_id, 0));
    try std.testing.expect(managers.guild(guild_id) == null);

    const unavailable = try std.json.parseFromSlice(
        diszig.protocol.events.guilds.Guild,
        std.testing.allocator,
        \\{"id":"9","unavailable":true}
    ,
        .{},
    );
    defer unavailable.deinit();
    try managers.applyGatewayEvent(.{ .guild_delete = unavailable.value }, 0);
    try std.testing.expectEqual(client.Lookup.unavailable, managers.guildStatus(guild_id, 0));
}
