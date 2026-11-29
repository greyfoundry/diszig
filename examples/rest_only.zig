//! REST-only client example. No Gateway session is created and no request is
//! made. Credentials belong in the caller's environment or secret store.

const std = @import("std");
const diszig = @import("diszig");

pub fn main() !void {
    var threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer threaded.deinit();

    var client = try diszig.client.Client.init(std.heap.page_allocator, threaded.io(), .{
        .rest = .{ .api_version = .v10 },
    });
    defer client.deinit();

    std.debug.print("rest-only={any} api={s} gateway={any}\n", .{
        client.isRestOnly(),
        client.rest.apiVersion().path(),
        client.gateway,
    });
}
