//! Gateway shard assignment and guild routing.
//!
//! Shards are identified by `(id, total)` with `0 <= id < total`. Guilds are
//! routed with the documented `(guild_id >> 22) % total` formula. Events without
//! a guild id (DMs, subscriptions, entitlements) are only delivered to shard 0.

const std = @import("std");
const Snowflake = @import("protocol").Snowflake;

pub const Error = error{
    InvalidTotal,
    OutOfRangeShard,
    DuplicateShard,
    EmptySubset,
};

pub const max_shards: u16 = 65_535;
const bitset_bytes = (@as(usize, max_shards) + 1 + 7) / 8;

pub const ShardId = struct {
    id: u16,
    total: u16,

    pub fn init(id: u16, total: u16) Error!ShardId {
        if (total == 0) return error.InvalidTotal;
        if (id >= total) return error.OutOfRangeShard;
        return .{ .id = id, .total = total };
    }
};

/// The set of shards owned by this process plus the total shard count. `total`
/// is always the full shard count, not the owned count, so routing is exact.
pub const ShardSet = struct {
    total: u16,
    count: u16,
    owned: [bitset_bytes]u8,

    pub fn all(total: u16) Error!ShardSet {
        if (total == 0) return error.InvalidTotal;
        var set = ShardSet{
            .total = total,
            .count = total,
            .owned = @splat(0),
        };
        var id: u16 = 0;
        while (id < total) : (id += 1) set.mark(id);
        return set;
    }

    /// Explicit subset. Duplicates and out-of-range ids are rejected before any
    /// connection is opened; an empty subset owns nothing and is rejected.
    pub fn subset(total: u16, ids: []const u16) Error!ShardSet {
        if (total == 0) return error.InvalidTotal;
        if (ids.len == 0) return error.EmptySubset;
        var set = ShardSet{
            .total = total,
            .count = 0,
            .owned = @splat(0),
        };
        for (ids) |id| {
            if (id >= total) return error.OutOfRangeShard;
            if (set.owns(id)) return error.DuplicateShard;
            set.mark(id);
            set.count += 1;
        }
        return set;
    }

    pub fn owns(self: *const ShardSet, id: u16) bool {
        if (id >= self.total) return false;
        return (self.owned[id / 8] & (@as(u8, 1) << @intCast(id % 8))) != 0;
    }

    fn mark(self: *ShardSet, id: u16) void {
        self.owned[id / 8] |= (@as(u8, 1) << @intCast(id % 8));
    }

    /// Documented routing formula. The shift is unsigned.
    pub fn guildShard(self: ShardSet, guild_id: Snowflake) u16 {
        return @intCast((guild_id.toU64() >> 22) % self.total);
    }

    /// Guild events use the formula; events without a guild id go to shard 0.
    pub fn route(self: ShardSet, guild_id: ?Snowflake) u16 {
        const id = guild_id orelse return 0;
        return self.guildShard(id);
    }

    /// Returns the owning shard only when this process actually owns it.
    pub fn routeOwned(self: ShardSet, guild_id: ?Snowflake) ?u16 {
        const id = self.route(guild_id);
        if (!self.owns(id)) return null;
        return id;
    }
};

/// Single-shard convenience: shard 0 of one.
pub fn single() ShardId {
    return .{ .id = 0, .total = 1 };
}

test "documented routing formula covers guilds exactly once" {
    const set = try ShardSet.all(3);
    var counts: [3]u32 = @splat(0);
    var buffer: [20]u8 = undefined;
    var index: u32 = 0;
    while (index < 300) : (index += 1) {
        // Vary the high bits that the shard formula actually consumes.
        const raw = @as(u64, index) << 22;
        const text = try std.fmt.bufPrint(&buffer, "{d}", .{raw});
        const snowflake = try Snowflake.parse(text);
        const shard = set.guildShard(snowflake);
        try std.testing.expect(shard < 3);
        counts[shard] += 1;
    }
    for (counts) |count| try std.testing.expect(count > 0);

    const known = try Snowflake.parse("41771983423143937");
    try std.testing.expectEqual(@as(u16, (41771983423143937 >> 22) % 3), set.guildShard(known));
}

test "shard validation rejects zero totals, out-of-range and duplicates" {
    try std.testing.expectError(error.InvalidTotal, ShardId.init(0, 0));
    try std.testing.expectError(error.OutOfRangeShard, ShardId.init(3, 3));
    try std.testing.expectError(error.InvalidTotal, ShardSet.all(0));
    try std.testing.expectError(error.OutOfRangeShard, ShardSet.subset(2, &.{ 0, 2 }));
    try std.testing.expectError(error.DuplicateShard, ShardSet.subset(3, &.{ 1, 1 }));
    try std.testing.expectError(error.EmptySubset, ShardSet.subset(3, &.{}));
}

test "explicit subset owns only requested shards" {
    var set = try ShardSet.subset(4, &.{ 1, 3 });
    try std.testing.expect(set.owns(1));
    try std.testing.expect(set.owns(3));
    try std.testing.expect(!set.owns(0));
    try std.testing.expect(!set.owns(2));
    try std.testing.expectEqual(@as(u16, 2), set.count);

    const guild = try Snowflake.parse("41771983423143937");
    const expected = (41771983423143937 >> 22) % 4;
    try std.testing.expectEqual(expected, set.route(guild));
    if (expected != 1 and expected != 3) {
        try std.testing.expectEqual(@as(?u16, null), set.routeOwned(guild));
    }
}

test "events without a guild route to shard 0" {
    const set = try ShardSet.all(4);
    try std.testing.expectEqual(@as(u16, 0), set.route(null));
    try std.testing.expectEqual(@as(u16, 0), set.routeOwned(null).?);
}

test "single shard is shard 0 of 1" {
    try std.testing.expectEqual(@as(u16, 0), single().id);
    try std.testing.expectEqual(@as(u16, 1), single().total);
}
