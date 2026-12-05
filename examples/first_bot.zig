//! Minimal Gateway bot used by `docs/guides/first-bot.mdx`.
//!
//! The program reads its token from `DISCORD_BOT_TOKEN`, connects, prints READY
//! and logs new messages. It is compile-checked; running it makes a live
//! Discord connection.

const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    const token = init.environ_map.get("DISCORD_BOT_TOKEN") orelse
        return error.MissingBotToken;

    var client = try diszig.client.Client.initFromConfig(init.gpa, init.io, .{
        .token = token,
        .intents = diszig.intents.guilds |
            diszig.intents.guild_messages |
            diszig.intents.message_content,
        // Set this only after enabling Message Content Intent in the portal.
        .allow_privileged = true,
    });
    defer client.deinit();

    try client.subscribe(&client, onEvent);

    client.run(init.gpa) catch |err| switch (err) {
        error.ReconnectRequired => std.debug.print("reconnect required\n", .{}),
        else => return err,
    };
}

fn onEvent(context: *anyopaque, event: diszig.gateway.events.Event) anyerror!void {
    _ = context;
    switch (event) {
        .ready => |ready| {
            if (ready.user) |user| {
                std.debug.print("ready as {s}\n", .{user.username});
            } else {
                std.debug.print("ready\n", .{});
            }
        },
        .message_create => |message| {
            const content = message.content.get() orelse return;
            std.debug.print("message {d}: {s}\n", .{ message.id.toU64(), content });
        },
        else => {},
    }
}
