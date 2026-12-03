//! Interaction endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const interactions = diszig.rest.endpoints.interactions;

test "interaction and webhook paths keep @original literal and encode tokens" {
    const id = try diszig.Snowflake.parse("1");
    const message = try diszig.Snowflake.parse("2");
    var buffer: [320]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/webhooks/1/tok%2Fen/messages/@original",
        try interactions.originalPath(&buffer, id, "tok/en", .{}),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/messages/@original?thread_id=2",
        try interactions.originalPath(&buffer, id, "tok", .{ .thread_id = message }),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/messages/2",
        try interactions.webhookMessagePath(&buffer, id, "tok", message, .{}),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/messages/2?thread_id=2",
        try interactions.webhookMessagePath(&buffer, id, "tok", message, .{ .thread_id = message }),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/messages/@original?thread_id=2&with_components=true",
        try interactions.originalEditPath(&buffer, id, "tok", .{ .thread_id = message, .with_components = true }),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/messages/2?with_components=false",
        try interactions.webhookMessageEditPath(&buffer, id, "tok", message, .{ .with_components = false }),
    );
    try std.testing.expectEqualStrings(
        "/interactions/1/tok/callback",
        try interactions.callbackPath(&buffer, id, "tok", .{}),
    );
    try std.testing.expectEqualStrings(
        "/interactions/1/tok/callback?with_response=true",
        try interactions.callbackPath(&buffer, id, "tok", .{ .with_response = true }),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok?wait=true&thread_id=2&with_components=true",
        try interactions.executePath(&buffer, id, "tok", .{
            .wait = true,
            .thread_id = message,
            .with_components = true,
        }),
    );
    try std.testing.expectEqual(std.http.Method.POST, interactions.interaction_callback.method);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.webhook, interactions.get_original.auth);
}
