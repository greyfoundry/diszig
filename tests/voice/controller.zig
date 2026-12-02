//! Voice controller contracts: correlation, move/kick/recovery and shutdown.
//!
//! All tests are local state-machine tests. They open no socket, start no
//! thread and do not contact Discord.

const std = @import("std");
const diszig = @import("diszig");
const voice = diszig.voice;
const controller = voice.controller;
const Snowflake = diszig.Snowflake;

const guild_a = Snowflake.fromU64(100);
const guild_b = Snowflake.fromU64(101);
const user = Snowflake.fromU64(200);
const channel_one = Snowflake.fromU64(300);
const channel_two = Snowflake.fromU64(301);

fn state(guild: Snowflake, channel_id: ?Snowflake, session_id: []const u8) voice.gateway.StateUpdate {
    return .{
        .guild_id = guild,
        .channel_id = channel_id,
        .session_id = session_id,
        .user_id = user,
    };
}

fn server(guild: Snowflake, token: []const u8, endpoint: []const u8) voice.gateway.ServerUpdate {
    return .{
        .guild_id = guild,
        .token = token,
        .endpoint = endpoint,
    };
}

const FakeWork = struct {
    stops: usize = 0,
    joins: usize = 0,

    fn requestStop(context: *anyopaque) void {
        const self: *FakeWork = @ptrCast(@alignCast(context));
        self.stops += 1;
    }

    fn join(context: *anyopaque) void {
        const self: *FakeWork = @ptrCast(@alignCast(context));
        self.joins += 1;
    }

    fn work(self: *FakeWork) controller.Work {
        return .{
            .context = @ptrCast(self),
            .request_stop = requestStop,
            .join = join,
        };
    }
};

const Collector = struct {
    actions: [controller.max_actions]controller.Action = undefined,
    len: usize = 0,

    fn onAction(context: *anyopaque, action: controller.Action) anyerror!void {
        const self: *Collector = @ptrCast(@alignCast(context));
        self.actions[self.len] = action;
        self.len += 1;
    }

    fn handler(self: *Collector) diszig.client.voice.Handler {
        return .{ .context = @ptrCast(self), .callback = onAction };
    }
};

test "state and server correlate in either order without duplicate joins" {
    var state_first = controller.Controller.init(user);
    var actions = try state_first.onState(state(guild_a, channel_one, "s1"));
    try std.testing.expect(actions.isEmpty());
    actions = try state_first.onServer(server(guild_a, "t1", "voice.example"));
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    const join = actions.slice()[0].join;
    try std.testing.expectEqualStrings("s1", join.session_id);
    try std.testing.expectEqualStrings("t1", join.token);
    try std.testing.expectEqual(controller.JoinMode.identify, join.mode);

    var server_first = controller.Controller.init(user);
    actions = try server_first.onServer(server(guild_a, "t1", "voice.example"));
    try std.testing.expect(actions.isEmpty());
    actions = try server_first.onState(state(guild_a, channel_one, "s1"));
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    try std.testing.expectEqual(controller.Phase.joining, server_first.phaseFor(guild_a).?);

    try server_first.markEstablished(guild_a);
    try std.testing.expect((try server_first.onServer(server(guild_a, "t1", "voice.example"))).isEmpty());
    try std.testing.expect((try server_first.onState(state(guild_a, channel_one, "s1"))).isEmpty());
    try std.testing.expectEqual(@as(usize, 1), server_first.sessionCount());
}

test "other users and direct-message server updates are ignored" {
    var c = controller.Controller.init(user);
    const other_user = Snowflake.fromU64(201);

    try std.testing.expect((try c.onState(.{
        .guild_id = guild_a,
        .channel_id = channel_one,
        .session_id = "s",
        .user_id = other_user,
    })).isEmpty());
    try std.testing.expectEqual(@as(usize, 0), c.sessionCount());

    try std.testing.expect((try c.onServer(.{
        .guild_id = null,
        .token = "t",
        .endpoint = "voice.example",
    })).isEmpty());
    try std.testing.expectEqual(@as(usize, 0), c.sessionCount());
}

