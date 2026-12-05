//! Typed JSON decoding for raw REST responses.
//!
//! This is the Gateway-free typed boundary for callers that import the `rest`
//! package directly. It does not own the `Response`, does not retry, and does
//! not send requests: it only bounds and parses a body that the caller already
//! owns. The returned `std.json.Parsed(T)` owns the decoded value and must be
//! deinitialised by the caller.
//!
//! Protocol model types stay canonical. Request bodies remain caller-supplied
//! JSON; this module is the response-side counterpart only.

const std = @import("std");
const client_mod = @import("client.zig");
const rest_errors = @import("errors.zig");
const protocol = @import("protocol");

/// Decodes a successful `Response` into `T`.
///
/// Borrows `response` for the duration of the call and never frees its body.
/// A non-2xx status is rejected before parsing so an error payload cannot be
/// mistaken for a typed result; use `rest.errors` to interpret error bodies.
pub fn decode(
    comptime T: type,
    allocator: std.mem.Allocator,
    response: *const client_mod.Response,
    max_bytes: usize,
) !std.json.Parsed(T) {
    if (!(rest_errors.Status{ .code = response.status }).isSuccess()) return error.UnexpectedStatus;
    return decodeBody(T, allocator, response.body, max_bytes);
}

/// Decodes a body slice into `T`.
///
/// Unknown fields are ignored for forward compatibility, but a body larger than
/// `max_bytes` or nested deeper than the shared limit is rejected before the
/// parser allocates.
pub fn decodeBody(
    comptime T: type,
    allocator: std.mem.Allocator,
    body: []const u8,
    max_bytes: usize,
) !std.json.Parsed(T) {
    return protocol.json.parseBounded(T, allocator, body, max_bytes, .{
        .ignore_unknown_fields = true,
    });
}

const UserResponse = protocol.models.users.UserResponse;
const MessageResponse = protocol.models.messages.MessageResponse;

const user_json =
    \\{"id":"1","username":"consumer","discriminator":"0001","public_flags":0,
    \\"flags":0,"global_name":null,"future_field":true}
;

const message_json =
    \\{"type":0,"content":"hello","mentions":[],"mention_roles":[],
    \\"attachments":[],"embeds":[],"timestamp":"2026-01-01T00:00:00.000000+00:00",
    \\"edited_timestamp":null,"flags":0,"components":[],"id":"2","channel_id":"3",
    \\"author":{"id":"1","username":"author","discriminator":"0001",
    \\"public_flags":0,"flags":0,"global_name":null},"pinned":false,
    \\"mention_everyone":false,"tts":false,"unexpected":1}
;

test "decode parses a user response and ignores unknown fields" {
    var response = client_mod.Response{
        .status = 200,
        .body = try std.testing.allocator.dupe(u8, user_json),
        .allocator = std.testing.allocator,
    };
    defer response.deinit();

    const parsed = try decode(UserResponse, std.testing.allocator, &response, 4096);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("consumer", parsed.value.username);
    try std.testing.expectEqual(@as(u64, 1), parsed.value.id.toU64());
}

test "decodeBody parses a message response" {
    const parsed = try decodeBody(MessageResponse, std.testing.allocator, message_json, 8192);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("hello", parsed.value.content);
    try std.testing.expectEqualStrings("author", parsed.value.author.username);
    try std.testing.expectEqual(@as(u64, 3), parsed.value.channel_id.toU64());
}

test "decode rejects malformed, oversized and non-success inputs" {
    // Not JSON at all.
    try std.testing.expectError(
        error.SyntaxError,
        decodeBody(UserResponse, std.testing.allocator, "not json", 4096),
    );
    // Valid JSON but missing required model fields.
    try std.testing.expectError(
        error.MissingField,
        decodeBody(UserResponse, std.testing.allocator, "{\"id\":\"1\"}", 4096),
    );
    // Body bound is enforced before parsing.
    try std.testing.expectError(
        error.InputTooLarge,
        decodeBody(UserResponse, std.testing.allocator, user_json, user_json.len - 1),
    );
    // A status outside 2xx is rejected before the body is inspected.
    var response = client_mod.Response{
        .status = 500,
        .body = try std.testing.allocator.dupe(u8, user_json),
        .allocator = std.testing.allocator,
    };
    defer response.deinit();
    try std.testing.expectError(
        error.UnexpectedStatus,
        decode(UserResponse, std.testing.allocator, &response, 4096),
    );
}

fn decodeAllocating(allocator: std.mem.Allocator) !void {
    const parsed = try decodeBody(UserResponse, allocator, user_json, 4096);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("consumer", parsed.value.username);
}

test "allocation failure during decode is leak free" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, decodeAllocating, .{});
}
