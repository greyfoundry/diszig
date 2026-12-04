//! Transport-agnostic executor for an `apply.Plan`.
//!
//! `run` drives one plan through `client.store.Backend` using the journal as the
//! single source of truth. For each step it loads the current plan and revision,
//! picks the first runnable step (`Plan.nextRunnable`), reserves it with
//! `apply.beginStep` (a compare-and-swap write), invokes a caller-supplied
//! executor, and commits the outcome with `apply.finishStep`. The executor is
//! pure application code: this module performs no network I/O and knows nothing
//! about Discord.
//!
//! Failures: an executor error marks the step `failed`. With
//! `Options.stop_on_failure` the call returns immediately; otherwise independent
//! branches keep running while dependents of the failed step stay blocked. A
//! failed step is terminal, so a later call never retries it.
//!
//! Crash recovery: if the journal already contains a `running` step when `run`
//! is entered (the previous owner stopped between `beginStep` and `finishStep`),
//! the call executes nothing and returns the index through `RunResult.running`.
//! The runner never silently re-runs such a step: only the caller can decide
//! whether the remote effect happened and whether to finish the step or fail it.
//!
//! Ownership: `run` retains nothing. `initial_plan` and the executor are
//! borrowed for the duration of the call, and slices passed to the executor
//! borrow the in-memory plan only for that invocation. The only allocation is
//! the temporary record buffer used by `apply.load`, freed before returning.
//! The caller owns `Options.ids` and the journal is owned by the backend.
//!
//! Thread safety: one writer at a time per journal key. `run` relies on the CAS
//! revision to notice a competing writer; it reloads and retries on a
//! `beginStep` conflict, and surfaces a `finishStep` conflict as an error
//! because the executor effect has already happened and state is uncertain.
//!
//! Bounds: each call performs at most `Options.max_steps_per_call` loop
//! iterations, including conflict reloads. `Options.ids`, when supplied, must be
//! at least `Plan.count()` long and is written only at indices below that count.

const std = @import("std");
const apply = @import("apply.zig");
const store = @import("store.zig");

/// Caller implementation of one plan step. `step_id` is the plan id and
/// `step_key` the opaque idempotency key; both borrow the in-memory plan for the
/// duration of the call. The returned `u64` is the created Discord id, or 0 when
/// the step did not create a resource.
pub const Executor = struct {
    context: *anyopaque,
    runFn: *const fn (
        context: *anyopaque,
        step_id: []const u8,
        step_key: []const u8,
    ) anyerror!u64,

    pub fn run(self: Executor, step_id: []const u8, step_key: []const u8) anyerror!u64 {
        return self.runFn(self.context, step_id, step_key);
    }
};

pub const Options = struct {
    /// When true (the default), an executor error marks the step `failed` and
    /// returns immediately. When false, independent branches continue in the
    /// same call.
    stop_on_failure: bool = true,
    /// Maximum loop iterations for this call, including CAS-conflict reloads.
    /// Zero is rejected with `error.InvalidOptions` instead of silently doing
    /// nothing.
    max_steps_per_call: usize = 64,
    /// Optional caller-owned output buffer indexed by step index. A step that
    /// finishes in this call stores its created id, or `null` when the executor
    /// returned 0. Slots for steps not finished in this call are untouched.
    /// Must be empty or at least `Plan.count()` long.
    ids: []?u64 = &.{},
};

pub const RunResult = struct {
    /// True only when every step in the journal is `done`.
    completed: bool,
    /// First failed step, if any. A failed step is terminal and blocks its
    /// dependents across calls.
    failed: ?usize,
    /// First step observed `running` when this call started. Non-null means the
    /// call executed nothing and the caller must reconcile that step. This is
    /// the "recovered running" signal.
    running: ?usize,
    /// Number of `done` steps in the journal when the call returned, across all
    /// previous and current calls.
    done_count: usize,
};

