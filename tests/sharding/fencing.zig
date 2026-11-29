//! Ownership fencing and crash budget contracts.

const std = @import("std");
const diszig = @import("diszig");
const ownership = diszig.sharding.ownership;

test "replacement requires confirmed exit and rejects stale ready" {
    var slots: [1]ownership.Slot = undefined;
    var fence = try ownership.Fence.init(&slots, .{});
    try fence.beginStart(0, 3, 0);
    try fence.confirmReady(0, 3, 5);
    try std.testing.expectError(error.StaleGeneration, fence.confirmReady(0, 2, 6));

    try fence.beginDrain(0);
    try fence.confirmExit(0, 3, 10);
    try fence.beginStart(0, 4, 20);
}

test "uncertain process blocks replacement until external confirmation" {
    var slots: [1]ownership.Slot = undefined;
    var fence = try ownership.Fence.init(&slots, .{});
    try fence.beginStart(0, 1, 0);
    try fence.markUncertain(0);
    try std.testing.expectError(error.OwnershipUncertain, fence.beginStart(0, 2, 10));
    try fence.confirmExternalExit(0, 1);
    try fence.beginStart(0, 2, 20);
}

test "rolling change cannot spawn before drain" {
    var rolling = try ownership.Rolling.plan(2, 4);
    try std.testing.expect(!rolling.canSpawn());
    try rolling.drainComplete();
    var slots: [1]ownership.Slot = undefined;
    var fence = try ownership.Fence.init(&slots, .{});
    try rolling.activate(&fence);
    try std.testing.expect(rolling.canSpawn());
}
