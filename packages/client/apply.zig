//! Bounded, journaled apply plan for additive guild changes.
//!
//! A plan is an ordered, fixed-capacity list of at most `max_steps` steps.
//! Each step carries a caller id, a dependency bitmask (bit `i` means the step
//! depends on step `i`), a lifecycle status and an opaque idempotency key. Only
//! bits below the step index are valid, so a decoded plan is acyclic by
//! construction and `nextRunnable` can return the first pending step whose
//! dependencies are all `done`.
//!
//! The journal is a versioned little-endian format with a fixed magic
//! (`"APJ1"`), explicit bounds before allocation and rejection of trailing
//! bytes. See `encode` for the exact layout.
//!
//! Persistence is a compare-and-swap on `client.store.Backend`: callers load
//! the journal, apply one transition, then persist with the revision they
//! loaded. Two workers therefore cannot both apply the same transition; the
//! loser receives `error.Conflict` and its in-memory plan is rolled back. A
//! failed step is terminal and blocks its dependents, while independent
//! branches remain runnable and `resumePlan` reports both facts.
//!
//! Ownership: a `Plan` owns all of its bytes inline and never allocates.
//! `load` and `resumePlan` allocate one record through the supplied allocator
//! and return an owned value; the caller does not free the plan itself. Encoding is
//! a zero-write preview (`preview`), and the only functions that touch storage
//! are `persist`, `beginStep` and `finishStep`, which write the single journal
//! key. Nothing here performs network I/O or applies a Discord change.
//!
//! Thread safety: a plan value is not internally synchronized. The CAS revision
//! serializes writers that share one journal key; use one writer at a time per
//! plan.

const std = @import("std");
const store = @import("store.zig");

pub const journal_magic = "APJ1";
pub const schema_version: u16 = 1;

pub const max_steps: usize = 128;
pub const max_id_bytes: usize = 64;
pub const max_key_bytes: usize = 64;

/// Worst-case encoded journal size, including the header.
pub const max_journal_bytes =
    journal_magic.len + 2 + 2 +
    max_steps * (1 + max_id_bytes + 1 + 16 + 1 + max_key_bytes);

pub const Error = error{
    InvalidEncoding,
    UnsupportedVersion,
    TooManySteps,
    IdTooLong,
    KeyTooLong,
    BufferTooSmall,
    DuplicateId,
    InvalidDependency,
    InvalidTransition,
    DependencyNotMet,
    UnknownStep,
};

pub const StepStatus = enum(u8) {
    pending = 0,
    running = 1,
    done = 2,
    failed = 3,
};

pub const Step = struct {
    id_bytes: [max_id_bytes]u8 = undefined,
    id_len: u8 = 0,
    status: StepStatus = .pending,
    /// Bit `i` set means this step depends on step `i`. Only bits below the
    /// step index are valid.
    deps: u128 = 0,
    key_bytes: [max_key_bytes]u8 = undefined,
    key_len: u8 = 0,

    pub fn id(self: *const Step) []const u8 {
        return self.id_bytes[0..@as(usize, self.id_len)];
    }

    pub fn key(self: *const Step) []const u8 {
        return self.key_bytes[0..@as(usize, self.key_len)];
    }
};

