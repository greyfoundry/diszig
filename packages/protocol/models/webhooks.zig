//! Webhook object models.
//!
//! The token is a credential. Models retain it only because the wire can send
//! it; the client snapshot never stores the token and exposes `has_token`
//! instead so it cannot leak through logs or accidental copies.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const users = @import("users.zig");

pub const WebhookType = enum(u8) {
    incoming = 1,
    channel_follower = 2,
    application = 3,
};

pub const InboundWebhookType = json.InboundEnum(WebhookType);

pub const WebhookResponse = struct {
    id: Snowflake,
    type: InboundWebhookType,
    guild_id: ?Snowflake,
    channel_id: ?Snowflake,
    name: ?[]const u8,
    avatar: ?[]const u8,
    token: ?[]const u8 = null,
    application_id: ?Snowflake = null,
    user: ?users.UserResponse = null,
    source_guild: ?std.json.Value = null,
    source_channel: ?std.json.Value = null,
    url: ?[]const u8 = null,
};

test "webhook object parses unknown types without failing" {
    var parsed = try std.json.parseFromSlice(
        WebhookResponse,
        std.testing.allocator,
        \\{"id":"1","type":99,"guild_id":null,"channel_id":"2","name":"hook","avatar":null}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?WebhookType, null), parsed.value.type.known());
    try std.testing.expectEqualStrings("hook", parsed.value.name.?);
}
