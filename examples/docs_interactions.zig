//! Compile-checked interaction examples for `docs/interactions.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn defineCommand() !void {
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const command = diszig.interactions.Command{
        .name = "ping",
        .description = "Check that the bot is online",
    };
    try command.writeJson(&writer);

    std.debug.print("{s}\n", .{writer.buffered()});
}

pub fn acknowledge(now_ms: u64) !void {
    var tracker = diszig.interactions.lifecycle.Tracker.init(.application_command, now_ms);
    try tracker.acknowledge(.channel_message, .ephemeral, now_ms);
    try tracker.editOriginal(now_ms + 1_000, null);
}

pub fn main() void {
    std.debug.print("interaction examples compile\n", .{});
}
