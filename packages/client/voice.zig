//! Client-facade voice adapter.
//!
//! This is the explicit seam between typed main-Gateway events and the bounded
//! `voice.controller.Controller`. It is only constructed when
//! `Client.Options.voice` is set; the default client owns no voice object and
//! links no voice transport.
//!
//! The adapter forwards validated `VOICE_STATE_UPDATE` and
//! `VOICE_SERVER_UPDATE` payloads and calls the application handler for each
//! controller action. Actions borrow controller buffers, so the handler must
//! copy anything it keeps and must not re-enter the controller.
//!
//! No transport is opened here. A join action is a request for the application
//! to start its own voice transport and attach its work with
//! `controller.attachWork`; it is not a claim that a live session exists.

const std = @import("std");
const protocol = @import("protocol");
const gateway = @import("gateway");
const voice = @import("voice");

pub const Controller = voice.controller.Controller;
pub const Action = voice.controller.Action;
pub const Actions = voice.controller.Actions;

pub const Handler = struct {
    context: *anyopaque,
    callback: *const fn (context: *anyopaque, action: Action) anyerror!void,
};

pub const Options = struct {
    /// The bot's own user id. Only that user's voice states are correlated.
    user_id: protocol.Snowflake,
    /// Required: an enabled voice client must know what to do with actions.
    handler: Handler,
};

pub const Voice = struct {
    controller: Controller,
    user_id: protocol.Snowflake,
    handler: Handler,

    pub fn init(options: Options) Voice {
        return .{
            .controller = Controller.init(options.user_id),
            .user_id = options.user_id,
            .handler = options.handler,
        };
    }

    pub fn deinit(self: *Voice) void {
        self.controller.deinit();
    }

    pub fn shutdown(self: *Voice) Actions {
        return self.controller.shutdown();
    }

    /// Gateway dispatch callback. Unknown and other-user events are ignored.
    /// Errors from correlation or the application handler are propagated so a
    /// caller sees a failed voice action instead of silent loss.
    pub fn onEvent(context: *anyopaque, event: gateway.events.Event) anyerror!void {
        const self: *Voice = @ptrCast(@alignCast(context));
        var actions = Actions{};

        switch (event) {
            .voice_state_update => |state| {
                const guild_id = state.guild_id orelse return; // DM call
                if (state.user_id.toU64() != self.user_id.toU64()) return;
                actions = try self.controller.onState(.{
                    .guild_id = guild_id,
                    .channel_id = state.channel_id,
                    .session_id = state.session_id,
                    .user_id = state.user_id,
                });
            },
            .voice_server_update => |update| {
                if (update.endpoint) |endpoint| {
                    actions = try self.controller.onServer(.{
                        .guild_id = update.guild_id,
                        .token = update.token,
                        .endpoint = endpoint,
                    });
                } else {
                    actions = self.controller.onServerUnavailable(update.guild_id);
                }
            },
            else => return,
        }

        try self.notify(actions);
    }

    /// Application-requested leave. The caller remains responsible for sending
    /// the main-Gateway voice-state update that actually disconnects the bot.
    pub fn leave(self: *Voice, guild_id: protocol.Snowflake) !void {
        try self.notify(self.controller.leave(guild_id));
    }

    /// Forward the main-Gateway recovery decision so voice can stop when the
    /// gateway re-identifies or fails closed. `Client.pump` already forwards the
    /// decision; custom reconnection loops can call this directly.
    pub fn onGatewayReconnect(self: *Voice, decision: gateway.Decision) !void {
        try self.notify(self.controller.onGatewayReconnect(decision));
    }

    /// Confirms that the application established the transport started by a
    /// join action. This clears the bounded recovery budgets.
    pub fn markEstablished(self: *Voice, guild_id: protocol.Snowflake) !void {
        try self.controller.markEstablished(guild_id);
    }

    /// Attaches application work (for example a voice I/O loop) to a session.
    pub fn attachWork(self: *Voice, guild_id: protocol.Snowflake, work: voice.controller.Work) !void {
        try self.controller.attachWork(guild_id, work);
    }

    fn notify(self: *Voice, actions: Actions) !void {
        for (actions.slice()) |action| {
            try self.handler.callback(self.handler.context, action);
        }
    }
};
