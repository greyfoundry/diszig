//! Session wire models used by READY/RESUMED.

const std = @import("std");
const Snowflake = @import("../snowflake.zig").Snowflake;
const shared = @import("shared.zig");

/// Guilds start unavailable after READY; GUILD_CREATE supplies the full object.
pub const UnavailableGuild = struct {
    id: Snowflake,
    unavailable: ?bool = null,
};

/// Partial application object sent in READY.
pub const ReadyApplication = struct {
    id: Snowflake,
    flags: ?u64 = null,
    flags_new: ?u64 = null,
};

/// Typed READY payload. `user`, `guilds` and `application` have defaults so a
/// partial or older payload is retained rather than rejected; absence must be
/// treated as partial state, not as empty data.
pub const Ready = struct {
    v: u8 = 0,
    user: ?shared.User = null,
    guilds: []UnavailableGuild = &.{},
    session_id: []const u8,
    resume_gateway_url: []const u8,
    shard: ?[2]u16 = null,
    application: ?ReadyApplication = null,

    pub fn validateShard(self: Ready) error{InvalidShard}!void {
        if (self.shard) |shard| {
            if (shard[1] == 0 or shard[0] >= shard[1]) return error.InvalidShard;
        }
    }
};

test "ready parses user, guilds, shard and application" {
    var parsed = try std.json.parseFromSlice(Ready, std.testing.allocator,
        \\{"v":10,"user":{"id":"1","username":"bot"},"guilds":[{"id":"2","unavailable":true}],"session_id":"s","resume_gateway_url":"wss://r","shard":[0,2],"application":{"id":"1","flags":0}}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u8, 10), parsed.value.v);
    try std.testing.expectEqual(@as(usize, 1), parsed.value.guilds.len);
    try std.testing.expectEqual(@as(u16, 2), parsed.value.shard.?[1]);
    try parsed.value.validateShard();
}

test "ready shard validation and partial payloads" {
    var parsed = try std.json.parseFromSlice(Ready, std.testing.allocator,
        \\{"session_id":"s","resume_gateway_url":"wss://r"}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?shared.User, null), parsed.value.user);
    try std.testing.expectEqual(@as(usize, 0), parsed.value.guilds.len);

    try std.testing.expectError(error.InvalidShard, (Ready{
        .session_id = "s",
        .resume_gateway_url = "r",
        .shard = .{ 2, 2 },
    }).validateShard());
}