pub const Plan = struct {
    /// Valid entries are `steps[0..len]`. Treat this shape as read-only after
    /// construction: append through `addStep` and change statuses only through
    /// `beginStep` and `finishStep`.
    steps: [max_steps]Step = undefined,
    len: u16 = 0,

    pub fn init() Plan {
        return .{};
    }

    pub fn count(self: *const Plan) usize {
        return self.len;
    }

    pub fn items(self: *const Plan) []const Step {
        return self.steps[0..@as(usize, self.len)];
    }

    /// Appends a step. The plan takes a copy of `id` and `key`. An empty id is
    /// invalid, and `deps` may only reference earlier steps.
    pub fn addStep(self: *Plan, id: []const u8, deps: u128, key: []const u8) Error!void {
        if (@as(usize, self.len) >= max_steps) return error.TooManySteps;
        if (id.len == 0) return error.InvalidEncoding;
        if (id.len > max_id_bytes) return error.IdTooLong;
        if (key.len > max_key_bytes) return error.KeyTooLong;
        const index = @as(usize, self.len);
        if (deps >> @intCast(index) != 0) return error.InvalidDependency;
        for (self.steps[0..index]) |prior| {
            if (std.mem.eql(u8, prior.id(), id)) return error.DuplicateId;
        }

        var step = Step{};
        step.id_len = @intCast(id.len);
        @memcpy(step.id_bytes[0..id.len], id);
        step.deps = deps;
        step.key_len = @intCast(key.len);
        @memcpy(step.key_bytes[0..key.len], key);
        self.steps[index] = step;
        self.len += 1;
    }

    pub fn indexOf(self: *const Plan, id: []const u8) ?usize {
        for (self.items(), 0..) |step, index| {
            if (std.mem.eql(u8, step.id(), id)) return index;
        }
        return null;
    }

    /// True when every dependency bit has been satisfied by a `done` step.
    pub fn isRunnable(self: *const Plan, index: usize) bool {
        if (index >= @as(usize, self.len)) return false;
        if (self.steps[index].status != .pending) return false;
        return self.steps[index].deps & ~self.doneMask() == 0;
    }

    /// First pending step whose dependencies are all done, in plan order.
    pub fn nextRunnable(self: *const Plan) ?usize {
        for (self.items(), 0..) |step, index| {
            if (step.status != .pending) continue;
            if (self.isRunnable(index)) return index;
        }
        return null;
    }

    pub fn isComplete(self: *const Plan) bool {
        for (self.items()) |step| {
            if (step.status != .done) return false;
        }
        return true;
    }

    /// First failed step, if any. A failed step is terminal and blocks its
    /// dependents.
    pub fn firstFailure(self: *const Plan) ?usize {
        for (self.items(), 0..) |step, index| {
            if (step.status == .failed) return index;
        }
        return null;
    }

    /// Encodes the plan into the caller's buffer and returns the used slice.
    /// This is a zero-write preview: no journal or network access occurs.
    ///
    /// Layout, all integers little-endian:
    ///   header: magic "APJ1" (4), schema u16, step count u16
    ///   step:   id_len u8, id bytes, status u8, deps u128, key_len u8, key bytes
    pub fn encode(self: *const Plan, buffer: []u8) Error![]const u8 {
        try validatePlan(self);
        var encoder = Encoder{ .buffer = buffer };
        try encoder.bytes(journal_magic);
        try encoder.writeU16(schema_version);
        try encoder.writeU16(self.len);
        for (self.items()) |step| {
            try encoder.byte(step.id_len);
            try encoder.bytes(step.id());
            try encoder.byte(@backingInt(step.status));
            try encoder.writeU128(step.deps);
            try encoder.byte(step.key_len);
            try encoder.bytes(step.key());
        }
        return encoder.done();
    }

    /// Decodes a journal, enforcing every bound before copying and rejecting
    /// unknown versions, corrupt fields, forward dependencies and trailing
    /// bytes.
    pub fn decode(bytes: []const u8) Error!Plan {
        var decoder = Decoder{ .bytes = bytes };
        const magic = decoder.take(4) catch return error.InvalidEncoding;
        if (!std.mem.eql(u8, magic, journal_magic)) return error.InvalidEncoding;
        const schema = try decoder.readU16();
        if (schema != schema_version) return error.UnsupportedVersion;
        const step_count = try decoder.readU16();
        if (@as(usize, step_count) > max_steps) return error.TooManySteps;

        var plan = Plan.init();
        plan.len = step_count;
        for (0..@as(usize, step_count)) |index| {
            const id_len = try decoder.byte();
            if (id_len == 0) return error.InvalidEncoding;
            if (@as(usize, id_len) > max_id_bytes) return error.IdTooLong;
            const id = try decoder.take(@as(usize, id_len));
            for (plan.steps[0..index]) |prior| {
                if (std.mem.eql(u8, prior.id(), id)) return error.DuplicateId;
            }

            const raw_status = try decoder.byte();
            const status = std.enums.fromInt(StepStatus, raw_status) orelse
                return error.InvalidEncoding;
            const deps = try decoder.readU128();
            if (deps >> @intCast(index) != 0) return error.InvalidDependency;
            const key_len = try decoder.byte();
            if (@as(usize, key_len) > max_key_bytes) return error.KeyTooLong;
            const key = try decoder.take(@as(usize, key_len));

            var step = Step{};
            step.id_len = id_len;
            @memcpy(step.id_bytes[0..@as(usize, id_len)], id);
            step.status = status;
            step.deps = deps;
            step.key_len = key_len;
            @memcpy(step.key_bytes[0..@as(usize, key_len)], key);
            plan.steps[index] = step;
        }
        if (decoder.pos != bytes.len) return error.InvalidEncoding;
        return plan;
    }

    fn doneMask(self: *const Plan) u128 {
        var mask: u128 = 0;
        for (self.items(), 0..) |step, index| {
            if (step.status == .done) mask |= @as(u128, 1) << @intCast(index);
        }
        return mask;
    }
};

