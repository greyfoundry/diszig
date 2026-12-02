//! Bounded voice controller: main-Gateway correlation and session lifecycles.
//!
//! The controller is deliberately synchronous and owns no socket, thread or
//! native voice object. It correlates the two main-Gateway events
//! (`VOICE_STATE_UPDATE` and `VOICE_SERVER_UPDATE`) in either order, keeps at
//! most `max_sessions` guild sessions, and returns explicit actions for the
//! application to execute:
//!
//! - `join`: open/reopen a voice transport and Identify (or Resume).
//! - `rejoin`: close the previous transport and wait for the new server update
//!   (used for a channel move; the previous token cannot be reused).
//! - `stop`: close the transport and do not reconnect.
//!
//! A caller that actually runs a voice loop registers it with `attachWork`. The
//! controller joins that work on leave, move, voice close, kick and shutdown.
//! It never spawns work itself, so there is no hidden thread or service.
//!
//! Recovery uses `recovery.zig` (voice close codes) and the existing
//! `gateway.recovery.Decision` for a main-Gateway reconnect. Fatal close codes
//! and gateway re-identify/stop decisions terminate the session; a gateway
//! resume leaves the independent voice socket alone. A kick is detected from a
//! `VOICE_STATE_UPDATE` whose `channel_id` is null and stops immediately.
//!
//! Ownership: the controller copies the session id, token and endpoint into
//! fixed, bounded buffers. Slices in returned actions borrow those buffers and
//! remain valid until the next controller call or until the slot is cleared.
//! Token buffers are zeroed when a session ends. No allocation occurs after
//! `init`, so a controller cannot fail part-way through a lifecycle operation.

const std = @import("std");
const protocol = @import("protocol");
const main_gateway = @import("gateway");
const voice_gateway = @import("gateway.zig");
const recovery_mod = @import("recovery.zig");

/// Simultaneous guild voice sessions. Discord allows one voice channel per
/// guild; this bounds how many guilds one controller tracks at once.
pub const max_sessions: usize = 4;
pub const max_actions: usize = max_sessions + 1;

pub const max_session_id: usize = 128;
pub const max_token: usize = 512;
pub const max_endpoint: usize = 512;

pub const Error = voice_gateway.Error || error{
    TooManySessions,
    UnknownSession,
    InvalidState,
    WorkAlreadyAttached,
    SessionIdTooLong,
    TokenTooLong,
    EndpointTooLong,
};

pub const Phase = enum {
    /// Slot holds no session.
    unused,
    /// Have one half of the correlation (state or server), waiting for the
    /// other half, or waiting for a new server update after a move.
    pending,
    /// A join action was issued; the application is opening the transport.
    joining,
    /// The application confirmed the voice transport is established.
    active,
    /// A voice socket closed and a bounded recovery action is waiting for the
    /// server half of the correlation.
    recovering,
};

pub const JoinMode = enum {
    /// Opcode 0 Identify (a new voice session).
    identify,
    /// Opcode 7 Resume (the same voice session after a 4015 close).
    resume_session,
};

pub const Reason = enum {
    initial,
    move,
    voice_recovery,
    server_update,
};

pub const StopReason = enum {
    kicked,
    left,
    fatal_close,
    gateway_stopped,
    allocation_gone,
    shutdown,
};

/// A join/reconnect request. All slices borrow controller buffers until the
/// next controller call. `token` is a credential: never log or persist it.
pub const Join = struct {
    guild_id: protocol.Snowflake,
    channel_id: protocol.Snowflake,
    user_id: protocol.Snowflake,
    session_id: []const u8,
    token: []const u8,
    endpoint: []const u8,
    mode: JoinMode,
    reason: Reason,
    /// Suggested bounded backoff before reconnecting; zero for a fresh join.
    delay_ms: u32 = 0,
};

pub const Rejoin = struct {
    guild_id: protocol.Snowflake,
    old_channel_id: ?protocol.Snowflake,
    new_channel_id: protocol.Snowflake,
};

