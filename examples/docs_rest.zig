//! Compile-checked REST examples for `docs/guides/rest.mdx`.
//!
//! No function is called at runtime; `main` only prints a summary so the
//! example can be installed by `zig build examples`.

const std = @import("std");
const diszig = @import("diszig");

pub fn fetchCurrent(
    allocator: std.mem.Allocator,
    io: std.Io,
    token: []const u8,
) !void {
    var client = try diszig.rest.Client.init(allocator, io, .{
        .api_version = .v10,
        .auth = .{ .bot = token },
    });
    defer client.deinit();

    var path_buffer: [64]u8 = undefined;
    var response = try diszig.rest.endpoints.users.getCurrent(&client, &path_buffer);
    defer response.deinit();

    const user = try diszig.rest.typed.decode(
        diszig.protocol.models.users.UserResponse,
        allocator,
        &response,
        64 * 1024,
    );
    defer user.deinit();

    std.debug.print("logged in as {s}\n", .{user.value.username});
}

pub fn rawGet(client: *diszig.rest.Client) !void {
    var response = try client.send(.GET, "/users/@me", .{});
    defer response.deinit();

    if (response.status != 200) {
        std.debug.print("request failed: {d} {s}\n", .{
            response.status,
            response.body,
        });
        return error.UnexpectedStatus;
    }
}

pub fn rawPost(client: *diszig.rest.Client) !void {
    var response = try client.send(.POST, "/channels/123/messages", .{
        .body = "{\"content\":\"hello\"}",
        .extra_headers = &.{
            .{ .name = "content-type", .value = "application/json" },
        },
    });
    defer response.deinit();
}

pub fn retryGet(client: *diszig.rest.Client) !void {
    var response = try client.sendRetry(
        .GET,
        "/users/@me",
        .{},
        .safe,
        .{},
    );
    defer response.deinit();
}

pub fn uploadReport(
    allocator: std.mem.Allocator,
    io: std.Io,
    token: []const u8,
    channel_id: diszig.Snowflake,
) !void {
    var client = try diszig.rest.Client.init(allocator, io, .{
        .api_version = .v10,
        .auth = .{ .bot = token },
    });
    defer client.deinit();

    var path_buffer: [128]u8 = undefined;

    const payload = "{\"content\":\"report attached\"}";
    const files = [_]diszig.client.uploads.Upload{
        .{
            .filename = "report.txt",
            .content_type = "text/plain",
            .bytes = "hello",
        },
    };

    const body_len = try diszig.client.uploads.bodyLen(payload, &files, "diszig-boundary", .{});
    const body = try allocator.alloc(u8, body_len);
    defer allocator.free(body);

    var response = try diszig.client.uploads.send(
        &client,
        &path_buffer,
        body,
        channel_id,
        payload,
        &files,
        "diszig-boundary",
        .{},
    );
    defer response.deinit();
    std.debug.print("upload status {d}\n", .{response.status});
}

pub fn updateEventWebhook(client: *diszig.rest.Client, allocator: std.mem.Allocator) !void {
    const form: diszig.protocol.models.applications.ApplicationUpdateFormPartial = .{
        .event_webhooks_status = .enabled,
    };
    const body = try std.json.Stringify.valueAlloc(allocator, form, .{ .emit_null_optional_fields = false });
    defer allocator.free(body);
    var path_buffer: [64]u8 = undefined;
    var response = try diszig.rest.endpoints.applications.updateCurrent(client, &path_buffer, body);
    defer response.deinit();
    if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
}

pub fn main() void {
    // Analyze the documented request helper without sending a request.
    std.mem.doNotOptimizeAway(&updateEventWebhook);
    std.debug.print("rest examples compile\n", .{});
}
