//! One REST-only client plus the optional modules it can drive offline:
//! collector, queue/player with a fake audio sink, giveaway selection and a
//! journaled lifecycle on `MemoryStore`, and a webhook snapshot parsed from a
//! local body. No Discord request is made and no token is printed or stored in
//! the snapshot.

const std = @import("std");
const diszig = @import("diszig");

const FakeSink = struct {
    starts: usize = 0,
    stops: usize = 0,
    seeks: usize = 0,
    started_id: ?u64 = null,

    fn start(context: *anyopaque, track: diszig.client.player_audio.TrackView) anyerror!void {
        const self: *FakeSink = @ptrCast(@alignCast(context));
        self.starts += 1;
        self.started_id = track.id;
    }

    fn stop(context: *anyopaque) anyerror!void {
        const self: *FakeSink = @ptrCast(@alignCast(context));
        self.stops += 1;
        self.started_id = null;
    }

    fn seek(context: *anyopaque, position_ms: i64) anyerror!void {
        _ = position_ms;
        const self: *FakeSink = @ptrCast(@alignCast(context));
        self.seeks += 1;
    }

    fn sink(self: *FakeSink) diszig.client.player_audio.Sink {
        return .{ .context = self, .startFn = start, .stopFn = stop, .seekFn = seek };
    }
};

fn makeTrack(allocator: std.mem.Allocator, id: u64, title: []const u8) !diszig.client.queue.Track {
    return .{
        .id = id,
        .title = try allocator.dupe(u8, title),
        .source = try allocator.dupe(u8, "https://example.invalid/audio"),
        .duration_ms = 30_000 + @as(i64, @intCast(id)) * 1_000,
    };
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var client = try diszig.client.Client.init(allocator, io, .{
        .rest = .{ .api_version = .v10 },
    });
    defer client.deinit();

    var collector = try diszig.client.Collector.init(allocator, .{ .max_items = 4 }, 0);
    defer collector.deinit();
    _ = try collector.push(
        "MESSAGE_CREATE",
        1,
        "{\"op\":0,\"t\":\"MESSAGE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"channel_id\":\"2\",\"content\":\"ticket\"}}",
        0,
    );

    var tracks = try diszig.client.queue.Queue.init(allocator, 2);
    defer tracks.deinit();
    try tracks.push(try makeTrack(allocator, 1, "intro"));
    try tracks.push(try makeTrack(allocator, 2, "outro"));
    var first = try tracks.pop();
    defer first.deinit(allocator);

    var prng = std.Random.DefaultPrng.init(0xC0FFEE);
    var player = try diszig.client.queue.Player.init(allocator, .{
        .max_up_next = 4,
        .max_history = 2,
        .random = prng.random(),
        .loop_mode = .off,
    });
    defer player.deinit();
    try player.enqueue(try makeTrack(allocator, 10, "first"));
    try player.enqueue(try makeTrack(allocator, 11, "second"));

    var sink = FakeSink{};
    var adapter = diszig.client.player_audio.Adapter.init(&player, sink.sink());
    defer adapter.deinit();
    const play = try adapter.applyCommand(1, .next);
    const seek = try adapter.applyCommand(2, .{ .seek = 15_000 });

    var memory = try diszig.client.store.MemoryStore.init(
        allocator,
        4,
        64,
        diszig.client.giveaway_lifecycle.max_encoded_bytes,
    );
    defer memory.deinit();
    const backend = memory.backend();

    const entrants = [_]diszig.client.giveaway.Entrant{
        .{ .user_id = try diszig.Snowflake.parse("101"), .weight = 1 },
        .{ .user_id = try diszig.Snowflake.parse("102"), .weight = 2 },
        .{ .user_id = try diszig.Snowflake.parse("103"), .weight = 1 },
    };
    var winners: [2]diszig.Snowflake = undefined;
    const winner_count = try diszig.client.giveaway.selectWinners(
        allocator,
        &entrants,
        &winners,
        prng.random(),
    );

    var lifecycle = try diszig.client.giveaway_lifecycle.Lifecycle.start(1_000, 60_000);
    try lifecycle.pause(31_000);
    try lifecycle.unpause(40_000);
    try lifecycle.end(100_000);
    for (winners[0..winner_count]) |winner| try lifecycle.addWinner(winner.toU64());
    _ = try diszig.client.giveaway_lifecycle.persist(backend, "giveaway:showcase", lifecycle, null);

    const recovered = (try diszig.client.giveaway_lifecycle.recover(
        backend,
        allocator,
        "giveaway:showcase",
    )).?;
    var announced = recovered.lifecycle;
    try announced.markAnnounced(100_001);
    _ = try diszig.client.giveaway_lifecycle.persist(
        backend,
        "giveaway:showcase",
        announced,
        recovered.revision,
    );

    var parsed_webhook = try std.json.parseFromSlice(
        diszig.protocol.models.webhooks.WebhookResponse,
        allocator,
        "{\"id\":\"700\",\"type\":1,\"guild_id\":\"1\",\"channel_id\":\"2\",\"name\":\"ticket-hook\",\"avatar\":null,\"token\":\"local-only-token\"}",
        .{ .ignore_unknown_fields = true },
    );
    defer parsed_webhook.deinit();

    var webhook = diszig.client.managers.Webhook{
        .id = parsed_webhook.value.id,
        .guild_id = parsed_webhook.value.guild_id,
        .channel_id = parsed_webhook.value.channel_id,
        .application_id = parsed_webhook.value.application_id,
        .has_token = parsed_webhook.value.token != null,
    };
    defer webhook.deinit(allocator);
    if (parsed_webhook.value.name) |name| webhook.name = try allocator.dupe(u8, name);
    if (parsed_webhook.value.type.known()) |kind| webhook.kind = @backingInt(kind);

    var stdout_buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout.interface;
    try out.print(
        "collector={d} queue-popped={d} player={s} sink-starts={d} seek={any}; winners={d} lifecycle={s} audit={d} announce={any}; webhook={d}/{s} token-present={any}\n",
        .{
            collector.entries().len,
            first.id,
            @tagName(play.state),
            sink.starts,
            seek.audio,
            winner_count,
            @tagName(announced.state),
            announced.auditEntries().len,
            recovered.needs_announcement,
            webhook.id.toU64(),
            webhook.name orelse "",
            webhook.has_token,
        },
    );
    try out.flush();
}
