//! Components V2 builder contracts.

const std = @import("std");
const diszig = @import("diszig");
const v2 = diszig.builders.v2;
const legacy = diszig.builders.legacy;

test "v2 container serializes nested text and separator" {
    var buffer: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const container = v2.TopLevel{ .container = .{
        .components = &.{
            .{ .text = .{ .content = "# Title" } },
            .{ .separator = .{ .divider = true, .spacing = 2 } },
        },
        .accent_color = 0x0A0B0C,
    } };
    try container.writeJson(&writer);
    try std.testing.expect(std.mem.startsWith(u8, writer.buffered(), "{\"type\":17"));
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":10") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"divider\":true") != null);
}

test "section accessory accepts a button or thumbnail only" {
    const children = [_]v2.TextDisplay{.{ .content = "text" }};
    try (v2.Section{
        .components = &children,
        .accessory = .{ .button = .{ .style = .primary, .custom_id = "go" } },
    }).validate();
    try (v2.Section{
        .components = &children,
        .accessory = .{ .thumbnail = .{ .media = .{ .url = "https://x/t.png" } } },
    }).validate();
    try std.testing.expectError(
        error.MissingCustomId,
        (v2.Section{
            .components = &children,
            .accessory = .{ .button = .{ .style = .primary } },
        }).validate(),
    );
}

test "v2 mixes and reversal are refused" {
    try v2.validateMode(null, .v2, false, 0, 0, false);
    try std.testing.expectError(error.ForbiddenLegacyContent, v2.validateMode(null, .v2, true, 0, 0, false));
    try std.testing.expectError(error.ForbiddenLegacyContent, v2.validateMode(null, .v2, false, 1, 0, false));
    try std.testing.expectError(error.ForbiddenLegacyContent, v2.validateMode(null, .v2, false, 0, 1, false));
    try std.testing.expectError(error.ForbiddenLegacyContent, v2.validateMode(null, .v2, false, 0, 0, true));
    try std.testing.expectError(error.ImmutableV2, v2.validateMode(.v2, .legacy, false, 0, 0, false));
    try std.testing.expectEqual(v2.Mode.v2, v2.modeFromFlags(v2.is_components_v2));
}

test "container rejects thumbnails and nested containers by type" {
    // Thumbnail and Container are not members of Child, so this is a compile-time
    // guarantee; validation still covers empty containers and bad accents.
    try std.testing.expectError(error.EmptyContainer, (v2.Container{ .components = &.{} }).validate());
    const child = [_]v2.Child{.{ .text = .{ .content = "x" } }};
    try std.testing.expectError(
        error.InvalidAccentColor,
        (v2.Container{ .components = &child, .accent_color = v2.max_accent_color + 1 }).validate(),
    );
}

test "legacy row remains usable inside a v2 container" {
    const children = [_]v2.Child{
        .{ .action_row = .{ .buttons = &.{.{ .style = .secondary, .label = "Two", .custom_id = "two" }} } },
    };
    var buffer: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try (v2.Container{ .components = &children }).writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"custom_id\":\"two\"") != null);
}
