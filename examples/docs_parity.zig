//! Compiled excerpt for `docs/parity.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn serialize() !void {
    var buffer: [2048]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try (diszig.builders.Message{
        .content = .{ .value = "hello" },
    }).writeJson(&writer);
    std.debug.print("{s}\n", .{writer.buffered()});
}

pub fn main() void {
    std.debug.print("migration example compiles\n", .{});
}
