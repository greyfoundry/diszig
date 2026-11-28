//! Shard assignment contracts.

const std = @import("std");
const diszig = @import("diszig");
const sharding = diszig.sharding;

test "shard set routes guilds and unguided events" {
    const set = try sharding.ShardSet.all(3);
    try std.testing.expectEqual(@as(u16, 0), set.route(null));

    const guild = try diszig.Snowflake.parse("41771983423143937");
    try std.testing.expectEqual(@as(u16, (41771983423143937 >> 22) % 3), set.guildShard(guild));
    try std.testing.expect(set.routeOwned(guild) != null);
}

test "explicit subsets reject invalid ownership before connecting" {
    try std.testing.expectError(error.EmptySubset, sharding.ShardSet.subset(4, &.{}));
    try std.testing.expectError(error.OutOfRangeShard, sharding.ShardSet.subset(4, &.{4}));
    try std.testing.expectError(error.DuplicateShard, sharding.ShardSet.subset(4, &.{ 2, 2 }));
    try std.testing.expectError(error.InvalidTotal, sharding.ShardSet.all(0));
}

test "native wrapper only owns requested shards" {
    const native = sharding.Native.init(try sharding.ShardSet.subset(4, &.{ 1, 2 }));
    try std.testing.expectEqual(@as(u16, 2), native.shardCount());
    try std.testing.expect(native.ownsShard(1));
    try std.testing.expect(!native.ownsShard(0));
    try std.testing.expectEqual(@as(?u16, null), native.routeUnguilded());

    const guild = try diszig.Snowflake.parse("41771983423143937");
    const shard = native.set.guildShard(guild);
    if (shard == 1 or shard == 2) {
        try std.testing.expectEqual(@as(?u16, shard), native.routeGuild(guild));
    } else {
        try std.testing.expectEqual(@as(?u16, null), native.routeGuild(guild));
    }
}
