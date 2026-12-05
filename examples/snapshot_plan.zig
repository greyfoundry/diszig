//! Snapshot and restore planning without Discord I/O.
//!
//! The program builds a metadata snapshot from role/channel rows, previews the
//! zero-write merge plans, refuses a destructive removal without explicit
//! authorization, maps created ids through a remap with null slots, and drives a
//! journaled `apply_runner` plan against the in-memory store with a fake
//! executor. No network request is made.

const std = @import("std");
const diszig = @import("diszig");

const FakeExecutor = struct {
    next_id: u64 = 5000,
    calls: usize = 0,

    fn executor(self: *FakeExecutor) diszig.client.apply_runner.Executor {
        return .{ .context = self, .runFn = runImpl };
    }

    fn runImpl(context: *anyopaque, step_id: []const u8, step_key: []const u8) anyerror!u64 {
        _ = step_key;
        const self: *FakeExecutor = @ptrCast(@alignCast(context));
        self.calls += 1;
        // A step may create nothing; the runner records null for a zero id.
        if (std.mem.eql(u8, step_id, "publish")) return 0;
        const id = self.next_id;
        self.next_id += 1;
        return id;
    }
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const guild_id = 1;

    var roles = [_]diszig.client.managers.Role{
        .{
            .id = try diszig.Snowflake.parse("3"),
            .guild_id = try diszig.Snowflake.parse("1"),
            .name = try allocator.dupe(u8, "moderator"),
            .position = 2,
            .permissions = 2048,
            .color = 1,
        },
        .{
            .id = try diszig.Snowflake.parse("4"),
            .guild_id = try diszig.Snowflake.parse("1"),
            .name = try allocator.dupe(u8, "member"),
            .position = 1,
            .permissions = 1024,
        },
    };
    defer for (&roles) |*role| role.deinit(allocator);

    var channels = [_]diszig.client.managers.Channel{
        .{
            .id = try diszig.Snowflake.parse("5"),
            .guild_id = try diszig.Snowflake.parse("1"),
            .type = 0,
            .name = try allocator.dupe(u8, "general"),
        },
    };
    defer for (&channels) |*channel| channel.deinit(allocator);

    var snapshot = try diszig.client.snapshot.Snapshot.build(
        allocator,
        guild_id,
        1_700_000_000_000,
        false,
        &roles,
        &channels,
    );
    defer snapshot.deinit(allocator);

    // Live rows that partly match the snapshot. Matching is by name (and by
    // name+kind for channels); live-only rows are preserved, never deleted.
    var current_roles = [_]diszig.client.managers.Role{
        .{
            .id = try diszig.Snowflake.parse("3"),
            .guild_id = try diszig.Snowflake.parse("1"),
            .name = try allocator.dupe(u8, "moderator"),
            .position = 2,
            .permissions = 4096,
        },
        .{
            .id = try diszig.Snowflake.parse("9"),
            .guild_id = try diszig.Snowflake.parse("1"),
            .name = try allocator.dupe(u8, "external"),
        },
    };
    defer for (&current_roles) |*role| role.deinit(allocator);

    var role_plans: [2]diszig.client.snapshot.RolePlan = undefined;
    const role_plan_count = try diszig.client.snapshot.planRoles(snapshot, &current_roles, &role_plans);

    var current_channels = [_]diszig.client.managers.Channel{
        .{
            .id = try diszig.Snowflake.parse("5"),
            .guild_id = try diszig.Snowflake.parse("1"),
            .type = 0,
            .name = try allocator.dupe(u8, "general"),
        },
    };
    defer for (&current_channels) |*channel| channel.deinit(allocator);

    var channel_plans: [1]diszig.client.snapshot.ChannelPlan = undefined;
    const channel_plan_count = try diszig.client.snapshot.planChannels(
        snapshot,
        &current_channels,
        &channel_plans,
    );

    // Destructive removals are gated. Without the explicit flag the planner
    // writes nothing and returns `error.DestructiveNotAuthorized`.
    var removals: [2]diszig.client.snapshot.Removal = undefined;
    const removal = diszig.client.snapshot.planRoleRemovals(
        snapshot,
        &current_roles,
        &removals,
        false,
    );
    if (removal) |_| return error.ExpectedDestructiveRefusal else |err| {
        if (err != error.DestructiveNotAuthorized) return err;
    }

    // One role id, one null role slot, one channel id. Nulls resolve to
    // `error.Unmapped` instead of zero.
    var remap_ids = [_]?u64{ 9001, null, 9100 };
    const remap = try diszig.client.snapshot.Remap.buildRemap(snapshot, &remap_ids);
    const mapped_role = try remap.resolveRole(0);
    const unmapped_role = remap.resolveRole(1);
    if (unmapped_role) |_| return error.ExpectedUnmapped else |err| {
        if (err != error.Unmapped) return err;
    }
    const mapped_channel = try remap.resolveChannel(0);

    // Journaled apply plan over the in-memory backend. The fake executor
    // returns created ids; `publish` returns zero so the runner records null.
    var plan = diszig.client.apply.Plan.init();
    try plan.addStep("create-role", 0, "idem-role");
    try plan.addStep("create-channel", @as(u128, 1) << 0, "idem-channel");
    try plan.addStep("publish", @as(u128, 1) << 1, "idem-publish");

    var memory = try diszig.client.store.MemoryStore.init(
        allocator,
        4,
        64,
        diszig.client.apply.max_journal_bytes,
    );
    defer memory.deinit();
    const backend = memory.backend();

    var fake = FakeExecutor{};
    var executor = fake.executor();
    var applied_ids: [3]?u64 = .{ null, null, null };
    const result = try diszig.client.apply_runner.run(
        backend,
        "apply:snapshot-example",
        &plan,
        &executor,
        allocator,
        .{ .ids = &applied_ids },
    );

    var stdout_buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const out = &stdout.interface;
    try out.print(
        "snapshot roles={d} channels={d}; plans roles={d}/{s} channels={d}/{s}; removal-refused={any}; remap={d}/unmapped/{d}; apply completed={any} calls={d} done={d} ids={any}/{any}/{any}\n",
        .{
            snapshot.roles.len,
            snapshot.channels.len,
            role_plan_count,
            @tagName(role_plans[0].action),
            channel_plan_count,
            @tagName(channel_plans[0].action),
            true,
            mapped_role,
            mapped_channel,
            result.completed,
            fake.calls,
            result.done_count,
            applied_ids[0],
            applied_ids[1],
            applied_ids[2],
        },
    );
    try out.flush();
}
