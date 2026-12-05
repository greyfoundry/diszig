//! Compiled excerpt for `docs/quickstart.mdx`.
//!
//! This program sends one message. It reads the bot token and channel id from
//! the environment, so the repository never contains a credential.

const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    const token = init.environ_map.get("DISCORD_BOT_TOKEN") orelse
        return error.MissingBotToken;
    const channel_text = init.environ_map.get("DISCORD_CHANNEL_ID") orelse
        return error.MissingChannelId;
    const channel_id = try diszig.Snowflake.parse(channel_text);

    var client = try diszig.client.Client.init(init.gpa, init.io, .{
        .rest = .{ .auth = .{ .bot = token } },
    });
    defer client.deinit();

    var body_buffer: [2048]u8 = undefined;
    var writer = std.Io.Writer.fixed(&body_buffer);
    try (diszig.builders.Message{
        .content = .{ .value = "Hello from Diszig" },
    }).writeJson(&writer);

    var message = try client.sendMessage(channel_id, writer.buffered(), .{});
    defer message.deinit(init.gpa);

    std.debug.print("sent message {d}\n", .{message.id.toU64()});
}
