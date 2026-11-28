//! Native fleet lifecycle contracts.

const std = @import("std");
const diszig = @import("diszig");
const sharding = diszig.sharding;

test "one shard failure leaves the fleet partial and others ready" {
    var native = sharding.Native.init(try sharding.ShardSet.all(2));
    try native.markReady(0);
    try native.markReady(1);
    try std.testing.expectEqual(sharding.Overall.ready, native.overall());

    try native.markFailed(1);
    try std.testing.expectEqual(sharding.Overall.partial, native.overall());
    try std.testing.expectEqual(sharding.State.ready, native.shardState(0));
    try std.testing.expectEqual(sharding.State.failed, native.shardState(1));
}

test "drain joins live shards and completes after stop" {
    var native = sharding.Native.init(try sharding.ShardSet.all(2));
    try native.markReady(0);
    try native.markReady(1);
    native.beginDrain();
    try std.testing.expectEqual(sharding.Overall.draining, native.overall());
    try std.testing.expect(!native.drainComplete());
    try native.markStopped(0);
    try native.markStopped(1);
    try std.testing.expect(native.drainComplete());
    try std.testing.expectEqual(sharding.Overall.stopped, native.overall());
}

test "one-shard mode has the same lifecycle" {
    var native = sharding.Native.init(try sharding.ShardSet.all(1));
    try std.testing.expectEqual(sharding.Overall.partial, native.overall());
    try native.markReady(0);
    try std.testing.expectEqual(sharding.Overall.ready, native.overall());
    native.beginDrain();
    try native.markStopped(0);
    try std.testing.expect(native.drainComplete());
}

test "unowned shards cannot be marked ready" {
    var native = sharding.Native.init(try sharding.ShardSet.subset(2, &.{1}));
    try std.testing.expectError(error.NotOwned, native.markReady(0));
}
