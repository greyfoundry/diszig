//! Small external-storage recipe: CAS lifecycle, queue and snapshot in one
//! program. No Discord request is made; storage is the bounded in-memory
//! backend, which is single-process only.

const std = @import("std");
const diszig = @import("diszig");

pub fn main() !void {
    const allocator = std.heap.page_allocator;

    var memory = try diszig.client.store.MemoryStore.init(allocator, 8, 64, 4096);
    defer memory.deinit();
    const backend = memory.backend();

    var lifecycle = try diszig.client.giveaway_lifecycle.Lifecycle.start(1_000, 60_000);
    try lifecycle.pause(31_000);
    try lifecycle.unpause(40_000);
    _ = try diszig.client.giveaway_lifecycle.persist(backend, "giveaway:recipe", lifecycle, null);

    const loaded = (try diszig.client.giveaway_lifecycle.load(
        backend,
        allocator,
        "giveaway:recipe",
    )) orelse return error.MissingLifecycle;

    var queue = try diszig.client.queue.Queue.init(allocator, 4);
    defer queue.deinit();
    try queue.push(.{
        .id = 1,
        .title = try allocator.dupe(u8, "first"),
        .source = try allocator.dupe(u8, "https://example.invalid/first"),
    });
    var track = try queue.pop();
    defer track.deinit(allocator);

    var roles = [_]diszig.client.managers.Role{.{
        .id = try diszig.Snowflake.parse("3"),
        .guild_id = try diszig.Snowflake.parse("1"),
        .name = try allocator.dupe(u8, "moderator"),
        .permissions = 2048,
    }};
    defer roles[0].deinit(allocator);
    var snapshot = try diszig.client.snapshot.Snapshot.build(allocator, 1, 0, false, &roles, &.{});
    defer snapshot.deinit(allocator);
    var encoded: [1024]u8 = undefined;
    const bytes = try snapshot.encode(&encoded);

    std.debug.print("state={s} queue={d} snapshot={d}\n", .{
        @tagName(loaded.lifecycle.state),
        track.id,
        bytes.len,
    });
}