/// Zero-write preview. Identical to `Plan.encode`; kept as a named call site so
/// callers can distinguish previewing from applying a transition.
pub fn preview(plan: *const Plan, buffer: []u8) Error![]const u8 {
    return plan.encode(buffer);
}

pub const Loaded = struct {
    plan: Plan,
    revision: store.Revision,
};

/// Loads and decodes a journal record. The returned plan owns its bytes.
pub fn load(backend: store.Backend, allocator: std.mem.Allocator, journal_key: []const u8) !?Loaded {
    var record = (try backend.load(allocator, journal_key)) orelse return null;
    defer record.deinit(allocator);
    return .{ .plan = try Plan.decode(record.value), .revision = record.revision };
}

/// Encodes and stores the plan with CAS. `expected` is the revision the caller
/// loaded, or null to create the journal. This writes only the journal key.
pub fn persist(
    backend: store.Backend,
    journal_key: []const u8,
    plan: *const Plan,
    expected: ?store.Revision,
) !store.Revision {
    var buffer: [max_journal_bytes]u8 = undefined;
    const bytes = try plan.encode(&buffer);
    return backend.compareAndSwap(journal_key, expected, bytes);
}

/// Moves one pending step to `running`, then persists with CAS. Dependencies
/// must already be done. On a CAS conflict or any write failure the in-memory
/// status is restored, so the caller's plan still matches the journal it loaded.
pub fn beginStep(
    backend: store.Backend,
    journal_key: []const u8,
    plan: *Plan,
    index: usize,
    expected: store.Revision,
) !store.Revision {
    if (index >= @as(usize, plan.len)) return error.UnknownStep;
    if (plan.steps[index].status != .pending) return error.InvalidTransition;
    if (!plan.isRunnable(index)) return error.DependencyNotMet;

    const previous = plan.steps[index].status;
    plan.steps[index].status = .running;
    errdefer plan.steps[index].status = previous;
    return persist(backend, journal_key, plan, expected);
}

/// Moves one running step to `done` or `failed`, then persists with CAS.
/// Pending/running targets and steps that are not currently running are invalid
/// transitions. On failure the in-memory status is restored.
pub fn finishStep(
    backend: store.Backend,
    journal_key: []const u8,
    plan: *Plan,
    index: usize,
    status: StepStatus,
    expected: store.Revision,
) !store.Revision {
    if (index >= @as(usize, plan.len)) return error.UnknownStep;
    if (plan.steps[index].status != .running) return error.InvalidTransition;
    if (status != .done and status != .failed) return error.InvalidTransition;

    const previous = plan.steps[index].status;
    plan.steps[index].status = status;
    errdefer plan.steps[index].status = previous;
    return persist(backend, journal_key, plan, expected);
}

pub const Resume = struct {
    plan: Plan,
    revision: store.Revision,
    /// First pending step whose dependencies are done.
    next: ?usize,
    /// First failed step. Its dependents will not run.
    failed: ?usize,
    /// True when every step is done. When `next`, `failed` are both null and
    /// this is false, work is in progress: a step is running or a pending step
    /// is waiting on one.
    complete: bool,
};

/// Loads a journal and reports progress. A missing journal returns null. A
/// failed step is reported through `failed` while independent runnable branches
/// remain visible through `next`. Named `resumePlan` because `resume` is a Zig
/// keyword.
pub fn resumePlan(backend: store.Backend, allocator: std.mem.Allocator, journal_key: []const u8) !?Resume {
    const loaded = (try load(backend, allocator, journal_key)) orelse return null;
    return .{
        .plan = loaded.plan,
        .revision = loaded.revision,
        .next = loaded.plan.nextRunnable(),
        .failed = loaded.plan.firstFailure(),
        .complete = loaded.plan.isComplete(),
    };
}

