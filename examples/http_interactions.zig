//! HTTP interaction classification example. Signature verification needs the
//! application's public key and the exact request bytes; this example only shows
//! the verified-body path. Compile with `zig build examples`.

const std = @import("std");
const diszig = @import("diszig");
const interactions = diszig.interactions;

pub fn main() !void {
    const body = "{\"type\":1}";
    const interaction_type = try interactions.http.classify(std.heap.page_allocator, body);
    std.debug.print("verified interaction type: {s}\n", .{@tagName(interaction_type)});
    if (interaction_type == .ping) {
        std.debug.print("response: {s}\n", .{interactions.http.pong_response.body});
    }
}
