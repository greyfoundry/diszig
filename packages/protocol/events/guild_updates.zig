//! Guild update wire models (emojis, stickers, integrations).

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const resources = @import("../models/resources.zig");

pub const StickerType = json.InboundEnum(resources.StickerTypes);
pub const StickerFormat = json.InboundEnum(resources.StickerFormatTypes);

pub const Emoji = struct {
    id: ?Snowflake = null,
    name: ?[]const u8 = null,
    roles: ?[]Snowflake = null,
    /// Creator user; raw in this batch.
    user: ?std.json.Value = null,
    require_colons: ?bool = null,
    managed: ?bool = null,
    animated: ?bool = null,
    available: ?bool = null,
};

pub const Sticker = struct {
    id: Snowflake,
    pack_id: ?Snowflake = null,
    name: []const u8,
    description: ?[]const u8 = null,
    tags: []const u8,
    type: StickerType,
    format_type: StickerFormat,
    available: ?bool = null,
    guild_id: ?Snowflake = null,
    /// Creator user; raw in this batch.
    user: ?std.json.Value = null,
    sort_value: ?i64 = null,
};

pub const EmojisUpdate = struct {
    guild_id: Snowflake,
    emojis: []Emoji,
};

pub const StickersUpdate = struct {
    guild_id: Snowflake,
    stickers: []Sticker,
};

pub const IntegrationsUpdate = struct {
    guild_id: Snowflake,
};

test "guild updates parse emoji and sticker lists" {
    var emojis = try std.json.parseFromSlice(EmojisUpdate, std.testing.allocator,
        \\{"guild_id":"1","emojis":[{"id":"2","name":"wave","roles":[],"require_colons":true,"managed":false,"animated":false,"available":true}]}
    , .{ .ignore_unknown_fields = true });
    defer emojis.deinit();
    try std.testing.expectEqual(@as(usize, 1), emojis.value.emojis.len);

    var stickers = try std.json.parseFromSlice(StickersUpdate, std.testing.allocator,
        \\{"guild_id":"1","stickers":[{"id":"2","name":"wave","tags":"wave","type":2,"format_type":1,"guild_id":"1"}]}
    , .{ .ignore_unknown_fields = true });
    defer stickers.deinit();
    try std.testing.expectEqual(resources.StickerTypes.guild, stickers.value.stickers[0].type.known().?);
}
