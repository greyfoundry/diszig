//! Invite response wire contract shared by invite lookup and channel invite
//! creation.
//!
//! The documented invite object is a union in practice: guild invites carry a
//! `guild`, group-DM invites carry recipients, and friend invites may omit
//! counters. Only `code` and `channel.id` are treated as required here; the
//! remaining documented metadata is optional so a compatible reader does not
//! fail on a stripped or group-DM response. Unknown additive fields are
//! ignored by the parser.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const users = @import("users.zig");
const resources = @import("resources.zig");

/// Partial channel object. Only the id is needed to project the invite; the
/// full channel can be fetched separately when the caller needs more.
pub const InviteChannelResponse = struct {
    id: Snowflake,
};

pub const InviteResponse = struct {
    code: []const u8,
    channel: InviteChannelResponse,
    type: ?resources.InboundInviteTypes = null,
    guild_id: ?Snowflake = null,
    inviter: ?users.UserResponse = null,
    uses: ?i64 = null,
    max_uses: ?i64 = null,
    max_age: ?i64 = null,
    temporary: ?bool = null,
    created_at: ?[]const u8 = null,
    expires_at: ?[]const u8 = null,
};

test "guild invite response keeps documented metadata" {
    var parsed = try std.json.parseFromSlice(InviteResponse, std.testing.allocator,
        \\{"type":0,"code":"abc","guild_id":"1","channel":{"id":"2","type":0,"name":"general"},"inviter":{"id":"3","username":"u","discriminator":"0","public_flags":0,"flags":0,"global_name":null},"uses":1,"max_uses":5,"max_age":3600,"temporary":false,"created_at":"2026-01-01T00:00:00Z","expires_at":"2026-01-08T00:00:00Z","future_field":true}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqualStrings("abc", parsed.value.code);
    try std.testing.expectEqual(@as(u64, 2), parsed.value.channel.id.toU64());
    try std.testing.expectEqual(@as(?u64, 1), if (parsed.value.guild_id) |id| id.toU64() else null);
    try std.testing.expectEqual(@as(?u64, 3), if (parsed.value.inviter) |user| user.id.toU64() else null);
    try std.testing.expectEqual(@as(?i64, 1), parsed.value.uses);
    try std.testing.expectEqual(@as(?i64, 3600), parsed.value.max_age);
    try std.testing.expectEqual(@as(?bool, false), parsed.value.temporary);
}

test "group DM invite response tolerates missing guild and counters" {
    var parsed = try std.json.parseFromSlice(InviteResponse, std.testing.allocator,
        \\{"code":"dm-code","channel":{"id":"7","type":3,"name":null,"recipients":[]}}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqualStrings("dm-code", parsed.value.code);
    try std.testing.expectEqual(@as(u64, 7), parsed.value.channel.id.toU64());
    try std.testing.expect(parsed.value.guild_id == null);
    try std.testing.expect(parsed.value.inviter == null);
    try std.testing.expect(parsed.value.uses == null);
    try std.testing.expect(parsed.value.expires_at == null);
}
