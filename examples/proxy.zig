//! Host-integrated REST proxy example.
//!
//! The application owns the HTTP listener, TLS termination and caller
//! authentication. Diszig only maps an already-authenticated request fragment
//! to one configured REST owner. This example constructs the handler and prints
//! its bounds; it deliberately does not start a listener or forward a request.
//!
//! In a real host:
//!   1. Parse and authenticate the inbound HTTP request yourself.
//!   2. Reject callers that are not authorized for this service token.
//!   3. Build `proxy.Request` from the method, origin-form target (`/api/v10/...`),
//!      allowlisted headers and bounded body.
//!   4. Call `handler.handle(request)` and write `status`, `body` and
//!      `retry_after_seconds` back to your HTTP response.
//!   5. `response.deinit()` once the bytes have been written.
//!
//! Direct REST clients that share the same bot token must use the same
//! `rest.Client`, or another owner proven to share the same scheduler. Do not
//! run an uncoordinated second client for the same token.

const std = @import("std");
const diszig = @import("diszig");
const proxy = diszig.rest.proxy;

pub fn main(init: std.process.Init) !void {
    // A real token comes from the host secret store, never from source.
    var client = try diszig.rest.Client.init(init.gpa, init.io, .{
        .api_version = .v10,
        .auth = .{ .bot = "example-token" },
    });
    defer client.deinit();

    const handler = try proxy.Handler.init(&client, .{
        .max_target_bytes = 2048,
        .max_header_count = 32,
        .max_header_bytes = 8 * 1024,
        .max_body_bytes = 1024 * 1024,
        .max_response_bytes = 1024 * 1024,
        .allow_audit_reason = true,
    });

    // This is the shape the host builds from its parsed request. It is not
    // forwarded here; the example is compile-only by design.
    const request = proxy.Request{
        .method = .GET,
        .target = "/api/v10/users/@me",
        .headers = &.{.{ .name = "accept", .value = "application/json" }},
    };

    std.debug.print(
        "proxy-handler-ready version={s} target={s} body-limit={d} response-limit={d}\n",
        .{
            proxy.version,
            request.target,
            handler.options.max_body_bytes,
            handler.options.max_response_bytes,
        },
    );
}
