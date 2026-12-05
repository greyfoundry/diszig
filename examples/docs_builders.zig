//! Compile-checked builder example for `docs/builders.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn buildMessage() !void {
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const message = diszig.builders.Message{
        .content = .{ .value = "Build **complete**" },
        .embeds = &.{
            .{
                .title = "Status",
                .description = "All checks passed",
                .color = 0x6D28D9,
                .fields = &.{.{ .name = "Duration", .value = "1.2 s" }},
            },
        },
        .allowed_mentions = .{},
    };
    try message.writeJson(&writer);

    std.debug.print("{s}\n", .{writer.buffered()});
}

pub fn main() void {
    std.debug.print("builder example compiles\n", .{});
}