pub const Stop = struct {
    guild_id: protocol.Snowflake,
    channel_id: ?protocol.Snowflake,
    close_code: ?u16 = null,
    reason: StopReason,
};

pub const Action = union(enum) {
    join: Join,
    rejoin: Rejoin,
    stop: Stop,
};

pub const Actions = struct {
    buffer: [max_actions]Action = undefined,
    len: usize = 0,

    pub fn slice(self: *const Actions) []const Action {
        return self.buffer[0..self.len];
    }

    pub fn add(self: *Actions, action: Action) void {
        if (self.len < self.buffer.len) {
            self.buffer[self.len] = action;
            self.len += 1;
        }
    }

    pub fn isEmpty(self: *const Actions) bool {
        return self.len == 0;
    }
};

/// Owned application work attached to a session. `request_stop` must be safe to
/// call more than once; `join` is called exactly once by the controller when it
/// releases the work, and must return after the work has stopped.
pub const Work = struct {
    context: *anyopaque,
    request_stop: *const fn (context: *anyopaque) void,
    join: *const fn (context: *anyopaque) void,

    pub fn stopAndJoin(self: Work) void {
        self.request_stop(self.context);
        self.join(self.context);
    }
};

const Slot = struct {
    phase: Phase = .unused,
    guild_id: protocol.Snowflake = .{ .value = 0 },
    channel_id: ?protocol.Snowflake = null,
    session_buffer: [max_session_id]u8 = undefined,
    session_len: usize = 0,
    token_buffer: [max_token]u8 = undefined,
    token_len: usize = 0,
    endpoint_buffer: [max_endpoint]u8 = undefined,
    endpoint_len: usize = 0,
    has_state: bool = false,
    has_server: bool = false,
    recovery: recovery_mod.Recovery = undefined,
    work: ?Work = null,
    pending_mode: JoinMode = .identify,
    pending_reason: Reason = .initial,
    pending_delay: u32 = 0,

    fn empty() Slot {
        return .{
            .phase = .unused,
            .recovery = recovery_mod.Recovery.init(.{}),
        };
    }

    fn begin(guild_id: protocol.Snowflake) Slot {
        return .{
            .phase = .pending,
            .guild_id = guild_id,
            .recovery = recovery_mod.Recovery.init(.{}),
        };
    }

    fn session(self: *const Slot) []const u8 {
        return self.session_buffer[0..self.session_len];
    }

    fn token(self: *const Slot) []const u8 {
        return self.token_buffer[0..self.token_len];
    }

    fn endpoint(self: *const Slot) []const u8 {
        return self.endpoint_buffer[0..self.endpoint_len];
    }

    fn setState(self: *Slot, channel_id: protocol.Snowflake, session_id: []const u8) Error!void {
        if (session_id.len > max_session_id) return error.SessionIdTooLong;
        @memcpy(self.session_buffer[0..session_id.len], session_id);
        self.session_len = session_id.len;
        self.channel_id = channel_id;
        self.has_state = true;
    }

    fn setServer(self: *Slot, server_token: []const u8, endpoint_url: []const u8) Error!void {
        if (server_token.len > max_token) return error.TokenTooLong;
        if (endpoint_url.len > max_endpoint) return error.EndpointTooLong;
        @memcpy(self.token_buffer[0..server_token.len], server_token);
        @memcpy(self.endpoint_buffer[0..endpoint_url.len], endpoint_url);
        self.token_len = server_token.len;
        self.endpoint_len = endpoint_url.len;
        self.has_server = true;
    }

    fn clearServer(self: *Slot) void {
        @memset(&self.token_buffer, 0);
        @memset(&self.endpoint_buffer, 0);
        self.token_len = 0;
        self.endpoint_len = 0;
        self.has_server = false;
    }

    fn release(self: *Slot) void {
        @memset(&self.session_buffer, 0);
        @memset(&self.token_buffer, 0);
        @memset(&self.endpoint_buffer, 0);
        self.phase = .unused;
        self.guild_id = .{ .value = 0 };
        self.channel_id = null;
        self.session_len = 0;
        self.token_len = 0;
        self.endpoint_len = 0;
        self.has_state = false;
        self.has_server = false;
        self.work = null;
        self.recovery = recovery_mod.Recovery.init(.{});
        self.pending_mode = .identify;
        self.pending_reason = .initial;
        self.pending_delay = 0;
    }

    fn sameState(self: *const Slot, channel_id: protocol.Snowflake, session_id: []const u8) bool {
        if (!self.has_state or self.channel_id == null) return false;
        return sameId(self.channel_id.?, channel_id) and std.mem.eql(u8, self.session(), session_id);
    }

    fn sameServer(self: *const Slot, server_token: []const u8, endpoint_url: []const u8) bool {
        if (!self.has_server) return false;
        return std.mem.eql(u8, self.token(), server_token) and std.mem.eql(u8, self.endpoint(), endpoint_url);
    }
};

