//! Public-path tests and loopback probe for the optional REST proxy handler.
//!
//! The probe (built as `proxy_probe`) is driven by `tests/rest/proxy_fixture.py`
//! through `zig build proxy`. It never opens a listener: the Python fixture owns
//! the loopback HTTP server and the probe behaves like an embedding host calling
//! the handler for one already-parsed request.

const std = @import("std");
const rest = @import("rest");
const proxy = rest.proxy;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) return; // no arguments: deliberately do nothing
    if (args.len < 3) return error.MissingArguments;

    const mode = args[1];
    const port = try std.fmt.parseInt(u16, args[2], 10);
    var base_buffer: [64]u8 = undefined;
    const base = try std.fmt.bufPrint(&base_buffer, "http://127.0.0.1:{d}", .{port});

    if (std.mem.eql(u8, mode, "safe-get")) {
        var client = try clientFor(init, base, 30_000);
        defer client.deinit();
        var handler = try proxy.Handler.init(&client, .{});
        var response = try handler.handle(.{
            .method = .GET,
            .target = "/api/v10/users/@me",
            .headers = &.{.{ .name = "accept", .value = "application/json" }},
        });
        defer response.deinit();
        if (response.status != 200) return error.UnexpectedStatus;
        try emit(init, "status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "write")) {
        var client = try clientFor(init, base, 30_000);
        defer client.deinit();
        var handler = try proxy.Handler.init(&client, .{});
        const headers = [_]proxy.Header{
            .{ .name = "content-type", .value = "application/json" },
            .{ .name = "accept", .value = "application/json" },
            .{ .name = "x-audit-log-reason", .value = "cleanup" },
        };
        var response = try handler.handle(.{
            .method = .POST,
            .target = "/api/v10/channels/2/messages",
            .headers = &headers,
            .body = "{\"content\":\"hello\"}",
        });
        defer response.deinit();
        if (response.status != 200) return error.UnexpectedStatus;
        try emit(init, "status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "ratelimit")) {
        var client = try clientFor(init, base, 30_000);
        defer client.deinit();
        var handler = try proxy.Handler.init(&client, .{});
        var response = try handler.handle(.{
            .method = .GET,
            .target = "/api/v10/rate",
        });
        defer response.deinit();
        if (response.status != 429) return error.UnexpectedStatus;
        if (response.retry_after_seconds != 3) return error.WrongRetryAfter;
        try emit(init, "status={d} retry={?d}\n", .{
            response.status,
            response.retry_after_seconds,
        });
    } else if (std.mem.eql(u8, mode, "timeout")) {
        // Prime the same route with a real 429, then shrink admission to zero.
        // The handler's attempt fails before sending and must surface as 504.
        var client = try clientFor(init, base, 0);
        defer client.deinit();
        var prime = try client.send(.GET, "/rate", .{});
        prime.deinit();
        var handler = try proxy.Handler.init(&client, .{});
        var response = try handler.handle(.{
            .method = .GET,
            .target = "/api/v10/rate",
        });
        defer response.deinit();
        if (response.status != 504) return error.UnexpectedStatus;
        try emit(init, "status={d} body={s}\n", .{ response.status, response.body });
    } else if (std.mem.eql(u8, mode, "negatives")) {
        var client = try clientFor(init, base, 30_000);
        defer client.deinit();
        var handler = try proxy.Handler.init(&client, .{});

        const content_type = [_]proxy.Header{.{ .name = "content-type", .value = "application/json" }};
        const duplicate_type = [_]proxy.Header{
            .{ .name = "content-type", .value = "application/json" },
            .{ .name = "Content-Type", .value = "application/json" },
        };
        const inbound_auth = [_]proxy.Header{.{ .name = "Authorization", .value = "Bot attacker" }};
        const transfer = [_]proxy.Header{.{ .name = "Transfer-Encoding", .value = "chunked" }};
        const bad_length = [_]proxy.Header{.{ .name = "Content-Length", .value = "9" }};
        const huge_value = try arena.alloc(u8, 9000);
        @memset(huge_value, 'a');
        const huge_header = [_]proxy.Header{.{ .name = "accept", .value = huge_value }};

        const cases = [_]proxy.Request{
            .{ .method = .GET, .target = "https://evil.test/api/v10/users/@me" },
            .{ .method = .GET, .target = "//evil.test/api/v10/users/@me" },
            .{ .method = .GET, .target = "/api/v10/../users/@me" },
            .{ .method = .GET, .target = "/api/v10/%2e%2e/users/@me" },
            .{ .method = .GET, .target = "/api/v10/%252e%252e/users/@me" },
            .{ .method = .GET, .target = "/api/v9/users/@me" },
            .{ .method = .GET, .target = "/api/v10x/users/@me" },
            .{ .method = .GET, .target = "/api/v10/users/%zz" },
            .{ .method = .GET, .target = "/api/v10/users/@me#fragment" },
            .{ .method = .GET, .target = "/api/v10/webhooks/1/tok" },
            .{ .method = .GET, .target = "/api/v10/oauth2/token" },
            .{ .method = .GET, .target = "/api/v10/interactions/1/tok/callback" },
            .{ .method = .GET, .target = "/api/v10/applications/10/activity-instances/abc" },
            .{ .method = .CONNECT, .target = "/api/v10/users/@me" },
            .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &inbound_auth },
            .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &transfer },
            .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &bad_length },
            .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &duplicate_type, .body = "{}" },
            .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &huge_header },
        };
        for (cases) |request| {
            var response = try handler.handle(request);
            defer response.deinit();
            if (response.status != 400) return error.ExpectedRejection;
        }

        const oversized = try arena.alloc(u8, 1024 * 1024 + 1);
        @memset(oversized, 'a');
        var too_big = try handler.handle(.{
            .method = .POST,
            .target = "/api/v10/channels/2/messages",
            .headers = &content_type,
            .body = oversized,
        });
        defer too_big.deinit();
        if (too_big.status != 400) return error.ExpectedRejection;

        try emit(init, "negatives=ok\n", .{});
    } else {
        return error.UnknownMode;
    }
}

