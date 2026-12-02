//! Systematic allocator-failure checks for public parsing and mention scanning.
//!
//! `checkAllAllocationFailures` reruns each operation with a fresh failing
//! allocator after every successful allocation, so a leaked buffer or a missing
//! `errdefer` shows up as a test failure.

const std = @import("std");
const diszig = @import("diszig");

const Payload = struct {
    content: []const u8,
    tags: [][]const u8,
};

fn parsePayload(allocator: std.mem.Allocator) !void {
    var parsed = try diszig.protocol.json.parseBounded(
        Payload,
        allocator,
        "{\"content\":\"hello\",\"tags\":[\"a\",\"b\",\"c\"]}",
        1024,
        .{},
    );
    defer parsed.deinit();
    try std.testing.expectEqualStrings("hello", parsed.value.content);
    try std.testing.expectEqual(@as(usize, 3), parsed.value.tags.len);
}

fn scanManyMentions(allocator: std.mem.Allocator) !void {
    const mentions = try diszig.builders.message.scanMentions(allocator, "<@1> <@&2> <#3> @everyone");
    defer allocator.free(mentions);
    try std.testing.expectEqual(@as(usize, 3), mentions.len);
}

fn parseOAuthToken(allocator: std.mem.Allocator) !void {
    var token = try diszig.rest.oauth2.parseAccessTokenResponse(
        allocator,
        200,
        "{\"access_token\":\"abc\",\"token_type\":\"Bearer\",\"expires_in\":3600,\"refresh_token\":\"r\",\"scope\":\"identify\"}",
    );
    defer token.deinit();
    try std.testing.expectEqualStrings("abc", token.value.access_token);
}

test "bounded JSON parsing releases every allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, parsePayload, .{});
}

test "mention scanning releases every allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, scanManyMentions, .{});
}

test "oauth token parsing releases every allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, parseOAuthToken, .{});
}

test "zero-capacity and oversized inputs fail before allocation" {
    try std.testing.expectError(
        error.InputTooLarge,
        diszig.protocol.json.parseBounded(Payload, std.testing.allocator, "{}", 1, .{}),
    );
    try std.testing.expectError(
        error.InvalidMention,
        diszig.builders.message.scanMentions(std.testing.allocator, "<@1"),
    );
}
