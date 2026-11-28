//! Session READY/RESUMED event contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "ready exposes typed session fields" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const ready = try events.decode(
        arena.allocator(),
        "READY",
        1,
        "{\"op\":0,\"t\":\"READY\",\"s\":1,\"d\":{\"v\":10,\"user\":{\"id\":\"1\",\"username\":\"bot\"},\"guilds\":[{\"id\":\"2\",\"unavailable\":true}],\"session_id\":\"s\",\"resume_gateway_url\":\"wss://r\",\"shard\":[0,2],\"application\":{\"id\":\"1\",\"flags\":0}}}",
        4096,
    );
    try std.testing.expect(ready == .ready);
    try std.testing.expectEqual(@as(u8, 10), ready.ready.v);
    try std.testing.expectEqualStrings("bot", ready.ready.user.?.username);
    try std.testing.expectEqual(@as(usize, 1), ready.ready.guilds.len);
    try std.testing.expectEqual(@as(u16, 2), ready.ready.shard.?[1]);
}

test "invalid ready shard is rejected" {
    try std.testing.expectError(
        error.InvalidShard,
        events.decode(
            std.testing.allocator,
            "READY",
            2,
            "{\"op\":0,\"t\":\"READY\",\"s\":2,\"d\":{\"session_id\":\"s\",\"resume_gateway_url\":\"r\",\"shard\":[2,2]}}",
            1024,
        ),
    );
}

test "resumed stays typed void" {
    const resumed = try events.decode(std.testing.allocator, "RESUMED", 3, "{\"op\":0,\"t\":\"RESUMED\"}", 128);
    try std.testing.expect(resumed == .resumed);
}
