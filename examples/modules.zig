//! One-client integration example: REST-only client plus the cache-independent
//! helpers (collector, paginator, transcript, snapshot, queue). No network
//! request is made and no token is embedded.

const std = @import("std");
const diszig = @import("diszig");

pub fn main() !void {
    var threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer threaded.deinit();
    const allocator = std.heap.page_allocator;
    const io = threaded.io();

    var client = try diszig.client.Client.init(allocator, io, .{
        .rest = .{ .api_version = .v10 },
    });
    defer client.deinit();

    var collector = try diszig.client.Collector.init(allocator, .{ .max_items = 4 }, 0);
    defer collector.deinit();
    _ = try collector.push(
        "MESSAGE_CREATE",
        1,
        "{\"op\":0,\"t\":\"MESSAGE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"channel_id\":\"2\",\"content\":\"hi\"}}",
        0,
    );

    var paginator = try diszig.client.pagination.Paginator.init(
        try diszig.Snowflake.parse("1"),
        7,
        3,
        0,
    );
    var control: [100]u8 = undefined;
    const control_id = try paginator.encodeId(&control, "pages", .next);
    _ = try paginator.handle("pages", control_id, try diszig.Snowflake.parse("1"), 0);

    var roles = [_]diszig.client.managers.Role{.{
        .id = try diszig.Snowflake.parse("3"),
        .guild_id = try diszig.Snowflake.parse("1"),
        .name = try allocator.dupe(u8, "moderator"),
        .permissions = 2048,
    }};
    defer roles[0].deinit(allocator);
    var snapshot = try diszig.client.snapshot.Snapshot.build(allocator, 1, 0, false, &roles, &.{});
    defer snapshot.deinit(allocator);
    var encoded: [1024]u8 = undefined;
    const snapshot_bytes = try snapshot.encode(&encoded);

    var messages = [_]diszig.client.managers.Message{.{
        .id = try diszig.Snowflake.parse("10"),
        .author_id = try diszig.Snowflake.parse("11"),
        .content = .{ .value = @constCast("hello") },
    }};
    var transcript_buffer: [512]u8 = undefined;
    const transcript = try diszig.client.transcript.writeText(
        &transcript_buffer,
        &messages,
        .{ .can_read = true },
        .{},
    );

    var queue = try diszig.client.queue.Queue.init(allocator, 2);
    defer queue.deinit();
    try queue.push(.{
        .id = 1,
        .title = try allocator.dupe(u8, "track"),
        .source = try allocator.dupe(u8, "https://example.invalid/audio"),
    });
    var track = try queue.pop();
    defer track.deinit(allocator);

    std.debug.print("collector={d} page={d} snapshot={d} transcript={d} queue={d}\n", .{
        collector.entries().len,
        paginator.page,
        snapshot_bytes.len,
        transcript.len,
        track.id,
    });
}
