//! Webhook update wire model.

const std = @import("std");
const Snowflake = @import("../snowflake.zig").Snowflake;

pub const WebhooksUpdate = struct {
    guild_id: Snowflake,
    channel_id: Snowflake,
};

test "webhooks update requires both ids" {
    var parsed = try std.json.parseFromSlice(WebhooksUpdate, std.testing.allocator,
        \\{"guild_id":"1","channel_id":"2"}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u64, 2), parsed.value.channel_id.toU64());

    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(WebhooksUpdate, std.testing.allocator, "{\"guild_id\":\"1\"}", .{}),
    );
}