pub const Controller = struct {
    user_id: protocol.Snowflake,
    shutdown_done: bool = false,
    slots: [max_sessions]Slot = undefined,

    /// `user_id` is the bot's own user id; only voice states for that user are
    /// correlated. All buffers are bounded, so init performs no allocation.
    pub fn init(user_id: protocol.Snowflake) Controller {
        var self: Controller = .{ .user_id = user_id };
        for (&self.slots) |*slot| slot.* = Slot.empty();
        return self;
    }

    /// Correlates one `VOICE_STATE_UPDATE`. Other users' updates are ignored.
    /// A null `channel_id` is a kick/leave and stops the session. A changed
    /// channel or session while a transport exists emits `rejoin` and discards
    /// the old server token; the voice server allocates a new one for the move.
    pub fn onState(self: *Controller, update: voice_gateway.StateUpdate) Error!Actions {
        var actions = Actions{};
        if (self.shutdown_done) return actions;
        if (!sameId(update.user_id, self.user_id)) return actions;

        if (update.channel_id == null) {
            const slot = self.slotFor(update.guild_id) orelse return actions;
            return self.stopSlot(slot, .kicked, null);
        }

        if (update.session_id.len > max_session_id) return error.SessionIdTooLong;
        const channel_id = update.channel_id.?;

        const existing = self.slotFor(update.guild_id);
        const created = existing == null;
        const slot = existing orelse try self.ensureSlot(update.guild_id);
        errdefer if (created) self.clearSlot(slot);

        try self.validateState(slot, update);

        if (!slot.sameState(channel_id, update.session_id) and
            (slot.phase == .active or slot.phase == .joining or slot.phase == .recovering))
        {
            const old_channel = slot.channel_id;
            self.stopWork(slot);
            slot.clearServer();
            try slot.setState(channel_id, update.session_id);
            slot.phase = .pending;
            slot.pending_mode = .identify;
            slot.pending_reason = .move;
            slot.pending_delay = 0;
            actions.add(.{ .rejoin = .{
                .guild_id = update.guild_id,
                .old_channel_id = old_channel,
                .new_channel_id = channel_id,
            } });
            return actions;
        }

        try slot.setState(channel_id, update.session_id);

        // Duplicate state for an issued/established session is a mute/deaf or
        // session refresh, not a second join.
        if (slot.phase == .active or slot.phase == .joining) return actions;

        if (!slot.has_server) {
            slot.phase = .pending;
            return actions;
        }

        self.emitJoin(slot, &actions);
        return actions;
    }

    /// Correlates one `VOICE_SERVER_UPDATE`. A null `guild_id` is a direct
    /// message call and is not handled by this controller. A repeated update
    /// for the same session is ignored; a new token/endpoint replaces the old
    /// transport (the previous session cannot be reused).
    pub fn onServer(self: *Controller, update: voice_gateway.ServerUpdate) Error!Actions {
        var actions = Actions{};
        if (self.shutdown_done) return actions;
        const guild_id = update.guild_id orelse return actions;

        if (update.token.len > max_token) return error.TokenTooLong;
        if (update.endpoint.len > max_endpoint) return error.EndpointTooLong;
        var probe = voice_gateway.Correlator.init(guild_id, self.user_id);
        _ = try probe.onServer(update);

        const existing = self.slotFor(guild_id);
        const created = existing == null;
        const slot = existing orelse try self.ensureSlot(guild_id);
        errdefer if (created) self.clearSlot(slot);

        if (slot.sameServer(update.token, update.endpoint) and
            (slot.phase == .active or slot.phase == .joining))
        {
            return actions;
        }

        if (slot.phase == .active or slot.phase == .joining) {
            // A new allocation for an existing session. Close the old
            // transport first; the application must not keep both.
            self.stopWork(slot);
            try slot.setServer(update.token, update.endpoint);
            slot.pending_mode = .identify;
            slot.pending_reason = .server_update;
            slot.pending_delay = 0;
            slot.phase = .pending;
            if (slot.has_state) self.emitJoin(slot, &actions);
            return actions;
        }

        try slot.setServer(update.token, update.endpoint);
        if (!slot.has_state) {
            slot.phase = .pending;
            return actions;
        }
        self.emitJoin(slot, &actions);
        return actions;
    }

    /// The voice server allocation is gone. Close any transport but keep the
    /// state half so a later server update can rejoin without a duplicate join.
    pub fn onServerUnavailable(self: *Controller, guild_id: protocol.Snowflake) Actions {
        var actions = Actions{};
        if (self.shutdown_done) return actions;
        const slot = self.slotFor(guild_id) orelse return actions;

        self.stopWork(slot);
        slot.clearServer();
        if (slot.has_state) {
            slot.phase = .pending;
            slot.pending_mode = .identify;
            slot.pending_reason = .server_update;
            slot.pending_delay = 0;
        } else {
            self.clearSlot(slot);
        }
        actions.add(.{ .stop = .{
            .guild_id = guild_id,
            .channel_id = slot.channel_id,
            .reason = .allocation_gone,
        } });
        return actions;
    }

    /// Handles a voice WebSocket close with the documented bounded recovery
    /// policy. Fatal codes stop and clear the slot; a resumable/reconnectable
    /// close emits one bounded action, never a loop.
    pub fn onVoiceClose(self: *Controller, guild_id: protocol.Snowflake, code: u16) Actions {
        var actions = Actions{};
        if (self.shutdown_done) return actions;
        const slot = self.slotFor(guild_id) orelse return actions;
        if (slot.phase == .pending) return actions;

        const decision = slot.recovery.onClose(code);
        self.stopWork(slot);

        switch (decision) {
            .stop => return self.stopSlot(slot, .fatal_close, code),
            .resume_session => |delay| {
                slot.pending_mode = .resume_session;
                slot.pending_reason = .voice_recovery;
                slot.pending_delay = delay;
            },
            .reconnect => |delay| {
                slot.pending_mode = .identify;
                slot.pending_reason = .voice_recovery;
                slot.pending_delay = delay;
            },
        }

        if (slot.has_server) {
            self.emitJoin(slot, &actions);
        } else {
            slot.phase = .recovering;
        }
        return actions;
    }

    /// Applies the main-Gateway recovery decision. A resumable gateway leaves
    /// the independent voice socket running; re-identify/stop/fatal/exhausted
    /// stops every voice session instead of reconnecting forever.
    pub fn onGatewayReconnect(self: *Controller, decision: main_gateway.Decision) Actions {
        var actions = Actions{};
        if (self.shutdown_done) return actions;

        switch (decision) {
            .resume_session => {},
            .reidentify, .stop, .fatal, .exhausted => {
                for (&self.slots) |*slot| {
                    if (slot.phase == .unused) continue;
                    self.stopWork(slot);
                    actions.add(.{ .stop = .{
                        .guild_id = slot.guild_id,
                        .channel_id = slot.channel_id,
                        .reason = .gateway_stopped,
                    } });
                    self.clearSlot(slot);
                }
            },
        }
        return actions;
    }

    /// Application-requested leave. The caller still sends the main-Gateway
    /// voice-state update; the controller releases owned work immediately.
    pub fn leave(self: *Controller, guild_id: protocol.Snowflake) Actions {
        const empty = Actions{};
        if (self.shutdown_done) return empty;
        const slot = self.slotFor(guild_id) orelse return empty;
        return self.stopSlot(slot, .left, null);
    }

    /// Confirms that the application established the transport. Clears the
    /// resume/reconnect budgets for the session.
    pub fn markEstablished(self: *Controller, guild_id: protocol.Snowflake) Error!void {
        const slot = self.slotFor(guild_id) orelse return error.UnknownSession;
        if (slot.phase == .active) return;
        if (slot.phase != .joining and slot.phase != .recovering) return error.InvalidState;
        slot.phase = .active;
        slot.recovery.onSessionUp();
    }

    /// Registers application-owned work (for example a voice I/O loop) with a
    /// session. The controller will stop and join it on leave/move/close/
    /// shutdown. It does not create threads.
    pub fn attachWork(self: *Controller, guild_id: protocol.Snowflake, work: Work) Error!void {
        const slot = self.slotFor(guild_id) orelse return error.UnknownSession;
        if (slot.work != null) return error.WorkAlreadyAttached;
        slot.work = work;
    }

    /// Releases every session and joins all attached work. Idempotent: the
    /// second call returns no actions and does not join work twice.
    pub fn shutdown(self: *Controller) Actions {
        var actions = Actions{};
        if (self.shutdown_done) return actions;
        self.shutdown_done = true;

        for (&self.slots) |*slot| {
            if (slot.phase == .unused) continue;
            self.stopWork(slot);
            actions.add(.{ .stop = .{
                .guild_id = slot.guild_id,
                .channel_id = slot.channel_id,
                .reason = .shutdown,
            } });
            self.clearSlot(slot);
        }
        return actions;
    }

    /// Alias for shutdown; no allocation is owned, so this is only lifecycle.
    pub fn deinit(self: *Controller) void {
        _ = self.shutdown();
    }

    pub fn sessionCount(self: *const Controller) usize {
        var count: usize = 0;
        for (&self.slots) |*slot| {
            if (slot.phase != .unused) count += 1;
        }
        return count;
    }

    pub fn phaseFor(self: *Controller, guild_id: protocol.Snowflake) ?Phase {
        const slot = self.slotFor(guild_id) orelse return null;
        return slot.phase;
    }

    pub fn channelFor(self: *Controller, guild_id: protocol.Snowflake) ?protocol.Snowflake {
        const slot = self.slotFor(guild_id) orelse return null;
        return slot.channel_id;
    }

    fn slotFor(self: *Controller, guild_id: protocol.Snowflake) ?*Slot {
        for (&self.slots) |*slot| {
            if (slot.phase != .unused and sameId(slot.guild_id, guild_id)) return slot;
        }
        return null;
    }

    fn ensureSlot(self: *Controller, guild_id: protocol.Snowflake) Error!*Slot {
        if (self.slotFor(guild_id)) |slot| return slot;
        for (&self.slots) |*slot| {
            if (slot.phase == .unused) {
                slot.* = Slot.begin(guild_id);
                return slot;
            }
        }
        return error.TooManySessions;
    }

    fn validateState(self: *Controller, slot: *const Slot, update: voice_gateway.StateUpdate) Error!void {
        var correlator = voice_gateway.Correlator.init(slot.guild_id, self.user_id);
        if (slot.has_server) {
            _ = try correlator.onServer(.{
                .guild_id = slot.guild_id,
                .token = slot.token(),
                .endpoint = slot.endpoint(),
            });
        }
        _ = try correlator.onState(update);
    }

    fn emitJoin(self: *Controller, slot: *Slot, actions: *Actions) void {
        const channel_id = slot.channel_id orelse return;
        slot.phase = .joining;
        actions.add(.{ .join = .{
            .guild_id = slot.guild_id,
            .channel_id = channel_id,
            .user_id = self.user_id,
            .session_id = slot.session(),
            .token = slot.token(),
            .endpoint = slot.endpoint(),
            .mode = slot.pending_mode,
            .reason = slot.pending_reason,
            .delay_ms = slot.pending_delay,
        } });
    }

    fn stopSlot(self: *Controller, slot: *Slot, reason: StopReason, code: ?u16) Actions {
        var actions = Actions{};
        self.stopWork(slot);
        actions.add(.{ .stop = .{
            .guild_id = slot.guild_id,
            .channel_id = slot.channel_id,
            .close_code = code,
            .reason = reason,
        } });
        self.clearSlot(slot);
        return actions;
    }

    fn stopWork(self: *Controller, slot: *Slot) void {
        _ = self;
        if (slot.work) |work| {
            slot.work = null;
            work.stopAndJoin();
        }
    }

    fn clearSlot(self: *Controller, slot: *Slot) void {
        _ = self;
        slot.release();
    }
};