test "a null channel is a kick and stops without reconnecting" {
    var c = controller.Controller.init(user);
    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);

    var work = FakeWork{};
    try c.attachWork(guild_a, work.work());

    const actions = try c.onState(state(guild_a, null, ""));
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    const stop = actions.slice()[0].stop;
    try std.testing.expectEqual(controller.StopReason.kicked, stop.reason);
    try std.testing.expectEqual(@as(?u16, null), stop.close_code);
    try std.testing.expectEqual(@as(usize, 1), work.stops);
    try std.testing.expectEqual(@as(usize, 1), work.joins);
    try std.testing.expectEqual(@as(usize, 0), c.sessionCount());

    // A later close for the released session does nothing.
    try std.testing.expect(c.onVoiceClose(guild_a, 4015).isEmpty());
}

test "a resumable voice close emits one bounded resume action" {
    var c = controller.Controller.init(user);
    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);

    var work = FakeWork{};
    try c.attachWork(guild_a, work.work());

    const actions = c.onVoiceClose(guild_a, 4015);
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    const join = actions.slice()[0].join;
    try std.testing.expectEqual(controller.JoinMode.resume_session, join.mode);
    try std.testing.expectEqual(controller.Reason.voice_recovery, join.reason);
    try std.testing.expect(join.delay_ms > 0);
    try std.testing.expectEqual(@as(usize, 1), work.joins);
    try std.testing.expectEqual(controller.Phase.joining, c.phaseFor(guild_a).?);
}

test "fatal close stops and clears the session exactly once" {
    var c = controller.Controller.init(user);
    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);

    var work = FakeWork{};
    try c.attachWork(guild_a, work.work());

    const actions = c.onVoiceClose(guild_a, 4014);
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    const stop = actions.slice()[0].stop;
    try std.testing.expectEqual(controller.StopReason.fatal_close, stop.reason);
    try std.testing.expectEqual(@as(?u16, 4014), stop.close_code);
    try std.testing.expectEqual(@as(usize, 1), work.joins);
    try std.testing.expectEqual(@as(usize, 0), c.sessionCount());

    try std.testing.expect(c.onVoiceClose(guild_a, 4014).isEmpty());
    try std.testing.expectEqual(@as(usize, 1), work.joins);
}

test "move rejoins on the new allocation without a duplicate session" {
    var c = controller.Controller.init(user);
    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);

    var work = FakeWork{};
    try c.attachWork(guild_a, work.work());

    const moved = try c.onState(state(guild_a, channel_two, "s2"));
    try std.testing.expectEqual(@as(usize, 1), moved.len);
    const rejoin = moved.slice()[0].rejoin;
    try std.testing.expectEqual(channel_one.toU64(), rejoin.old_channel_id.?.toU64());
    try std.testing.expectEqual(channel_two.toU64(), rejoin.new_channel_id.toU64());
    try std.testing.expectEqual(@as(usize, 1), work.joins);
    try std.testing.expectEqual(controller.Phase.pending, c.phaseFor(guild_a).?);

    const rejoined = try c.onServer(server(guild_a, "t2", "voice.example"));
    try std.testing.expectEqual(@as(usize, 1), rejoined.len);
    const join = rejoined.slice()[0].join;
    try std.testing.expectEqualStrings("s2", join.session_id);
    try std.testing.expectEqualStrings("t2", join.token);
    try std.testing.expectEqual(controller.Reason.move, join.reason);
    try std.testing.expectEqual(@as(usize, 1), c.sessionCount());

    try c.markEstablished(guild_a);
    try std.testing.expectEqual(channel_two.toU64(), c.channelFor(guild_a).?.toU64());
    try std.testing.expect((try c.onServer(server(guild_a, "t2", "voice.example"))).isEmpty());
}

test "shutdown joins all owned work and is idempotent" {
    var c = controller.Controller.init(user);

    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);
    var work_a = FakeWork{};
    try c.attachWork(guild_a, work_a.work());

    _ = try c.onState(state(guild_b, channel_one, "s2"));
    _ = try c.onServer(server(guild_b, "t2", "voice2.example"));
    try c.markEstablished(guild_b);
    var work_b = FakeWork{};
    try c.attachWork(guild_b, work_b.work());

    const first = c.shutdown();
    try std.testing.expectEqual(@as(usize, 2), first.len);
    for (first.slice()) |action| {
        try std.testing.expectEqual(controller.StopReason.shutdown, action.stop.reason);
    }
    try std.testing.expectEqual(@as(usize, 1), work_a.stops);
    try std.testing.expectEqual(@as(usize, 1), work_a.joins);
    try std.testing.expectEqual(@as(usize, 1), work_b.stops);
    try std.testing.expectEqual(@as(usize, 1), work_b.joins);
    try std.testing.expectEqual(@as(usize, 0), c.sessionCount());

    const second = c.shutdown();
    try std.testing.expect(second.isEmpty());
    try std.testing.expectEqual(@as(usize, 1), work_a.joins);
    try std.testing.expectEqual(@as(usize, 1), work_b.joins);
}

