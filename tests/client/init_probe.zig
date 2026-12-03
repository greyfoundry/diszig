//! Loopback Client.init cleanup probe.
//!
//! The fixture sends Gateway Hello and reads Identify, then this probe calls
//! `Client.init` with a failing allocator and voice enabled. When the failure
//! occurs after Identify, the Gateway session must join its heartbeat thread and
//! close the socket even though `Client.init` never returns a Client.

const std = @import("std");
const diszig = @import("diszig");

fn noopAction(_: *anyopaque, _: diszig.voice.controller.Action) anyerror!void {}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return error.MissingArguments;
    const fail_index = try std.fmt.parseInt(usize, args[1], 10);
    const port = try std.fmt.parseInt(u16, args[2], 10);

    var debug_allocator = std.heap.DebugAllocator(.{}){};
    var failing = std.testing.FailingAllocator.init(debug_allocator.allocator(), .{
        .fail_index = fail_index,
    });

    var url_buffer: [64]u8 = undefined;
    const url = try std.fmt.bufPrint(&url_buffer, "ws://127.0.0.1:{d}/", .{port});

    const result = diszig.client.Client.init(failing.allocator(), init.io, .{
        .gateway = .{
            .url = url,
            .identify = .{ .token = "bot.token", .intents = 0 },
            .handshake_timeout_ms = 3_000,
            .initial_jitter = 0.0,
            .start_heartbeat = true,
        },
        .voice = .{
            .user_id = try diszig.Snowflake.parse("1"),
            .handler = .{ .context = @ptrFromInt(1), .callback = noopAction },
        },
    });

    var outcome: []const u8 = "init-ok";
    if (result) |client_value| {
        var client = client_value;
        client.deinit();
    } else |err| {
        outcome = if (err == error.OutOfMemory) "oom" else @errorName(err);
    }

    var stdout_buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    try stdout.interface.print("{s}\n", .{outcome});
    try stdout.interface.flush();

    if (debug_allocator.deinit() == .leak) return error.Leak;
}