pub const Error = error{
    InvalidOptions,
    IdsBufferTooSmall,
    JournalMissing,
};

/// Runs a plan until it completes, fails, or reaches the per-call budget.
///
/// `initial_plan` is used only to create a missing journal; an existing journal
/// always wins and `initial_plan` is ignored. The returned result reflects the
/// journal state at return. A call that stops with `running` set performed no
/// writes and no executor calls.
pub fn run(
    backend: store.Backend,
    journal_key: []const u8,
    initial_plan: *const apply.Plan,
    executor: *Executor,
    allocator: std.mem.Allocator,
    options: Options,
) !RunResult {
    if (options.max_steps_per_call == 0) return error.InvalidOptions;
    if (options.ids.len != 0 and options.ids.len < initial_plan.count()) {
        return error.IdsBufferTooSmall;
    }

    var plan: apply.Plan = undefined;
    var revision: store.Revision = undefined;

    if (try apply.load(backend, allocator, journal_key)) |loaded| {
        plan = loaded.plan;
        revision = loaded.revision;
    } else {
        plan = initial_plan.*;
        revision = try apply.persist(backend, journal_key, &plan, null);
    }

    if (options.ids.len != 0 and options.ids.len < plan.count()) {
        return error.IdsBufferTooSmall;
    }
    if (firstRunning(&plan)) |running_index| {
        return makeResult(&plan, running_index);
    }

    var attempts: usize = 0;
    while (attempts < options.max_steps_per_call) : (attempts += 1) {
        const index = plan.nextRunnable() orelse break;

        revision = apply.beginStep(backend, journal_key, &plan, index, revision) catch |err| {
            if (err != error.Conflict) return err;
            // Another writer changed the journal between our load and CAS.
            // Reload and re-evaluate instead of guessing; a step that is now
            // running is reported rather than executed twice.
            const reloaded = (try apply.load(backend, allocator, journal_key)) orelse
                return error.JournalMissing;
            plan = reloaded.plan;
            revision = reloaded.revision;
            if (firstRunning(&plan)) |running_index| {
                return makeResult(&plan, running_index);
            }
            continue;
        };

        const created = executor.run(plan.steps[index].id(), plan.steps[index].key()) catch {
            revision = try apply.finishStep(backend, journal_key, &plan, index, .failed, revision);
            if (options.stop_on_failure) return makeResult(&plan, null);
            continue;
        };

        revision = try apply.finishStep(backend, journal_key, &plan, index, .done, revision);
        if (options.ids.len != 0) {
            options.ids[index] = if (created == 0) null else created;
        }
    }

    return makeResult(&plan, null);
}

fn firstRunning(plan: *const apply.Plan) ?usize {
    for (plan.items(), 0..) |step, index| {
        if (step.status == .running) return index;
    }
    return null;
}

fn countDone(plan: *const apply.Plan) usize {
    var count: usize = 0;
    for (plan.items()) |step| {
        if (step.status == .done) count += 1;
    }
    return count;
}

fn makeResult(plan: *const apply.Plan, running: ?usize) RunResult {
    return .{
        .completed = plan.isComplete(),
        .failed = plan.firstFailure(),
        .running = running,
        .done_count = countDone(plan),
    };
}

const testing = std.testing;

const Fake = struct {
    calls: usize = 0,
    order: [apply.max_steps][apply.max_id_bytes]u8 = undefined,
    order_lens: [apply.max_steps]u8 = undefined,
    ids: [apply.max_steps]u64 = undefined,
    fail_id: ?[]const u8 = null,

    fn init() Fake {
        var fake = Fake{};
        for (&fake.ids, 0..) |*id, index| id.* = 1000 + index;
        return fake;
    }

    fn executor(self: *Fake) Executor {
        return .{ .context = self, .runFn = runImpl };
    }

    fn runImpl(context: *anyopaque, step_id: []const u8, step_key: []const u8) anyerror!u64 {
        _ = step_key;
        const self: *Fake = @ptrCast(@alignCast(context));
        if (self.calls >= apply.max_steps) return error.TooManyCalls;
        @memcpy(self.order[self.calls][0..step_id.len], step_id);
        self.order_lens[self.calls] = @intCast(step_id.len);
        self.calls += 1;
        if (self.fail_id) |target| {
            if (std.mem.eql(u8, target, step_id)) return error.FakeFailure;
        }
        return self.ids[self.calls - 1];
    }

    fn callId(self: *const Fake, index: usize) []const u8 {
        return self.order[index][0..self.order_lens[index]];
    }
};

