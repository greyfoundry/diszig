//! Legacy component builder contracts.

const std = @import("std");
const diszig = @import("diszig");
const legacy = diszig.builders.legacy;

test "action rows serialize buttons and a select" {
    var buffer: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const row = legacy.ActionRow{ .buttons = &.{
        .{ .style = .secondary, .label = "Two", .custom_id = "two" },
    } };
    try row.writeJson(&writer);
    try std.testing.expect(std.mem.startsWith(u8, writer.buffered(), "{\"type\":1,\"components\":["));

    var select_buffer: [1024]u8 = undefined;
    var select_writer = std.Io.Writer.fixed(&select_buffer);
    const select = legacy.Select{
        .kind = .channel,
        .custom_id = "channel",
        .channel_types = &.{ 0, 2 },
        .max_values = 1,
    };
    try select.writeJson(&select_writer);
    try std.testing.expect(std.mem.indexOf(u8, select_writer.buffered(), "\"type\":8") != null);
    try std.testing.expect(std.mem.indexOf(u8, select_writer.buffered(), "\"channel_types\":[0,2]") != null);
}

test "invalid mixes are rejected" {
    try std.testing.expectError(
        error.CustomIdNotAllowed,
        (legacy.Button{ .style = .link, .custom_id = "x", .url = "https://example.com" }).validate(),
    );
    try std.testing.expectError(
        error.MissingSkuId,
        (legacy.Button{ .style = .premium }).validate(),
    );
    try std.testing.expectError(
        error.EmptyRow,
        (legacy.ActionRow{ .buttons = &.{} }).validate(),
    );
}

test "all select variants serialize their component type" {
    const kinds = [_]struct { kind: legacy.SelectKind, expected: u8 }{
        .{ .kind = .string, .expected = 3 },
        .{ .kind = .user, .expected = 5 },
        .{ .kind = .role, .expected = 6 },
        .{ .kind = .mentionable, .expected = 7 },
        .{ .kind = .channel, .expected = 8 },
    };
    for (kinds) |item| {
        const options = [_]legacy.SelectOption{.{ .label = "l", .value = "v" }};
        var buffer: [512]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        const select = legacy.Select{
            .kind = item.kind,
            .custom_id = "id",
            .options = if (item.kind == .string) &options else null,
        };
        try select.writeJson(&writer);
        var needle_buffer: [32]u8 = undefined;
        const needle = try std.fmt.bufPrint(&needle_buffer, "\"type\":{d}", .{item.expected});
        try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), needle) != null);
    }
}
