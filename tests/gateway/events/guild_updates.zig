//! Guild update Gateway batch contracts.

const std = @import("std");
const diszig = @import("diszig");
const events = diszig.gateway.events;

test "guild update events decode through the dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const emojis = try events.decode(
        arena.allocator(),
        "GUILD_EMOJIS_UPDATE",
        1,
        "{\"op\":0,\"t\":\"GUILD_EMOJIS_UPDATE\",\"s\":1,\"d\":{\"guild_id\":\"1\",\"emojis\":[{\"id\":\"2\",\"name\":\"wave\"}]}}",
        1024,
    );
    try std.testing.expect(emojis == .guild_emojis_update);
    try std.testing.expectEqual(@as(usize, 1), emojis.guild_emojis_update.emojis.len);

    const stickers = try events.decode(
        arena.allocator(),
        "GUILD_STICKERS_UPDATE",
        2,
        "{\"op\":0,\"t\":\"GUILD_STICKERS_UPDATE\",\"s\":2,\"d\":{\"guild_id\":\"1\",\"stickers\":[]}}",
        512,
    );
    try std.testing.expect(stickers == .guild_stickers_update);

    const integrations = try events.decode(
        arena.allocator(),
        "GUILD_INTEGRATIONS_UPDATE",
        3,
        "{\"op\":0,\"t\":\"GUILD_INTEGRATIONS_UPDATE\",\"s\":3,\"d\":{\"guild_id\":\"1\"}}",
        512,
    );
    try std.testing.expect(integrations == .guild_integrations_update);
}

test "unknown guild update names stay raw" {
    const event = try events.decode(
        std.testing.allocator,
        "GUILD_EMOJIS_FUTURE",
        4,
        "{\"op\":0,\"t\":\"GUILD_EMOJIS_FUTURE\",\"s\":4,\"d\":{}}",
        256,
    );
    try std.testing.expect(event == .raw);
}