test "gateway resume keeps voice; fatal gateway decision stops it" {
    var c = controller.Controller.init(user);
    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);

    var work = FakeWork{};
    try c.attachWork(guild_a, work.work());

    const resumed = c.onGatewayReconnect(diszig.gateway.Decision.resume_session);
    try std.testing.expect(resumed.isEmpty());
    try std.testing.expectEqual(controller.Phase.active, c.phaseFor(guild_a).?);
    try std.testing.expectEqual(@as(usize, 0), work.joins);

    const stopped = c.onGatewayReconnect(diszig.gateway.Decision.fatal);
    try std.testing.expectEqual(@as(usize, 1), stopped.len);
    try std.testing.expectEqual(controller.StopReason.gateway_stopped, stopped.slice()[0].stop.reason);
    try std.testing.expectEqual(@as(usize, 1), work.joins);
    try std.testing.expectEqual(@as(usize, 0), c.sessionCount());
}

test "a server allocation loss closes the transport but keeps the state" {
    var c = controller.Controller.init(user);
    _ = try c.onState(state(guild_a, channel_one, "s1"));
    _ = try c.onServer(server(guild_a, "t1", "voice.example"));
    try c.markEstablished(guild_a);

    var work = FakeWork{};
    try c.attachWork(guild_a, work.work());

    const lost = c.onServerUnavailable(guild_a);
    try std.testing.expectEqual(@as(usize, 1), lost.len);
    try std.testing.expectEqual(controller.StopReason.allocation_gone, lost.slice()[0].stop.reason);
    try std.testing.expectEqual(@as(usize, 1), work.joins);
    try std.testing.expectEqual(controller.Phase.pending, c.phaseFor(guild_a).?);

    const rejoined = try c.onServer(server(guild_a, "t2", "voice.example"));
    try std.testing.expectEqual(@as(usize, 1), rejoined.len);
    try std.testing.expectEqualStrings("t2", rejoined.slice()[0].join.token);
}

test "voice is disabled by default and explicit enablement requires a gateway" {
    try std.testing.expect(!diszig.voice.isAvailable());

    var client = try diszig.client.Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();
    try std.testing.expect(client.voice() == null);
    try client.notifyGatewayReconnect(diszig.gateway.Decision.resume_session);

    var collector = Collector{};
    try std.testing.expectError(
        error.VoiceRequiresGateway,
        diszig.client.Client.init(std.testing.allocator, std.testing.io, .{
            .voice = .{ .user_id = user, .handler = collector.handler() },
        }),
    );
}

test "client voice adapter forwards events and actions to the handler" {
    var collector = Collector{};
    var voice_client = diszig.client.voice.Voice.init(.{
        .user_id = user,
        .handler = collector.handler(),
    });
    defer voice_client.deinit();

    try diszig.client.voice.Voice.onEvent(&voice_client, .{
        .voice_state_update = .{
            .guild_id = guild_a,
            .channel_id = channel_one,
            .user_id = user,
            .session_id = "s1",
            .deaf = false,
            .mute = false,
            .self_deaf = false,
            .self_mute = false,
            .self_video = false,
            .suppress = false,
        },
    });
    try std.testing.expectEqual(@as(usize, 0), collector.len);

    try diszig.client.voice.Voice.onEvent(&voice_client, .{
        .voice_server_update = .{
            .token = "t1",
            .guild_id = guild_a,
            .endpoint = "voice.example",
        },
    });
    try std.testing.expectEqual(@as(usize, 1), collector.len);
    const join = collector.actions[0].join;
    try std.testing.expectEqualStrings("s1", join.session_id);
    try std.testing.expectEqualStrings("t1", join.token);
    try std.testing.expectEqual(guild_a.toU64(), join.guild_id.toU64());
}