fn testStore() !store.MemoryStore {
    return store.MemoryStore.init(testing.allocator, 2, 64, apply.max_journal_bytes);
}

fn idsBuffer() [apply.max_steps]?u64 {
    var ids: [apply.max_steps]?u64 = undefined;
    @memset(&ids, null);
    return ids;
}

test "runs runnable steps in dependency order and records ids" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:order";

    var plan = apply.Plan.init();
    try plan.addStep("alpha", 0, "k-alpha");
    try plan.addStep("beta", @as(u128, 1) << 0, "k-beta");
    try plan.addStep("gamma", @as(u128, 1) << 1, "");
    try plan.addStep("side", 0, "");

    var fake = Fake.init();
    fake.ids[3] = 0;
    var executor = fake.executor();
    var ids = idsBuffer();
    ids[4] = 777;

    const result = try run(backend, journal_key, &plan, &executor, testing.allocator, .{ .ids = &ids });

    try testing.expect(result.completed);
    try testing.expect(result.failed == null);
    try testing.expect(result.running == null);
    try testing.expectEqual(@as(usize, 4), result.done_count);
    try testing.expectEqual(@as(usize, 4), fake.calls);
    try testing.expectEqualStrings("alpha", fake.callId(0));
    try testing.expectEqualStrings("beta", fake.callId(1));
    try testing.expectEqualStrings("gamma", fake.callId(2));
    try testing.expectEqualStrings("side", fake.callId(3));

    try testing.expectEqual(@as(?u64, 1000), ids[0]);
    try testing.expectEqual(@as(?u64, 1001), ids[1]);
    try testing.expectEqual(@as(?u64, 1002), ids[2]);
    try testing.expectEqual(@as(?u64, null), ids[3]);
    try testing.expectEqual(@as(?u64, 777), ids[4]);

    const resumed = (try apply.resumePlan(backend, testing.allocator, journal_key)).?;
    try testing.expect(resumed.complete);
}