fn validatePlan(plan: *const Plan) Error!void {
    if (@as(usize, plan.len) > max_steps) return error.TooManySteps;
    const items = plan.items();
    for (items, 0..) |step, index| {
        if (step.id_len == 0) return error.InvalidEncoding;
        if (@as(usize, step.id_len) > max_id_bytes) return error.IdTooLong;
        if (@as(usize, step.key_len) > max_key_bytes) return error.KeyTooLong;
        if (@backingInt(step.status) > @backingInt(StepStatus.failed)) return error.InvalidEncoding;
        if (step.deps >> @intCast(index) != 0) return error.InvalidDependency;
        for (items[0..index]) |prior| {
            if (std.mem.eql(u8, prior.id(), step.id())) return error.DuplicateId;
        }
    }
}

const Encoder = struct {
    buffer: []u8,
    pos: usize = 0,

    fn bytes(self: *Encoder, source: []const u8) Error!void {
        if (source.len > self.buffer.len - self.pos) return error.BufferTooSmall;
        @memcpy(self.buffer[self.pos..][0..source.len], source);
        self.pos += source.len;
    }

    fn byte(self: *Encoder, value: u8) Error!void {
        if (self.pos == self.buffer.len) return error.BufferTooSmall;
        self.buffer[self.pos] = value;
        self.pos += 1;
    }

    fn writeU16(self: *Encoder, value: u16) Error!void {
        var raw: [2]u8 = undefined;
        std.mem.writeInt(u16, &raw, value, .little);
        try self.bytes(&raw);
    }

    fn writeU128(self: *Encoder, value: u128) Error!void {
        var raw: [16]u8 = undefined;
        std.mem.writeInt(u128, &raw, value, .little);
        try self.bytes(&raw);
    }

    fn done(self: *Encoder) []const u8 {
        return self.buffer[0..self.pos];
    }
};

const Decoder = struct {
    bytes: []const u8,
    pos: usize = 0,

    fn take(self: *Decoder, len: usize) Error![]const u8 {
        if (len > self.bytes.len - self.pos) return error.InvalidEncoding;
        const slice = self.bytes[self.pos..][0..len];
        self.pos += len;
        return slice;
    }

    fn byte(self: *Decoder) Error!u8 {
        return (try self.take(1))[0];
    }

    fn readU16(self: *Decoder) Error!u16 {
        var raw: [2]u8 = undefined;
        @memcpy(&raw, try self.take(2));
        return std.mem.readInt(u16, &raw, .little);
    }

    fn readU128(self: *Decoder) Error!u128 {
        var raw: [16]u8 = undefined;
        @memcpy(&raw, try self.take(16));
        return std.mem.readInt(u128, &raw, .little);
    }
};

const testing = std.testing;

