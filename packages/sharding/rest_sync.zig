//! Worker <-> coordinator REST rate-limit feedback over the control IPC.
//!
//! Workers may report only what Discord actually returned: a token-global 429
//! retry-after, or a route bucket's limit/remaining/reset. They may also ask the
//! coordinator for admission on a route. The coordinator stays authoritative and
//! is the only writer of shared bucket and global-pause state.
//!
//! Each payload is a fixed-size, explicitly versioned record. Unknown payload
//! versions, unknown operations, wrong lengths, non-zero reserved bytes and
//! mismatched IPC kinds are rejected before coordinator state is touched. The
//! frame generation must match the coordinator's current generation, so a
//! retired worker cannot steer live scheduling.
//!
//! Payloads carry no tokens, URLs, response bodies or identifiers beyond a
//! caller-derived numeric route key.

const std = @import("std");
const ipc = @import("ipc.zig");
const rest_coordinator = @import("rest_coordinator.zig");

/// Version of the REST feedback payload, independent of the outer IPC frame
/// version. A future incompatible payload bumps this and old coordinators reject
/// it with `InvalidVersion`.
pub const version: u8 = 1;

const wire_header_len: usize = 4;
pub const report_global_429_len: usize = wire_header_len + 8;
pub const report_bucket_len: usize = wire_header_len + 8 + 4 + 4 + 8;
pub const admission_request_len: usize = wire_header_len + 8;
pub const admission_decision_len: usize = wire_header_len + 1 + 3 + 8;
pub const max_payload_len: usize = report_bucket_len;

pub const Error = error{
    InvalidLength,
    InvalidOp,
    InvalidReserved,
    InvalidDecision,
} || ipc.Error || rest_coordinator.Error;

pub const Op = enum(u8) {
    report_global_429 = 1,
    report_bucket = 2,
    admit = 3,
    decision = 4,
};

pub const BucketObservation = struct {
    key: u64,
    limit: u32,
    remaining: u32,
    reset_after_ms: u64,
};

pub const Message = union(Op) {
    report_global_429: struct { retry_after_ms: u64 },
    report_bucket: BucketObservation,
    admit: struct { key: u64 },
    decision: rest_coordinator.RestDecision,
};

fn writeHeader(buffer: []u8, op: Op) void {
    buffer[0] = version;
    buffer[1] = @backingInt(op);
    buffer[2] = 0;
    buffer[3] = 0;
}

pub fn encodeReportGlobal429(
    buffer: *[report_global_429_len]u8,
    retry_after_ms: u64,
) []const u8 {
    writeHeader(buffer, .report_global_429);
    std.mem.writeInt(u64, buffer[wire_header_len..][0..8], retry_after_ms, .little);
    return buffer;
}

pub fn encodeReportBucket(
    buffer: *[report_bucket_len]u8,
    observation: BucketObservation,
) []const u8 {
    writeHeader(buffer, .report_bucket);
    std.mem.writeInt(u64, buffer[4..12], observation.key, .little);
    std.mem.writeInt(u32, buffer[12..16], observation.limit, .little);
    std.mem.writeInt(u32, buffer[16..20], observation.remaining, .little);
    std.mem.writeInt(u64, buffer[20..28], observation.reset_after_ms, .little);
    return buffer;
}

pub fn encodeAdmit(buffer: *[admission_request_len]u8, key: u64) []const u8 {
    writeHeader(buffer, .admit);
    std.mem.writeInt(u64, buffer[4..12], key, .little);
    return buffer;
}

pub fn encodeDecision(
    buffer: *[admission_decision_len]u8,
    decision: rest_coordinator.RestDecision,
) []const u8 {
    writeHeader(buffer, .decision);
    switch (decision) {
        .granted => {
            buffer[4] = 0;
            std.mem.writeInt(u64, buffer[8..16], 0, .little);
        },
        .wait_ms => |wait_ms| {
            buffer[4] = 1;
            std.mem.writeInt(u64, buffer[8..16], wait_ms, .little);
        },
    }
    buffer[5] = 0;
    buffer[6] = 0;
    buffer[7] = 0;
    return buffer;
}

