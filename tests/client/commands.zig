//! Focused command dispatch contracts.

const std = @import("std");
const diszig = @import("diszig");

const State = struct {
    calls: usize = 0,
};

fn handler(context: *anyopaque, _: *const diszig.client.commands.Interaction, invocation: diszig.client.commands.Invocation) !void {
    const state: *State = @ptrCast(@alignCast(context));
    state.calls += 1;
    try std.testing.expectEqualStrings("ping", invocation.name);
}

test "registry dispatches an application command" {
    var backing: [2]diszig.client.commands.Entry = undefined;
    var registry = try diszig.client.commands.Registry.init(&backing);
    try registry.register("ping", handler);
    try std.testing.expectEqual(@as(usize, 1), registry.registered());

    var parsed = try std.json.parseFromSlice(
        diszig.client.commands.Interaction,
        std.testing.allocator,
        "{\"id\":\"1\",\"application_id\":\"2\",\"type\":2,\"token\":\"t\",\"version\":1,\"data\":{\"name\":\"ping\"}}",
        .{ .ignore_unknown_fields = true },
    );
    defer parsed.deinit();

    var state = State{};
    try registry.dispatch(&state, &parsed.value);
    try std.testing.expectEqual(@as(usize, 1), state.calls);
}

test "duplicate and unknown commands are explicit" {
    var backing: [1]diszig.client.commands.Entry = undefined;
    var registry = try diszig.client.commands.Registry.init(&backing);
    try registry.register("ping", handler);
    try std.testing.expectError(error.DuplicateCommand, registry.register("ping", handler));

    var parsed = try std.json.parseFromSlice(
        diszig.client.commands.Interaction,
        std.testing.allocator,
        "{\"id\":\"1\",\"application_id\":\"2\",\"type\":2,\"token\":\"t\",\"version\":1,\"data\":{\"name\":\"other\"}}",
        .{ .ignore_unknown_fields = true },
    );
    defer parsed.deinit();

    var state = State{};
    try std.testing.expectError(error.UnknownCommand, registry.dispatch(&state, &parsed.value));
}