test "a failed journal step blocks dependents and independent work runs" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:blocked";

    var plan = apply.Plan.init();
    try plan.addStep("prepare", 0, "");
    try plan.addStep("dependent", @as(u128, 1) << 0, "");
    try plan.addStep("transitive", @as(u128, 1) << 1, "");
    try plan.addStep("side", 0, "");

    var revision = try apply.persist(backend, journal_key, &plan, null);
    revision = try apply.beginStep(backend, journal_key, &plan, 0, revision);
    _ = try apply.finishStep(backend, journal_key, &plan, 0, .failed, revision);

    var fake = Fake.init();
    var executor = fake.executor();

    const result = try run(backend, journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expect(!result.completed);
    try testing.expectEqual(@as(?usize, 0), result.failed);
    try testing.expect(result.running == null);
    try testing.expectEqual(@as(usize, 1), result.done_count);
    try testing.expectEqual(@as(usize, 1), fake.calls);
    try testing.expectEqualStrings("side", fake.callId(0));

    // A second call does not re-run the failed step or the finished side step.
    const again = try run(backend, journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expect(!again.completed);
    try testing.expectEqual(@as(?usize, 0), again.failed);
    try testing.expectEqual(@as(usize, 1), again.done_count);
    try testing.expectEqual(@as(usize, 1), fake.calls);
}

test "executor failure stops the call and the next call resumes independently" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:stop";

    var plan = apply.Plan.init();
    try plan.addStep("create", 0, "k-create");
    try plan.addStep("dependent", @as(u128, 1) << 0, "");
    try plan.addStep("independent", 0, "");

    var fake = Fake.init();
    fake.fail_id = "create";
    var executor = fake.executor();
    var ids = idsBuffer();

    const result = try run(backend, journal_key, &plan, &executor, testing.allocator, .{ .ids = &ids });
    try testing.expect(!result.completed);
    try testing.expectEqual(@as(?usize, 0), result.failed);
    try testing.expect(result.running == null);
    try testing.expectEqual(@as(usize, 0), result.done_count);
    try testing.expectEqual(@as(usize, 1), fake.calls);
    try testing.expectEqual(@as(?u64, null), ids[0]);

    // The failed step is terminal, but the independent branch still runs.
    fake.fail_id = null;
    const resumed = try run(backend, journal_key, &plan, &executor, testing.allocator, .{ .ids = &ids });
    try testing.expect(!resumed.completed);
    try testing.expectEqual(@as(?usize, 0), resumed.failed);
    try testing.expectEqual(@as(usize, 1), resumed.done_count);
    try testing.expectEqual(@as(usize, 2), fake.calls);
    try testing.expectEqualStrings("independent", fake.callId(1));
    try testing.expectEqual(@as(?u64, 1001), ids[2]);
}

test "continue-on-failure keeps independent branches running" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:continue";

    var plan = apply.Plan.init();
    try plan.addStep("broken", 0, "");
    try plan.addStep("independent", 0, "");
    try plan.addStep("dependent", @as(u128, 1) << 0, "");

    var fake = Fake.init();
    fake.fail_id = "broken";
    var executor = fake.executor();

    const result = try run(backend, journal_key, &plan, &executor, testing.allocator, .{
        .stop_on_failure = false,
    });
    try testing.expect(!result.completed);
    try testing.expectEqual(@as(?usize, 0), result.failed);
    try testing.expect(result.running == null);
    try testing.expectEqual(@as(usize, 1), result.done_count);
    try testing.expectEqual(@as(usize, 2), fake.calls);
    try testing.expectEqualStrings("broken", fake.callId(0));
    try testing.expectEqualStrings("independent", fake.callId(1));

    // The dependent stays blocked; nothing more is runnable.
    const again = try run(backend, journal_key, &plan, &executor, testing.allocator, .{
        .stop_on_failure = false,
    });
    try testing.expect(!again.completed);
    try testing.expectEqual(@as(?usize, 0), again.failed);
    try testing.expectEqual(@as(usize, 2), fake.calls);
}

