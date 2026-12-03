const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return error.MissingArguments;
    const mode = args[1];
    const port = try std.fmt.parseInt(u16, args[2], 10);

    var base_buffer: [64]u8 = undefined;
    const base = try std.fmt.bufPrint(&base_buffer, "http://127.0.0.1:{d}", .{port});

    // The global-429 modes deliberately bound admission so a server-advertised
    // minute cannot turn this probe into a one-minute sleep.
    const admission_wait_ms: u64 = if (std.mem.eql(u8, mode, "global-deadline")) 50 else 2000;

    var client = try diszig.rest.Client.init(init.gpa, init.io, .{
        .base_url = base,
        .auth = .{ .bearer = "abc" },
        .max_response_bytes = 4096,
        .max_admission_wait_ms = admission_wait_ms,
    });
    defer client.deinit();

    var stdout_buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);

    if (std.mem.eql(u8, mode, "get")) {
        var response = try client.send(.GET, "/ok", .{});
        defer response.deinit();
        try stdout.interface.print("status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "redirect")) {
        var response = try client.send(.GET, "/redirect", .{});
        defer response.deinit();
        try stdout.interface.print("status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "cross")) {
        _ = client.send(.GET, "/cross", .{}) catch |err| {
            try stdout.interface.print("error={s}\n", .{@errorName(err)});
            try stdout.interface.flush();
            return;
        };
        return error.ExpectedCrossOriginFailure;
    } else if (std.mem.eql(u8, mode, "retry")) {
        var response = try client.sendRetry(.GET, "/retry", .{}, .safe, .{
            .max_attempts = 2,
            .base_delay_ms = 10,
            .max_delay_ms = 20,
        });
        defer response.deinit();
        try stdout.interface.print("status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "rate")) {
        var response = try client.sendRetry(.GET, "/rate", .{}, .safe, .{
            .max_attempts = 1,
            .base_delay_ms = 1,
            .total_deadline_ms = 1000,
        });
        defer response.deinit();
        try stdout.interface.print("status={d} retry={?d}\n", .{ response.status, response.rate.retry_after_ms });
    } else if (std.mem.eql(u8, mode, "user")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        var user = (try facade.fetchUser(try diszig.Snowflake.parse("1"), .{})) orelse return error.MissingUser;
        defer user.deinit(init.gpa);
        try stdout.interface.print("user={s}\n", .{user.username.?});
    } else if (std.mem.eql(u8, mode, "fetch-message")) {
        var facade = try diszig.client.Client.init(init.gpa, init.io, .{
            .rest = .{
                .base_url = base,
                .auth = .{ .bearer = "abc" },
                .max_response_bytes = 4096,
            },
        });
        defer facade.deinit();
        const channel = try diszig.Snowflake.parse("2");
        const message = try diszig.Snowflake.parse("3");
        var first = (try facade.fetchMessage(channel, message, .{})) orelse return error.MissingMessage;
        defer first.deinit(init.gpa);
        var second = (try facade.fetchMessage(channel, message, .{})) orelse return error.MissingMessage;
        defer second.deinit(init.gpa);
        try stdout.interface.print("message={s}\n", .{first.content.get().?});
    } else if (std.mem.eql(u8, mode, "empty")) {
        var response = try client.send(.GET, "/empty", .{});
        defer response.deinit();
        try stdout.interface.print("status={d} len={d}\n", .{ response.status, response.body.len });
    } else if (std.mem.eql(u8, mode, "global-deadline")) {
        // Route A reports a 60s global 429. The bounded retry policy must fail
        // closed with the 429 instead of sleeping, and route B must never be
        // sent while the global window is open.
        var first = try client.sendRetry(.GET, "/global-429", .{}, .safe, .{
            .max_attempts = 1,
            .base_delay_ms = 1,
            .total_deadline_ms = 1000,
        });
        defer first.deinit();
        try stdout.interface.print("first={d}\n", .{first.status});
        _ = client.send(.GET, "/ok", .{}) catch |err| {
            try stdout.interface.print("error={s}\n", .{@errorName(err)});
            try stdout.interface.flush();
            return;
        };
        return error.ExpectedDeadlineExceeded;
    } else if (std.mem.eql(u8, mode, "global-wait")) {
        // Route A reports a short global 429 with a fractional body wait and a
        // coarser header wait. Route B must wait for the body-derived window
        // and then succeed, not race ahead.
        var first = try client.send(.GET, "/global-short", .{});
        defer first.deinit();
        const started_ns = std.Io.Timestamp.now(init.io, .awake).nanoseconds;
        var second = try client.send(.GET, "/ok", .{});
        defer second.deinit();
        const elapsed_ns = std.Io.Timestamp.now(init.io, .awake).nanoseconds - started_ns;
        try stdout.interface.print("first={d} status={d} body={s} waited_ms={d}\n", .{
            first.status,
            second.status,
            second.body,
            @divTrunc(elapsed_ns, std.time.ns_per_ms),
        });
    } else {
        return error.UnknownMode;
    }
    try stdout.interface.flush();
}
