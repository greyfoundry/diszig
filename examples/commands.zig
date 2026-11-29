//! Focused command dispatch example. Builds and runs offline; it uses a fake
//! interaction payload and never logs in or contacts Discord. Real bot tokens
//! and interaction tokens are supplied by the caller outside source.

const std = @import("std");
const diszig = @import("diszig");

const State = struct {
    permissions: diszig.protocol.permissions.Permissions,
    deferred: bool = false,
};

fn ping(context: *anyopaque, interaction: *const diszig.client.commands.Interaction, invocation: diszig.client.commands.Invocation) !void {
    const state: *State = @ptrCast(@alignCast(context));
    if (!state.permissions.has(diszig.protocol.permissions.SEND_MESSAGES)) {
        std.debug.print("command {s}: missing SEND_MESSAGES\n", .{invocation.name});
        return;
    }

    var tracker = diszig.interactions.lifecycle.Tracker.init(.application_command, 0);
    if (state.deferred) try tracker.acknowledge(.deferred_channel_message, .normal, 10);
    try tracker.followup(20);

    const user_id = if (interaction.user) |user| user.id else interaction.id;
    const allowed = diszig.builders.message.AllowedMentions{ .users = &.{user_id} };
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    var first = true;
    try allowed.writeJson(&writer, &first);
    std.debug.print("command {s}: acknowledged, mentions={s}\n", .{ invocation.name, writer.buffered() });
}

pub fn main() !void {
    var backing: [4]diszig.client.commands.Entry = undefined;
    var registry = try diszig.client.commands.Registry.init(&backing);
    try registry.register("ping", ping);
    std.debug.print("registered={d}\n", .{registry.registered()});

    const body = "{\"id\":\"1\",\"application_id\":\"2\",\"type\":2,\"user\":{\"id\":\"3\",\"username\":\"caller\"},\"token\":\"<interaction-token>\",\"version\":1,\"data\":{\"name\":\"ping\"}}";
    var parsed = try std.json.parseFromSlice(
        diszig.client.commands.Interaction,
        std.heap.page_allocator,
        body,
        .{ .ignore_unknown_fields = true },
    );
    defer parsed.deinit();

    var state = State{
        .permissions = diszig.protocol.permissions.Permissions.init(diszig.protocol.permissions.SEND_MESSAGES),
        .deferred = true,
    };
    registry.dispatch(&state, &parsed.value) catch |err| switch (err) {
        error.UnknownCommand => std.debug.print("unknown command handled by caller\n", .{}),
        else => return err,
    };

    var missing = try std.json.parseFromSlice(
        diszig.client.commands.Interaction,
        std.heap.page_allocator,
        "{\"id\":\"1\",\"application_id\":\"2\",\"type\":2,\"token\":\"t\",\"version\":1,\"data\":{\"name\":\"missing\"}}",
        .{ .ignore_unknown_fields = true },
    );
    defer missing.deinit();
    registry.dispatch(&state, &missing.value) catch |err| {
        if (err != error.UnknownCommand) return err;
        std.debug.print("explicit unknown-command path\n", .{});
    };
}
