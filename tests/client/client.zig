//! Client facade contracts.

const std = @import("std");
const diszig = @import("diszig");

test "one root import initializes a rest-only client" {
    var client = try diszig.client.Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();
    try std.testing.expect(client.isRestOnly());
    try std.testing.expectEqual(diszig.protocol.ApiVersion.v10, client.rest.apiVersion());
}

test "typed registration receives raw unknown events safely" {
    var client = try diszig.client.Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    const State = struct {
        calls: usize = 0,
        raw: bool = false,
        fn onEvent(context: *anyopaque, event: diszig.gateway.events.Event) anyerror!void {
            const state: *@This() = @ptrCast(@alignCast(context));
            state.calls += 1;
            switch (event) {
                .raw => state.raw = true,
                else => {},
            }
        }
    };
    var state = State{};
    try client.subscribe(&state, State.onEvent);

    const event = diszig.gateway.dispatch.Event{
        .name = "FUTURE_EVENT",
        .sequence = 1,
        .payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":1,\"d\":{}}",
    };
    try std.testing.expectEqual(@as(usize, 1), try client.dispatch(std.testing.allocator, event));
    try std.testing.expectEqual(@as(usize, 1), state.calls);
    try std.testing.expect(state.raw);
}

test "shard routing is available from the facade" {
    var client = try diszig.client.Client.init(std.testing.allocator, std.testing.io, .{
        .shard_id = 0,
        .shard_total = 3,
    });
    defer client.deinit();

    const guild = try diszig.Snowflake.parse("41771983423143937");
    const expected = (41771983423143937 >> 22) % 3;
    try std.testing.expectEqual(expected == 0, client.ownsGuild(guild));
}
