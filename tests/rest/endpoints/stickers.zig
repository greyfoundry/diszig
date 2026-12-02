//! Sticker endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const stickers = diszig.rest.endpoints.stickers;

test "guild sticker and pack paths" {
    const guild = try diszig.Snowflake.parse("1");
    const sticker = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1/stickers", try stickers.guildStickersPath(&buffer, guild));
    try std.testing.expectEqualStrings(
        "/guilds/1/stickers/2",
        try stickers.guildStickerPath(&buffer, guild, sticker),
    );
    try std.testing.expectEqualStrings("/sticker-packs/2", try stickers.stickerPackPath(&buffer, sticker));
    try std.testing.expectEqualStrings("/stickers/2", try stickers.stickerPath(&buffer, sticker));
}

test "sticker routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.POST, stickers.create_sticker.method);
    try std.testing.expectEqual(std.http.Method.PATCH, stickers.patch_sticker.method);
    try std.testing.expectEqual(std.http.Method.DELETE, stickers.delete_sticker.method);
}