fn clientFor(init: std.process.Init, base: []const u8, admission_wait_ms: u64) !rest.Client {
    return rest.Client.init(init.gpa, init.io, .{
        .base_url = base,
        .auth = .{ .bot = "proxy-token" },
        .max_response_bytes = 4096,
        .max_admission_wait_ms = admission_wait_ms,
    });
}

fn emit(init: std.process.Init, comptime format: []const u8, args: anytype) !void {
    var buffer: [512]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &buffer);
    try writer.interface.print(format, args);
    try writer.interface.flush();
}

test "public handler surface is constructible" {
    var client = try rest.Client.init(std.testing.allocator, std.testing.io, .{
        .base_url = "http://127.0.0.1:1",
        .auth = .{ .bot = "abc" },
    });
    defer client.deinit();

    const handler = try proxy.Handler.init(&client, .{});
    try std.testing.expectEqual(@as(usize, 2048), handler.options.max_target_bytes);

    const alias = try proxy.proxyRequests(&client, .{ .max_body_bytes = 2048 });
    try std.testing.expectEqual(@as(usize, 2048), alias.options.max_body_bytes);
    try std.testing.expect(proxy.version.len > 0);
}

test "rejections happen before any transport call" {
    var client = try rest.Client.init(std.testing.allocator, std.testing.io, .{
        .base_url = "http://127.0.0.1:1",
        .auth = .{ .bot = "abc" },
    });
    defer client.deinit();
    var handler = try proxy.Handler.init(&client, .{});

    var response = try handler.handle(.{
        .method = .GET,
        .target = "/api/v10/webhooks/1/tok",
    });
    defer response.deinit();
    try std.testing.expectEqual(@as(u16, 400), response.status);
    try std.testing.expect(std.mem.indexOf(u8, response.body, "Invalid proxy request") != null);
}