test "a running journal step is reported instead of re-executed" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:crash";

    var plan = apply.Plan.init();
    try plan.addStep("one", 0, "k1");
    try plan.addStep("two", @as(u128, 1) << 0, "k2");

    const revision = try apply.persist(backend, journal_key, &plan, null);
    // Simulate a crash between begin and executor: the journal says running.
    _ = try apply.beginStep(backend, journal_key, &plan, 0, revision);

    var fake = Fake.init();
    var executor = fake.executor();

    const recovered = try run(backend, journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expect(!recovered.completed);
    try testing.expect(recovered.failed == null);
    try testing.expectEqual(@as(?usize, 0), recovered.running);
    try testing.expectEqual(@as(usize, 0), recovered.done_count);
    try testing.expectEqual(@as(usize, 0), fake.calls);

    // Repeating the call still reports the same running step and runs nothing.
    const repeated = try run(backend, journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expectEqual(@as(?usize, 0), repeated.running);
    try testing.expectEqual(@as(usize, 0), fake.calls);

    // Caller policy: reconcile the interrupted step, then resume normally.
    var loaded = (try apply.load(backend, testing.allocator, journal_key)).?;
    _ = try apply.finishStep(backend, journal_key, &loaded.plan, 0, .done, loaded.revision);

    const finished = try run(backend, journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expect(finished.completed);
    try testing.expect(finished.running == null);
    try testing.expectEqual(@as(usize, 2), finished.done_count);
    try testing.expectEqual(@as(usize, 1), fake.calls);
    try testing.expectEqualStrings("two", fake.callId(0));
}

test "the per-call budget bounds work without running steps twice" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:budget";

    var plan = apply.Plan.init();
    try plan.addStep("a", 0, "");
    try plan.addStep("b", 0, "");
    try plan.addStep("c", 0, "");
    try plan.addStep("d", 0, "");

    var fake = Fake.init();
    var executor = fake.executor();

    const first = try run(backend, journal_key, &plan, &executor, testing.allocator, .{
        .max_steps_per_call = 2,
    });
    try testing.expect(!first.completed);
    try testing.expect(first.failed == null);
    try testing.expect(first.running == null);
    try testing.expectEqual(@as(usize, 2), first.done_count);
    try testing.expectEqual(@as(usize, 2), fake.calls);

    const second = try run(backend, journal_key, &plan, &executor, testing.allocator, .{
        .max_steps_per_call = 2,
    });
    try testing.expect(second.completed);
    try testing.expectEqual(@as(usize, 4), second.done_count);
    try testing.expectEqual(@as(usize, 4), fake.calls);
    try testing.expectEqualStrings("a", fake.callId(0));
    try testing.expectEqualStrings("b", fake.callId(1));
    try testing.expectEqualStrings("c", fake.callId(2));
    try testing.expectEqualStrings("d", fake.callId(3));
}

test "invalid options and short id buffers are rejected before any write" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();

    var plan = apply.Plan.init();
    try plan.addStep("a", 0, "");
    try plan.addStep("b", 0, "");

    var fake = Fake.init();
    var executor = fake.executor();

    try testing.expectError(
        error.InvalidOptions,
        run(backend, "apply-runner:zero", &plan, &executor, testing.allocator, .{ .max_steps_per_call = 0 }),
    );
    try testing.expect((try apply.load(backend, testing.allocator, "apply-runner:zero")) == null);

    var short = [_]?u64{null};
    try testing.expectError(
        error.IdsBufferTooSmall,
        run(backend, "apply-runner:short", &plan, &executor, testing.allocator, .{ .ids = &short }),
    );
    try testing.expect((try apply.load(backend, testing.allocator, "apply-runner:short")) == null);
    try testing.expectEqual(@as(usize, 0), fake.calls);
}

test "an empty plan completes without invoking the executor" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();

    var plan = apply.Plan.init();
    var fake = Fake.init();
    var executor = fake.executor();

    const result = try run(backend, "apply-runner:empty", &plan, &executor, testing.allocator, .{});
    try testing.expect(result.completed);
    try testing.expect(result.failed == null);
    try testing.expect(result.running == null);
    try testing.expectEqual(@as(usize, 0), result.done_count);
    try testing.expectEqual(@as(usize, 0), fake.calls);
}

test "load allocation failure leaves the journal and executor untouched" {
    var memory = try testStore();
    defer memory.deinit();
    const backend = memory.backend();
    const journal_key = "apply-runner:oom";

    var plan = apply.Plan.init();
    try plan.addStep("a", 0, "key");
    const revision = try apply.persist(backend, journal_key, &plan, null);

    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    var fake = Fake.init();
    var executor = fake.executor();

    try testing.expectError(
        error.OutOfMemory,
        run(backend, journal_key, &plan, &executor, failing.allocator(), .{}),
    );
    try testing.expect(failing.has_induced_failure);
    try testing.expectEqual(@as(usize, 0), fake.calls);

    const loaded = (try apply.load(backend, testing.allocator, journal_key)).?;
    try testing.expectEqual(revision, loaded.revision);
    try testing.expectEqual(apply.StepStatus.pending, loaded.plan.steps[0].status);
}