/// Decodes one REST feedback payload. Lengths are exact: trailing bytes are
/// rejected rather than ignored so a future extension cannot be misread.
pub fn decode(payload: []const u8) Error!Message {
    if (payload.len < wire_header_len) return error.InvalidLength;
    if (payload[0] != version) return error.InvalidVersion;
    if (payload[2] != 0 or payload[3] != 0) return error.InvalidReserved;
    const op = std.enums.fromInt(Op, payload[1]) orelse return error.InvalidOp;
    return switch (op) {
        .report_global_429 => blk: {
            if (payload.len != report_global_429_len) return error.InvalidLength;
            break :blk .{ .report_global_429 = .{
                .retry_after_ms = std.mem.readInt(u64, payload[4..12], .little),
            } };
        },
        .report_bucket => blk: {
            if (payload.len != report_bucket_len) return error.InvalidLength;
            break :blk .{ .report_bucket = .{
                .key = std.mem.readInt(u64, payload[4..12], .little),
                .limit = std.mem.readInt(u32, payload[12..16], .little),
                .remaining = std.mem.readInt(u32, payload[16..20], .little),
                .reset_after_ms = std.mem.readInt(u64, payload[20..28], .little),
            } };
        },
        .admit => blk: {
            if (payload.len != admission_request_len) return error.InvalidLength;
            break :blk .{ .admit = .{
                .key = std.mem.readInt(u64, payload[4..12], .little),
            } };
        },
        .decision => blk: {
            if (payload.len != admission_decision_len) return error.InvalidLength;
            if (payload[5] != 0 or payload[6] != 0 or payload[7] != 0) {
                return error.InvalidReserved;
            }
            const wait_ms = std.mem.readInt(u64, payload[8..16], .little);
            break :blk .{ .decision = switch (payload[4]) {
                0 => .granted,
                1 => .{ .wait_ms = wait_ms },
                else => return error.InvalidDecision,
            } };
        },
    };
}

fn kindFor(message: Message) ipc.Kind {
    return switch (message) {
        .report_global_429, .report_bucket => .rest_report,
        .admit => .rest_request,
        .decision => .rest_response,
    };
}

/// Coordinator-side endpoint. It accepts observations and admission requests
/// from one trusted worker generation and answers with a decision when asked.
/// The caller supplies monotonic time and serializes access to the coordinator.
/// A frame whose deadline has passed is dropped before state changes.
pub const CoordinatorLink = struct {
    coordinator: *rest_coordinator.Coordinator,
    generation: u32,

    pub const Response = union(enum) {
        /// Observation applied; the worker needs no reply.
        none,
        /// Reply payload for an admission request; send it as `.rest_response`
        /// with the request's correlation.
        decision: rest_coordinator.RestDecision,
    };

    pub fn handle(
        self: *CoordinatorLink,
        header: ipc.Header,
        payload: []const u8,
        now_ms: u64,
    ) Error!Response {
        if (header.generation != self.generation) return error.StaleGeneration;
        if (header.isExpired(now_ms)) return error.Expired;
        const message = try decode(payload);
        if (header.kind != kindFor(message)) return error.InvalidKind;
        if (self.coordinator.isClosed()) return error.CoordinatorLost;
        switch (message) {
            .report_global_429 => |report| {
                self.coordinator.reportGlobal429(report.retry_after_ms, now_ms);
                return .none;
            },
            .report_bucket => |report| {
                try self.coordinator.reportBucket(
                    report.key,
                    report.limit,
                    report.remaining,
                    report.reset_after_ms,
                    now_ms,
                );
                return .none;
            },
            .admit => |request| {
                return .{ .decision = try self.coordinator.grantRest(request.key, now_ms) };
            },
            .decision => return error.InvalidOp,
        }
    }
};

