//! Shared REST/Identify coordination contracts.

const std = @import("std");
const diszig = @import("diszig");
const coordinator = diszig.sharding.rest_coordinator;
const rest_sync = diszig.sharding.rest_sync;
const ipc = diszig.sharding.ipc;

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

test "a global 429 from one worker pauses another worker's route" {
    var buckets: [2]coordinator.Bucket = undefined;
    var writes: [2]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);
    var worker_a = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 7 };
    var worker_b = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 7 };

    var payload_buffer: [rest_sync.report_global_429_len]u8 = undefined;
    const payload = rest_sync.encodeReportGlobal429(&payload_buffer, 2_000);
    var frame_buffer: [64]u8 = undefined;
    const encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_report,
        .generation = 7,
        .correlation = 1,
    }, payload);
    const frame = try ipc.decode(encoded, frame_buffer.len);
    try std.testing.expectEqual(
        rest_sync.CoordinatorLink.Response.none,
        try worker_a.handle(frame.header, frame.payload, 100),
    );

    // Worker B never saw the 429 itself; the shared coordinator still blocks
    // its unrelated route for the reported retry-after.
    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit_payload = rest_sync.encodeAdmit(&admit_buffer, 44);
    const admit_encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_request,
        .generation = 7,
        .correlation = 2,
    }, admit_payload);
    const admit_frame = try ipc.decode(admit_encoded, frame_buffer.len);
    switch (try worker_b.handle(admit_frame.header, admit_frame.payload, 150)) {
        .decision => |decision| switch (decision) {
            .wait_ms => |wait| try std.testing.expectEqual(@as(u64, 1_950), wait),
            .granted => return error.UnexpectedGrant,
        },
        .none => return error.UnexpectedObservation,
    }
}

test "bucket feedback is shared and stale generations are rejected" {
    var buckets: [2]coordinator.Bucket = undefined;
    var writes: [2]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);
    var worker_a = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 9 };
    var worker_b = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 9 };

    var bucket_buffer: [rest_sync.report_bucket_len]u8 = undefined;
    const bucket_payload = rest_sync.encodeReportBucket(&bucket_buffer, .{
        .key = 11,
        .limit = 1,
        .remaining = 0,
        .reset_after_ms = 1_000,
    });
    const report_header = ipc.Header{
        .kind = .rest_report,
        .generation = 9,
        .correlation = 3,
    };
    try std.testing.expectEqual(
        rest_sync.CoordinatorLink.Response.none,
        try worker_a.handle(report_header, bucket_payload, 0),
    );

    var admit_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const admit_payload = rest_sync.encodeAdmit(&admit_buffer, 11);
    switch (try worker_b.handle(.{
        .kind = .rest_request,
        .generation = 9,
        .correlation = 4,
    }, admit_payload, 10)) {
        .decision => |decision| switch (decision) {
            .wait_ms => |wait| try std.testing.expectEqual(@as(u64, 990), wait),
            .granted => return error.UnexpectedGrant,
        },
        .none => return error.UnexpectedObservation,
    }

    // A retired worker generation cannot steer live scheduling.
    try std.testing.expectError(
        error.StaleGeneration,
        worker_a.handle(.{
            .kind = .rest_report,
            .generation = 8,
            .correlation = 5,
        }, bucket_payload, 500),
    );
    try std.testing.expectError(
        error.StaleGeneration,
        worker_a.handle(.{
            .kind = .rest_request,
            .generation = 8,
            .correlation = 6,
        }, admit_payload, 500),
    );
}

test "worker admission requests are bounded and resolve coordinator decisions" {
    var buckets: [1]coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);
    var coordinator_link = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 7 };

    var pending_backing: [1]ipc.Pending.Entry = undefined;
    var worker = try rest_sync.WorkerLink.init(7, &pending_backing);

    const request_header = try worker.beginAdmission(11, 0);
    try std.testing.expectEqual(@as(usize, 1), worker.outstanding());
    try std.testing.expectError(error.QueueFull, worker.beginAdmission(12, 0));

    var request_buffer: [rest_sync.admission_request_len]u8 = undefined;
    const request_payload = rest_sync.encodeAdmit(&request_buffer, 11);
    const response = try coordinator_link.handle(
        request_header,
        request_payload,
        100,
    );
    const decision = switch (response) {
        .decision => |value| value,
        .none => return error.UnexpectedObservation,
    };

    var response_buffer: [rest_sync.admission_decision_len]u8 = undefined;
    const response_payload = rest_sync.encodeDecision(&response_buffer, decision);
    var frame_buffer: [64]u8 = undefined;
    const encoded = try ipc.encode(&frame_buffer, .{
        .kind = .rest_response,
        .generation = 7,
        .correlation = request_header.correlation,
    }, response_payload);
    const frame = try ipc.decode(encoded, frame_buffer.len);

    switch (try worker.resolveDecision(frame, 101)) {
        .granted => {},
        .wait_ms => return error.UnexpectedWait,
    }
    try std.testing.expectEqual(@as(usize, 0), worker.outstanding());
}

test "a report payload cannot be dispatched as an admission request" {
    var buckets: [1]coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try make(&buckets, &writes, 1);
    var link = rest_sync.CoordinatorLink{ .coordinator = &shared, .generation = 3 };

    var report_buffer: [rest_sync.report_global_429_len]u8 = undefined;
    const report_payload = rest_sync.encodeReportGlobal429(&report_buffer, 1_000);
    try std.testing.expectError(
        error.InvalidKind,
        link.handle(.{
            .kind = .rest_request,
            .generation = 3,
            .correlation = 1,
        }, report_payload, 0),
    );
}
