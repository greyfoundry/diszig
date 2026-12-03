//! Webhook endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const webhooks = diszig.rest.endpoints.webhooks;

test "webhook paths and token encoding" {
    const id = try diszig.Snowflake.parse("1");
    const channel = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/webhooks/1", try webhooks.webhookPath(&buffer, id));
    try std.testing.expectEqualStrings("/webhooks/1/tok", try webhooks.webhookTokenPath(&buffer, id, "tok"));
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok%2Fen",
        try webhooks.webhookTokenPath(&buffer, id, "tok/en"),
    );
    try std.testing.expectEqualStrings("/channels/2/webhooks", try webhooks.channelWebhooksPath(&buffer, channel));
}

test "webhook routes split bot and token auth" {
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.bot, webhooks.get_webhook.auth);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.webhook, webhooks.get_webhook_with_token.auth);
    try std.testing.expectEqual(std.http.Method.PATCH, webhooks.patch_webhook.method);
    try std.testing.expectEqual(std.http.Method.DELETE, webhooks.delete_webhook.method);
}

test "webhook creation and platform token paths" {
    const id = try diszig.Snowflake.parse("1");
    const channel = try diszig.Snowflake.parse("2");
    const thread = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/channels/2/webhooks", try webhooks.channelWebhooksPath(&buffer, channel));
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/github",
        try webhooks.webhookTokenSubPath(&buffer, id, "tok", "github", .{}),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/github?wait=true&thread_id=3",
        try webhooks.webhookTokenSubPath(&buffer, id, "tok", "github", .{ .wait = true, .thread_id = thread }),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/slack",
        try webhooks.webhookTokenSubPath(&buffer, id, "tok", "slack", .{}),
    );
    try std.testing.expectEqualStrings(
        "/webhooks/1/tok/slack?wait=false&thread_id=3",
        try webhooks.webhookTokenSubPath(&buffer, id, "tok", "slack", .{ .wait = false, .thread_id = thread }),
    );
    try std.testing.expectEqual(std.http.Method.POST, webhooks.create_webhook.method);
}
