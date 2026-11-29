//! Minimal client facade example. REST-only mode never initializes a WebSocket
//! session. A gateway client uses the same facade with `.gateway` set.
//! Compile with `zig build examples`; it performs no network request.

const std = @import("std");
const diszig = @import("diszig");

pub fn main() !void {
    var threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer threaded.deinit();

    var client = try diszig.client.Client.init(std.heap.page_allocator, threaded.io(), .{});
    defer client.deinit();

    std.debug.print("rest-only={any} shard={d}/{d} api={s}\n", .{
        client.isRestOnly(),
        client.shardId().id,
        client.shardId().total,
        client.rest.apiVersion().path(),
    });
}