fn sameId(a: protocol.Snowflake, b: protocol.Snowflake) bool {
    return a.toU64() == b.toU64();
}

test "state and server correlate in either order" {
    const guild = try protocol.Snowflake.parse("10");
    const user = try protocol.Snowflake.parse("20");
    const channel = try protocol.Snowflake.parse("30");

    var state_first = Controller.init(user);
    var actions = try state_first.onState(.{
        .guild_id = guild,
        .channel_id = channel,
        .session_id = "session",
        .user_id = user,
    });
    try std.testing.expect(actions.isEmpty());
    actions = try state_first.onServer(.{
        .guild_id = guild,
        .token = "token",
        .endpoint = "voice.example",
    });
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    const join = actions.slice()[0].join;
    try std.testing.expectEqualStrings("session", join.session_id);
    try std.testing.expectEqualStrings("voice.example", join.endpoint);
    try std.testing.expectEqual(JoinMode.identify, join.mode);

    var server_first = Controller.init(user);
    actions = try server_first.onServer(.{
        .guild_id = guild,
        .token = "token",
        .endpoint = "voice.example",
    });
    try std.testing.expect(actions.isEmpty());
    actions = try server_first.onState(.{
        .guild_id = guild,
        .channel_id = channel,
        .session_id = "session",
        .user_id = user,
    });
    try std.testing.expectEqual(@as(usize, 1), actions.len);
    try std.testing.expectEqual(Phase.joining, server_first.phaseFor(guild).?);
}

test "duplicate updates do not create a second join" {
    const guild = try protocol.Snowflake.parse("11");
    const user = try protocol.Snowflake.parse("21");
    const channel = try protocol.Snowflake.parse("31");

    var controller = Controller.init(user);
    _ = try controller.onState(.{
        .guild_id = guild,
        .channel_id = channel,
        .session_id = "s",
        .user_id = user,
    });
    _ = try controller.onServer(.{ .guild_id = guild, .token = "t", .endpoint = "e" });
    try std.testing.expectEqual(@as(usize, 1), controller.sessionCount());
    try controller.markEstablished(guild);

    try std.testing.expect((try controller.onServer(.{
        .guild_id = guild,
        .token = "t",
        .endpoint = "e",
    })).isEmpty());
    try std.testing.expect((try controller.onState(.{
        .guild_id = guild,
        .channel_id = channel,
        .session_id = "s",
        .user_id = user,
    })).isEmpty());
    try std.testing.expectEqual(@as(usize, 1), controller.sessionCount());
}
