//! Owned-runtime saturation probe.
//!
//! The fixture sends Hello, reads Identify and a slow dispatch. This probe owns
//! a dispatch worker; the handler blocks while the pump loop keeps reading and
//! the heartbeat thread keeps sending. The fixture verifies heartbeats arrived
//! and the handler eventually finished.

const std = @import("std");
const diszig = @import("diszig");

const SlowHandler = struct {
    io: std.Io,
    finished: std.atomic.Value(bool) = .init(false),

    fn callback(context: *anyopaque, _: diszig.gateway.events.Event) anyerror!void {
        const self: *SlowHandler = @ptrCast(@alignCast(context));
        try std.Io.sleep(self.io, .fromMilliseconds(600), .awake);
        self.finished.store(true, .release);
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) return error.MissingArguments;
    const port = try std.fmt.parseInt(u16, args[1], 10);

    var url_buffer: [64]u8 = undefined;
    const url = try std.fmt.bufPrint(&url_buffer, "ws://127.0.0.1:{d}/", .{port});
    if (args.len > 2) return runRecovery(init, url, args[2]);

    var client = try diszig.client.Client.init(init.gpa, init.io, .{
        .gateway = .{
            .url = url,
            .identify = .{ .token = "bot.token", .intents = 0 },
            .handshake_timeout_ms = 3_000,
            .initial_jitter = 0.0,
            .start_heartbeat = true,
        },
    });
    defer client.deinit();

    var slow = SlowHandler{ .io = init.io };
    _ = try client.on(&slow, SlowHandler.callback);
    try client.startDispatch();

    while (true) {
        const result = client.pump(init.gpa) catch break;
        if (result == .closed) break;
    }

    client.stopDispatch();
    const count = try client.heartbeatCount();
    var stdout_buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    try stdout.interface.print("heartbeats={d} finished={s}\n", .{
        count,
        if (slow.finished.load(.acquire)) "yes" else "no",
    });
    try stdout.interface.flush();
}

const Gate = struct {
    calls: usize = 0,
    deny: bool,

    fn acquire(context: *anyopaque, _: diszig.sharding.ShardId) anyerror!void {
        const self: *Gate = @ptrCast(@alignCast(context));
        self.calls += 1;
        if (self.deny and self.calls > 1) return error.IdentifyDenied;
    }
};

fn stopLater(client: *diszig.client.Client, io: std.Io) void {
    std.Io.sleep(io, .fromMilliseconds(300), .awake) catch return;
    client.stop();
}

fn runRecovery(init: std.process.Init, url: []const u8, mode: []const u8) !void {
    var gate = Gate{ .deny = std.mem.eql(u8, mode, "deny") };
    var client = try diszig.client.Client.init(init.gpa, init.io, .{
        .gateway = .{
            .url = url,
            .identify = .{ .token = "fixture-token", .intents = 0 },
            .handshake_timeout_ms = 1500,
            .initial_jitter = 0.5,
            .identify_gate = .{ .context = &gate, .acquire = Gate.acquire },
        },
    });
    defer client.deinit();
    const cancel = std.mem.eql(u8, mode, "cancel");
    const stopper = if (cancel) try std.Thread.spawn(.{}, stopLater, .{ &client, init.io }) else null;
    defer if (stopper) |thread| thread.join();
    var outcome: []const u8 = "stopped";
    client.runManaged(init.gpa, .{
        .base_ms = if (cancel) 5000 else 5,
        .max_ms = 5000,
        .max_attempts = if (std.mem.eql(u8, mode, "exhausted")) 0 else 3,
    }) catch |err| {
        outcome = @errorName(err);
    };
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try stdout.interface.print("outcome={s} identifies={d}\n", .{ outcome, gate.calls });
    try stdout.interface.flush();
}