test "steps preserve order and advance only when dependencies are done" {
    var memory = try store.MemoryStore.init(testing.allocator, 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply:ordering";

    var plan = Plan.init();
    try plan.addStep("create", 0, "idem-create");
    try plan.addStep("update", @as(u128, 1) << 0, "idem-update");
    try plan.addStep("publish", @as(u128, 1) << 1, "idem-publish");

    try testing.expectEqual(@as(usize, 3), plan.count());
    try testing.expectEqualStrings("create", plan.items()[0].id());
    try testing.expectEqualStrings("idem-create", plan.items()[0].key());
    try testing.expectEqual(@as(usize, 1), plan.indexOf("update").?);
    try testing.expectEqual(@as(usize, 0), plan.nextRunnable().?);
    try testing.expect(!plan.isRunnable(1));
    try testing.expect(!plan.isRunnable(2));
    try testing.expect(!plan.isComplete());

    var revision = try persist(backend, journal_key, &plan, null);
    try testing.expectError(error.InvalidTransition, finishStep(backend, journal_key, &plan, 1, .done, revision));
    revision = try beginStep(backend, journal_key, &plan, 0, revision);
    try testing.expectEqual(StepStatus.running, plan.steps[0].status);
    try testing.expect(plan.nextRunnable() == null);
    try testing.expectError(error.InvalidTransition, beginStep(backend, journal_key, &plan, 0, revision));
    try testing.expectError(error.InvalidTransition, finishStep(backend, journal_key, &plan, 0, .pending, revision));
    try testing.expectError(error.DependencyNotMet, beginStep(backend, journal_key, &plan, 1, revision));
    try testing.expectError(error.DependencyNotMet, beginStep(backend, journal_key, &plan, 2, revision));
    try testing.expectError(error.UnknownStep, beginStep(backend, journal_key, &plan, 9, revision));

    revision = try finishStep(backend, journal_key, &plan, 0, .done, revision);
    try testing.expectEqual(@as(usize, 1), plan.nextRunnable().?);
    try testing.expectError(error.DependencyNotMet, beginStep(backend, journal_key, &plan, 2, revision));
    revision = try beginStep(backend, journal_key, &plan, 1, revision);
    try testing.expectError(error.InvalidTransition, finishStep(backend, journal_key, &plan, 1, .running, revision));
    revision = try finishStep(backend, journal_key, &plan, 1, .done, revision);
    revision = try beginStep(backend, journal_key, &plan, 2, revision);
    revision = try finishStep(backend, journal_key, &plan, 2, .done, revision);

    try testing.expect(plan.isComplete());
    try testing.expect(plan.nextRunnable() == null);
    try testing.expect(plan.firstFailure() == null);

    const resumed = (try resumePlan(backend, testing.allocator, journal_key)).?;
    try testing.expect(resumed.complete);
    try testing.expect(resumed.next == null);
    try testing.expect(resumed.failed == null);
    try testing.expectEqual(revision, resumed.revision);
}

test "a failed step blocks dependents and resume reports it" {
    var memory = try store.MemoryStore.init(testing.allocator, 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply:failure";

    var plan = Plan.init();
    try plan.addStep("prepare", 0, "");
    try plan.addStep("dependent", @as(u128, 1) << 0, "");
    try plan.addStep("transitive", @as(u128, 1) << 1, "");
    try plan.addStep("side", 0, "");

    var revision = try persist(backend, journal_key, &plan, null);
    revision = try beginStep(backend, journal_key, &plan, 0, revision);
    revision = try finishStep(backend, journal_key, &plan, 0, .failed, revision);

    try testing.expectEqual(@as(usize, 0), plan.firstFailure().?);
    try testing.expectEqual(@as(usize, 3), plan.nextRunnable().?);
    try testing.expectError(error.DependencyNotMet, beginStep(backend, journal_key, &plan, 1, revision));
    try testing.expectError(error.DependencyNotMet, beginStep(backend, journal_key, &plan, 2, revision));

    const blocked = (try resumePlan(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(@as(usize, 0), blocked.failed.?);
    try testing.expectEqual(@as(usize, 3), blocked.next.?);
    try testing.expect(!blocked.complete);

    revision = try beginStep(backend, journal_key, &plan, 3, revision);
    revision = try finishStep(backend, journal_key, &plan, 3, .done, revision);
    try testing.expect(plan.nextRunnable() == null);
    try testing.expect(!plan.isComplete());

    const stuck = (try resumePlan(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(@as(usize, 0), stuck.failed.?);
    try testing.expect(stuck.next == null);
    try testing.expect(!stuck.complete);
    try testing.expectEqual(revision, stuck.revision);
}

test "CAS conflict between two workers is explicit and rolls back memory" {
    var memory = try store.MemoryStore.init(testing.allocator, 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply:cas";

    var plan = Plan.init();
    try plan.addStep("one", 0, "");
    try plan.addStep("two", @as(u128, 1) << 0, "");
    _ = try persist(backend, journal_key, &plan, null);

    var worker_a = (try load(backend, testing.allocator, journal_key)).?;
    var worker_b = (try load(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(worker_a.revision, worker_b.revision);

    const running_revision = try beginStep(backend, journal_key, &worker_a.plan, 0, worker_a.revision);
    try testing.expectError(
        error.Conflict,
        beginStep(backend, journal_key, &worker_b.plan, 0, worker_b.revision),
    );
    try testing.expectEqual(StepStatus.pending, worker_b.plan.steps[0].status);

    const observed = (try load(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(running_revision, observed.revision);
    try testing.expectEqual(StepStatus.running, observed.plan.steps[0].status);

    const done_revision = try finishStep(backend, journal_key, &worker_a.plan, 0, .done, running_revision);

    var finisher_a = (try load(backend, testing.allocator, journal_key)).?;
    var finisher_b = (try load(backend, testing.allocator, journal_key)).?;
    const step_two_revision = try beginStep(backend, journal_key, &finisher_a.plan, 1, done_revision);
    try testing.expectError(
        error.Conflict,
        beginStep(backend, journal_key, &finisher_b.plan, 1, finisher_b.revision),
    );
    try testing.expectEqual(StepStatus.pending, finisher_b.plan.steps[1].status);

    const finished_revision = try finishStep(backend, journal_key, &finisher_a.plan, 1, .done, step_two_revision);
    const final = (try resumePlan(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(finished_revision, final.revision);
    try testing.expect(final.complete);
    try testing.expect(final.next == null);
    try testing.expect(final.failed == null);
}

test "journal round-trips and rejects corruption, versions, bounds and trailing bytes" {
    var plan = Plan.init();
    try plan.addStep("a", 0, "");
    try plan.addStep("b", @as(u128, 1) << 0, "k2");
    try plan.addStep("c", (@as(u128, 1) << 0) | (@as(u128, 1) << 1), "");
    plan.steps[0].status = .done;
    plan.steps[1].status = .running;
    plan.steps[2].status = .pending;

    var buffer: [max_journal_bytes]u8 = undefined;
    const bytes = try plan.encode(&buffer);

    var decoded = try Plan.decode(bytes);
    try testing.expectEqual(@as(usize, 3), decoded.count());
    try testing.expectEqualStrings("a", decoded.steps[0].id());
    try testing.expectEqualStrings("k2", decoded.steps[1].key());
    try testing.expectEqual(StepStatus.done, decoded.steps[0].status);
    try testing.expectEqual(StepStatus.running, decoded.steps[1].status);
    try testing.expectEqual(@as(u128, 3), decoded.steps[2].deps);

    var copy: [max_journal_bytes]u8 = undefined;
    @memcpy(copy[0..bytes.len], bytes);
    copy[0] = 'X';
    try testing.expectError(error.InvalidEncoding, Plan.decode(copy[0..bytes.len]));

    @memcpy(copy[0..bytes.len], bytes);
    copy[4] = 2;
    copy[5] = 0;
    try testing.expectError(error.UnsupportedVersion, Plan.decode(copy[0..bytes.len]));

    try testing.expectError(error.InvalidEncoding, Plan.decode(bytes[0 .. bytes.len - 1]));

    var trailing: [max_journal_bytes + 1]u8 = undefined;
    @memcpy(trailing[0..bytes.len], bytes);
    trailing[bytes.len] = 0;
    try testing.expectError(error.InvalidEncoding, Plan.decode(trailing[0 .. bytes.len + 1]));

    @memcpy(copy[0..bytes.len], bytes);
    copy[6] = @intCast(max_steps + 1);
    copy[7] = 0;
    try testing.expectError(error.TooManySteps, Plan.decode(copy[0..bytes.len]));

    @memcpy(copy[0..bytes.len], bytes);
    copy[8] = @intCast(max_id_bytes + 1);
    try testing.expectError(error.IdTooLong, Plan.decode(copy[0..bytes.len]));

    @memcpy(copy[0..bytes.len], bytes);
    copy[10] = 9;
    try testing.expectError(error.InvalidEncoding, Plan.decode(copy[0..bytes.len]));

    @memcpy(copy[0..bytes.len], bytes);
    copy[27] = @intCast(max_key_bytes + 1);
    try testing.expectError(error.KeyTooLong, Plan.decode(copy[0..bytes.len]));

    @memcpy(copy[0..bytes.len], bytes);
    copy[29] = 'a';
    try testing.expectError(error.DuplicateId, Plan.decode(copy[0..bytes.len]));

    @memcpy(copy[0..bytes.len], bytes);
    var bad_deps: [16]u8 = @splat(0);
    bad_deps[0] = 1;
    @memcpy(copy[11..27], &bad_deps);
    try testing.expectError(error.InvalidDependency, Plan.decode(copy[0..bytes.len]));

    var small: [4]u8 = undefined;
    try testing.expectError(error.BufferTooSmall, plan.encode(&small));
}

test "builder rejects duplicates, oversized fields, forward dependencies and overflow" {
    var plan = Plan.init();
    try plan.addStep("a", 0, "");
    try testing.expectError(error.DuplicateId, plan.addStep("a", 0, ""));
    try testing.expectError(error.InvalidEncoding, plan.addStep("", 0, ""));

    const long_id: [max_id_bytes + 1]u8 = @splat('x');
    try testing.expectError(error.IdTooLong, plan.addStep(&long_id, 0, ""));
    const long_key: [max_key_bytes + 1]u8 = @splat('k');
    try testing.expectError(error.KeyTooLong, plan.addStep("b", 0, &long_key));

    try plan.addStep("b", 0, "");
    try testing.expectError(error.InvalidDependency, plan.addStep("c", @as(u128, 1) << 2, ""));

    var overflowing = Plan.init();
    for (0..max_steps) |index| {
        var id_buffer: [16]u8 = undefined;
        const id = try std.fmt.bufPrint(&id_buffer, "s{d}", .{index});
        try overflowing.addStep(id, 0, "");
    }
    try testing.expectEqual(max_steps, overflowing.count());
    var extra_buffer: [16]u8 = undefined;
    const extra = try std.fmt.bufPrint(&extra_buffer, "s{d}", .{max_steps});
    try testing.expectError(error.TooManySteps, overflowing.addStep(extra, 0, ""));

    var oversized = Plan.init();
    oversized.len = @intCast(max_steps + 1);
    var buffer: [max_journal_bytes]u8 = undefined;
    try testing.expectError(error.TooManySteps, oversized.encode(&buffer));
}

test "encoding is a zero-write preview and missing journals are absent" {
    var memory = try store.MemoryStore.init(testing.allocator, 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();

    var plan = Plan.init();
    try plan.addStep("a", 0, "k");
    var buffer: [max_journal_bytes]u8 = undefined;
    const bytes = try preview(&plan, &buffer);
    try testing.expect(bytes.len > 0);
    try testing.expect((try backend.load(testing.allocator, "apply:preview")) == null);
    try testing.expect((try resumePlan(backend, testing.allocator, "apply:preview")) == null);

    var empty = Plan.init();
    try testing.expect(empty.isComplete());
    try testing.expect(empty.nextRunnable() == null);
}

test "resume surfaces allocation failure without disturbing the journal" {
    var memory = try store.MemoryStore.init(testing.allocator, 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply:oom-load";

    var plan = Plan.init();
    try plan.addStep("a", 0, "key");
    const revision = try persist(backend, journal_key, &plan, null);

    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    try testing.expectError(error.OutOfMemory, resumePlan(backend, failing.allocator(), journal_key));
    try testing.expect(failing.has_induced_failure);

    const loaded = (try load(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(revision, loaded.revision);
    try testing.expectEqual(StepStatus.pending, loaded.plan.steps[0].status);
}

test "failed persist leaves the prior journal intact" {
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{});
    var memory = try store.MemoryStore.init(failing.allocator(), 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply:oom-store";

    var plan = Plan.init();
    try plan.addStep("a", 0, "key");
    const revision = try persist(backend, journal_key, &plan, null);

    plan.steps[0].status = .done;
    failing.fail_index = failing.alloc_index;
    try testing.expectError(error.OutOfMemory, persist(backend, journal_key, &plan, revision));
    try testing.expect(failing.has_induced_failure);
    failing.fail_index = std.math.maxInt(usize);

    const loaded = (try load(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(revision, loaded.revision);
    try testing.expectEqual(StepStatus.pending, loaded.plan.steps[0].status);
}

test "load rejects a corrupt stored record" {
    var memory = try store.MemoryStore.init(testing.allocator, 2, 64, max_journal_bytes);
    defer memory.deinit();
    const backend = memory.backend();

    _ = try backend.compareAndSwap("apply:bad", null, "NOPE");
    try testing.expectError(error.InvalidEncoding, load(backend, testing.allocator, "apply:bad"));
}
test "a crashed running step reconciles through resume without silent success" {
    var memory = try store.MemoryStore.init(testing.allocator, 4, 64, 512);
    defer memory.deinit();
    const backend = memory.backend();

    var plan = Plan.init();
    try plan.addStep("one", 0, "k1");
    try plan.addStep("two", 1, "k2");
    _ = try beginStep(backend, "apply:1", &plan, 0, try persist(backend, "apply:1", &plan, null));
    const during = (try resumePlan(backend, testing.allocator, "apply:1")).?;
    try testing.expect(during.next == null);
    try testing.expect(during.failed == null);
    try testing.expect(!during.complete);

    var loaded = (try load(backend, testing.allocator, "apply:1")).?;
    _ = try finishStep(backend, "apply:1", &loaded.plan, 0, .failed, loaded.revision);
    var failed = (try resumePlan(backend, testing.allocator, "apply:1")).?;
    try testing.expectEqual(@as(?usize, 0), failed.failed);
    try testing.expect(failed.next == null);
    try testing.expectError(
        error.DependencyNotMet,
        beginStep(backend, "apply:1", &failed.plan, 1, failed.revision),
    );
}
