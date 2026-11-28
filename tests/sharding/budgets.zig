//! Shard budget contracts.

const std = @import("std");
const diszig = @import("diszig");
const budgets = diszig.sharding.budgets;

test "budget spaces buckets and separates resume" {
    var budget = try budgets.Budget.init(.{
        .total = 4,
        .remaining = 4,
        .reset_after_ms = 10_000,
        .max_concurrency = 2,
    }, 0);
    try std.testing.expectEqual(budgets.Grant.granted, try budget.tryIdentify(0, 0));
    try std.testing.expectEqual(budgets.Grant{ .wait_ms = 5_000 }, try budget.tryIdentify(2, 0));
    try std.testing.expectEqual(budgets.Grant.granted, try budget.tryIdentify(1, 0));
    budget.onResume();
    try std.testing.expectEqual(@as(u32, 2), budget.remaining);
}

test "unknown budget pauses until revalidated" {
    var budget = budgets.Budget.unknown(0);
    try std.testing.expectEqual(budgets.Grant.paused, try budget.tryIdentify(0, 0));
    try budget.revalidate(.{
        .total = 1,
        .remaining = 1,
        .reset_after_ms = 1_000,
        .max_concurrency = 1,
    }, 0);
    try std.testing.expectEqual(budgets.Grant.granted, try budget.tryIdentify(0, 0));
}