const ConflictInjector = struct {
    inner: store.Backend,
    fail_cas_call: ?usize = null,
    cas_calls: usize = 0,

    fn backend(self: *ConflictInjector) store.Backend {
        return .{
            .context = self,
            .loadFn = loadImpl,
            .compareAndSwapFn = casImpl,
            .eraseFn = eraseImpl,
        };
    }

    fn loadImpl(context: *anyopaque, allocator: std.mem.Allocator, key: []const u8) !?store.Record {
        const self: *ConflictInjector = @ptrCast(@alignCast(context));
        return self.inner.load(allocator, key);
    }

    fn casImpl(
        context: *anyopaque,
        key: []const u8,
        expected: ?store.Revision,
        value: []const u8,
    ) !store.Revision {
        const self: *ConflictInjector = @ptrCast(@alignCast(context));
        self.cas_calls += 1;
        if (self.fail_cas_call) |target| {
            if (self.cas_calls == target) return error.Conflict;
        }
        return self.inner.compareAndSwap(key, expected, value);
    }

    fn eraseImpl(context: *anyopaque, key: []const u8, expected: ?store.Revision) !void {
        const self: *ConflictInjector = @ptrCast(@alignCast(context));
        return self.inner.erase(key, expected);
    }
};

test "a begin conflict reloads and completes without double-running steps" {
    var memory = try testStore();
    defer memory.deinit();
    const journal_key = "apply-runner:begin-conflict";

    var plan = apply.Plan.init();
    try plan.addStep("one", 0, "");
    try plan.addStep("two", @as(u128, 1) << 0, "");
    _ = try apply.persist(memory.backend(), journal_key, &plan, null);

    var injector = ConflictInjector{ .inner = memory.backend(), .fail_cas_call = 1 };
    var fake = Fake.init();
    var executor = fake.executor();

    const result = try run(injector.backend(), journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expect(result.completed);
    try testing.expectEqual(@as(usize, 2), result.done_count);
    try testing.expectEqual(@as(usize, 2), fake.calls);
    try testing.expectEqualStrings("one", fake.callId(0));
    try testing.expectEqualStrings("two", fake.callId(1));
    // begin, conflicted begin, begin retry, finish, begin, finish.
    try testing.expectEqual(@as(usize, 5), injector.cas_calls);
}

test "a finish conflict surfaces and the next call reports recovery" {
    var memory = try testStore();
    defer memory.deinit();
    const journal_key = "apply-runner:finish-conflict";

    var plan = apply.Plan.init();
    try plan.addStep("one", 0, "k1");
    _ = try apply.persist(memory.backend(), journal_key, &plan, null);

    // First CAS reserves the step, the second (finish) is forced to conflict.
    var injector = ConflictInjector{ .inner = memory.backend(), .fail_cas_call = 2 };
    var fake = Fake.init();
    var executor = fake.executor();
    var ids = idsBuffer();

    try testing.expectError(
        error.Conflict,
        run(injector.backend(), journal_key, &plan, &executor, testing.allocator, .{ .ids = &ids }),
    );
    try testing.expectEqual(@as(usize, 1), fake.calls);
    try testing.expectEqual(@as(?u64, null), ids[0]);

    const observed = (try apply.resumePlan(memory.backend(), testing.allocator, journal_key)).?;
    try testing.expect(!observed.complete);
    try testing.expect(observed.failed == null);
    try testing.expect(observed.next == null);
    try testing.expectEqual(apply.StepStatus.running, observed.plan.steps[0].status);

    // The next call must not repeat the ambiguous remote effect silently.
    const recovered = try run(memory.backend(), journal_key, &plan, &executor, testing.allocator, .{});
    try testing.expect(!recovered.completed);
    try testing.expectEqual(@as(?usize, 0), recovered.running);
    try testing.expectEqual(@as(usize, 1), fake.calls);
}
