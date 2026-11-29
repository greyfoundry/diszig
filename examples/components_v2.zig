//! Compiles both legacy and Components V2 payloads. No network request.

const std = @import("std");
const diszig = @import("diszig");
const builders = diszig.builders;

pub fn main() !void {
    var buffer: [2048]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const legacy = builders.legacy.ActionRow{ .buttons = &.{
        .{ .style = .primary, .label = "Legacy", .custom_id = "legacy" },
    } };
    try legacy.writeJson(&writer);

    var v2_buffer: [2048]u8 = undefined;
    var v2_writer = std.Io.Writer.fixed(&v2_buffer);
    const v2 = builders.v2.TopLevel{ .container = .{
        .components = &.{
            .{ .text = .{ .content = "# Components V2" } },
            .{ .separator = .{ .divider = true } },
            .{ .action_row = .{ .buttons = &.{
                .{ .style = .secondary, .label = "V2", .custom_id = "v2" },
            } } },
        },
        .accent_color = 0x123456,
    } };
    try v2.writeJson(&v2_writer);

    std.debug.print("legacy={s}\nv2={s}\n", .{ writer.buffered(), v2_writer.buffered() });
}
