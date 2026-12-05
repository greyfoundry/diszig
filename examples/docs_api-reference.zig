//! Compiled excerpt for `docs/api-reference.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn currentUser(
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

    std.debug.print("{s}\n", .{user.value.username});
}

pub fn main() void {
    std.debug.print("api reference example compiles\n", .{});
}
