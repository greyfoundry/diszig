//! Compiled excerpt for `docs/client.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn initClient(init: std.process.Init, token: []const u8) !void {
    var client = try diszig.client.Client.initFromConfig(init.gpa, init.io, .{
        .token = token,
        .intents = diszig.intents.guilds,
    });
    defer client.deinit();
}

pub fn main() void {
    // An unused helper body would otherwise escape compilation.
    std.mem.doNotOptimizeAway(&cachedChannelObfuscation);
    std.debug.print("client example compiles\n", .{});
}

pub fn cachedChannelObfuscation(client: *diszig.client.Client, id: diszig.Snowflake) ?bool {
    const channel = client.managers().channel(id) orelse return null;
    return channel.isObfuscated();
}
