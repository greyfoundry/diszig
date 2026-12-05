//! Feature-off external consumer: REST + protocol only.
//!
//! This file must compile through the package modules `rest` and `protocol`
//! alone. It deliberately does not import the `diszig` root module, Gateway,
//! client, sharding, builders, interactions or voice.

const std = @import("std");
const rest = @import("rest");
const protocol = @import("protocol");

const users = rest.endpoints.users;
const UserResponse = protocol.models.users.UserResponse;

// Includes an unknown field so the typed helper's ignore-unknown-fields
// behaviour is exercised outside the repository.
const user_json =
    \\{"id":"1","username":"consumer","discriminator":"0001","public_flags":0,
    \\"flags":0,"global_name":null,"future_field":true}
;

pub fn main(init: std.process.Init) !void {
    var client = try rest.Client.init(std.heap.page_allocator, init.io, .{
        .base_url = "http://127.0.0.1:1",
        .auth = .{ .bot = "consumer-token" },
    });
    defer client.deinit();

    var path_buffer: [64]u8 = undefined;
    const id = try protocol.Snowflake.parse("1");
    const path = try users.userPath(&path_buffer, id);

    const parsed = try rest.typed.decodeBody(UserResponse, std.heap.page_allocator, user_json, 4096);
    defer parsed.deinit();

    var stdout_buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    try stdout.interface.print(
        "rest-typed {s} {s} {s}\n",
        .{ path, parsed.value.username, client.baseUrl() },
    );
    try stdout.interface.flush();
}