/// Worker-side endpoint for outstanding admission requests. At most the number
/// of caller-provided `Pending.Entry` slots may be in flight; registration
/// fails with `QueueFull` rather than growing memory.
pub const WorkerLink = struct {
    generation: u32,
    pending: ipc.Pending,
    next_correlation: u64 = 1,

    pub fn init(generation: u32, pending_backing: []ipc.Pending.Entry) Error!WorkerLink {
        return .{
            .generation = generation,
            .pending = try ipc.Pending.init(pending_backing),
        };
    }

    /// Builds the header for an admission request. The caller sends `encodeAdmit`
    /// as the payload and must later feed the response to `resolveDecision`.
    pub fn beginAdmission(
        self: *WorkerLink,
        key: u64,
        deadline_ms: u64,
    ) Error!ipc.Header {
        if (key == 0) return error.InvalidWriteKey;
        const correlation = self.nextCorrelation();
        try self.pending.register(correlation, self.generation, deadline_ms);
        return .{
            .kind = .rest_request,
            .generation = self.generation,
            .correlation = correlation,
            .deadline_ms = deadline_ms,
        };
    }

    /// Matches a coordinator response to a registered request. Stale
    /// generations, unknown correlations and expired requests fail explicitly.
    pub fn resolveDecision(
        self: *WorkerLink,
        frame: ipc.Frame,
        now_ms: u64,
    ) Error!rest_coordinator.RestDecision {
        if (frame.header.kind != .rest_response) return error.InvalidKind;
        if (frame.header.generation != self.generation) return error.StaleGeneration;
        _ = try self.pending.resolve(
            frame.header.correlation,
            frame.header.generation,
            now_ms,
        );
        const message = try decode(frame.payload);
        return switch (message) {
            .decision => |decision| decision,
            else => error.InvalidOp,
        };
    }

    pub fn outstanding(self: *const WorkerLink) usize {
        return self.pending.len();
    }

    fn nextCorrelation(self: *WorkerLink) u64 {
        var id = self.next_correlation;
        if (id == 0) id = 1;
        self.next_correlation = id +% 1;
        if (self.next_correlation == 0) self.next_correlation = 1;
        return id;
    }
};

test "payloads round-trip through their exact lengths" {
    var global_buffer: [report_global_429_len]u8 = undefined;
    const global_payload = encodeReportGlobal429(&global_buffer, 2_500);
    const global = try decode(global_payload);
    try std.testing.expectEqual(@as(u64, 2_500), global.report_global_429.retry_after_ms);

    var bucket_buffer: [report_bucket_len]u8 = undefined;
    const bucket_payload = encodeReportBucket(&bucket_buffer, .{
        .key = 7,
        .limit = 5,
        .remaining = 3,
        .reset_after_ms = 1_000,
    });
    const bucket = try decode(bucket_payload);
    try std.testing.expectEqual(@as(u64, 7), bucket.report_bucket.key);
    try std.testing.expectEqual(@as(u32, 5), bucket.report_bucket.limit);
    try std.testing.expectEqual(@as(u32, 3), bucket.report_bucket.remaining);
    try std.testing.expectEqual(@as(u64, 1_000), bucket.report_bucket.reset_after_ms);

    var decision_buffer: [admission_decision_len]u8 = undefined;
    const decision_payload = encodeDecision(&decision_buffer, .{ .wait_ms = 99 });
    const decision = try decode(decision_payload);
    try std.testing.expectEqual(rest_coordinator.RestDecision{ .wait_ms = 99 }, decision.decision);
}

test "unknown payload version, op, reserved bytes and lengths fail closed" {
    var buffer: [max_payload_len]u8 = @splat(0);
    buffer[0] = version + 1;
    try std.testing.expectError(error.InvalidVersion, decode(&buffer));

    buffer[0] = version;
    buffer[1] = 0xFE;
    try std.testing.expectError(error.InvalidOp, decode(buffer[0..wire_header_len]));

    buffer[1] = @backingInt(Op.report_global_429);
    buffer[2] = 1;
    try std.testing.expectError(error.InvalidReserved, decode(buffer[0..report_global_429_len]));

    buffer[2] = 0;
    try std.testing.expectError(error.InvalidLength, decode(buffer[0 .. report_global_429_len - 1]));
}

test "expired admission requests are rejected before charging a bucket" {
    var buckets: [1]rest_coordinator.Bucket = undefined;
    var writes: [1]u64 = undefined;
    var shared = try rest_coordinator.Coordinator.init(&buckets, &writes, .{
        .session_limit = .{
            .total = 1,
            .remaining = 1,
            .reset_after_ms = 1_000,
            .max_concurrency = 1,
        },
    }, 0);
    var link = CoordinatorLink{ .coordinator = &shared, .generation = 1 };

    var buffer: [admission_request_len]u8 = undefined;
    const payload = encodeAdmit(&buffer, 5);
    try std.testing.expectError(
        error.Expired,
        link.handle(.{
            .kind = .rest_request,
            .generation = 1,
            .deadline_ms = 50,
        }, payload, 100),
    );

    // The rejected request must not have consumed the route's capacity.
    switch (try shared.grantRest(5, 100)) {
        .granted => {},
        .wait_ms => return error.UnexpectedWait,
    }
}
