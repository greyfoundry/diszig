//! REST-layer types. Transport and endpoint modules are added when implemented.

const std = @import("std");

pub const audit = @import("audit.zig");
pub const cdn = @import("cdn.zig");
pub const client = @import("client.zig");
pub const endpoints = @import("endpoints/root.zig");
pub const errors = @import("errors.zig");
pub const limiter = @import("limiter.zig");
pub const multipart = @import("multipart.zig");
pub const oauth2 = @import("oauth2.zig");
pub const pagination = @import("pagination.zig");
pub const request = @import("request.zig");
pub const retry = @import("retry.zig");
pub const routes = @import("routes.zig");
pub const transport = @import("transport.zig");
pub const typed = @import("typed.zig");
pub const proxy = @import("proxy.zig");

pub const Client = client.Client;
pub const Auth = client.Auth;
pub const Response = client.Response;

test {
    std.testing.refAllDecls(@This());
}
