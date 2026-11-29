//! Shared REST/Identify coordination contracts.

const std = @import("std");
const diszig = @import("diszig");
const coordinator = diszig.sharding.rest_coordinator;

fn make(backing: []coordinator.Bucket, writes: []u64, uploads: usize) !coordinator.Coordinator {
    return coordinator.Coordinator.init(backing, writes, .{
        .session_limit = .{ .total = 2, .remaining = 2, .reset_after_ms = 60_000, .max_concurrency = 1 },
        .max_uploads = uploads,
    }, 0);
}

test "workers share bucket state and global pauses" {
    var buckets: [2]coordinator.Bucket = undefined;
    var writes: [4]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);
    try shared.reportBucket(11, 1, 1, 1_000, 0);

    switch (try shared.grantRest(11, 0)) {
        .granted => {},
        .wait_ms => return error.UnexpectedWait,
    }
    switch (try shared.grantRest(11, 1)) {
        .granted => return error.UnexpectedGrant,
        .wait_ms => |wait| try std.testing.expect(wait > 0),
    }
    shared.reportGlobal429(2_000, 1);
    switch (try shared.grantRest(12, 2)) {
        .granted => return error.UnexpectedGrant,
        .wait_ms => |wait| try std.testing.expectEqual(@as(u64, 1_999), wait),
    }
}

test "identify budget is token-global" {
    var buckets: [1]coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);

    switch (try shared.grantIdentify(0, 0)) {
        .granted => {},
        else => return error.UnexpectedIdentify,
    }
    switch (try shared.grantIdentify(1, 0)) {
        .wait_ms => |wait| try std.testing.expectEqual(@as(u64, 5_000), wait),
        else => return error.UnexpectedIdentify,
    }
    switch (try shared.grantIdentify(1, 5_000)) {
        .granted => {},
        else => return error.UnexpectedIdentify,
    }
}

test "loss fails closed and upload cancellation reclaims the slot" {
    var buckets: [1]coordinator.Bucket = undefined;
    var writes: [2]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);
    const ticket = try shared.beginUpload();
    try std.testing.expectError(error.UploadSlotsExhausted, shared.beginUpload());
    try shared.finishUpload(ticket);
    try std.testing.expectEqual(@as(usize, 0), shared.activeUploads());

    shared.close();
    try std.testing.expectError(error.CoordinatorLost, shared.grantRest(1, 10));
    try std.testing.expect(!shared.mayRetryWrite(1));
}
