//! Thin client facade.
//!
//! One `Client` owns one REST client and, optionally, one Gateway session. It
//! composes the existing packages and does not reimplement protocol logic. A
//! REST-only client never initializes WebSocket code. Multi-shard applications
//! create one facade per shard and keep the same callbacks; hybrid process
//! management remains a separate package.
//!
//! Ownership: every option slice and token is borrowed for the client lifetime.
//! `deinit` stops the heartbeat thread, joins it, releases the session, closes
//! the REST client and drops listeners. Listener callbacks borrow decoded event
//! data only for the call.

const std = @import("std");
const protocol = @import("protocol");
const rest = @import("rest");
const gateway = @import("gateway");
const sharding = @import("sharding");
const voice_mod = @import("voice.zig");

pub const max_listeners = 16;
pub const default_max_event_bytes: usize = 1024 * 1024;

pub const Error = error{
    MultipleShardsUnsupported,
    RestOnly,
    TooManyListeners,
    VoiceRequiresGateway,
} || sharding.assignment.Error;

pub const Callback = *const fn (context: *anyopaque, event: gateway.events.Event) anyerror!void;

pub const Listener = struct {
    id: ListenerId = 0,
    active: bool = false,
    once: bool = false,
    context: *anyopaque = undefined,
    callback: Callback = undefined,
};

pub const ListenerId = u64;

pub const GatewayOptions = struct {
    /// Borrowed for the lifetime of the client.
    url: []const u8,
    identify: gateway.Identify,
    compression: gateway.Compression = .none,
    max_payload_bytes: usize = 16 * 1024 * 1024,
    handshake_timeout_ms: u32 = 10_000,
    initial_jitter: ?f64 = null,
    start_heartbeat: bool = true,
};

pub const Options = struct {
    rest: rest.client.Options = .{},
    /// Null keeps the client REST-only; no WebSocket initialization occurs.
    gateway: ?GatewayOptions = null,
    /// Null leaves the bounded voice controller disabled. Setting this also
    /// requires a Gateway session; no voice transport is opened by the facade.
    voice: ?voice_mod.Options = null,
    shard_id: u16 = 0,
    shard_total: u16 = 1,
    max_event_bytes: usize = default_max_event_bytes,
};

pub const PumpResult = enum {
    handled,
    ignored,
    closed,
    reconnect_required,
};

pub const Client = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    rest: rest.client.Client,
    gateway: ?*gateway.Session,
    voice_client: ?*voice_mod.Voice,
    shard: sharding.ShardId,
    shard_set: sharding.ShardSet,
    max_event_bytes: usize,
    listeners: [max_listeners]Listener = undefined,
    listener_count: usize = 0,
    next_listener_id: ListenerId = 1,
    ready: bool = false,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, options: Options) !Client {
        const shard = try sharding.ShardId.init(options.shard_id, options.shard_total);
        const shard_set = try sharding.ShardSet.subset(options.shard_total, &.{options.shard_id});

        var self = Client{
            .allocator = allocator,
            .io = io,
            .rest = try rest.client.Client.init(allocator, io, options.rest),
            .gateway = null,
            .voice_client = null,
            .shard = shard,
            .shard_set = shard_set,
            .max_event_bytes = options.max_event_bytes,
        };
        errdefer self.rest.deinit();

        for (&self.listeners) |*listener| listener.* = .{};

        // Own the Gateway session until the whole initialization succeeds.
        // A later voice allocation/subscribe failure must still join its
        // heartbeat thread and close the socket.
        var owned_gateway: ?*gateway.Session = null;
        errdefer if (owned_gateway) |session| {
            session.deinit();
            allocator.destroy(session);
        };

        if (options.gateway) |gateway_options| {
            const url = try gateway.Url.parse(gateway_options.url);
            const session = try allocator.create(gateway.Session);
            session.* = gateway.Session.connect(allocator, io, .{
                .transport = .{
                    .url = url,
                    .compression = gateway_options.compression,
                    .max_message_bytes = gateway_options.max_payload_bytes,
                    .handshake_timeout_ms = gateway_options.handshake_timeout_ms,
                },
                .initial_jitter = gateway_options.initial_jitter,
                .max_payload_bytes = gateway_options.max_payload_bytes,
            }) catch |err| {
                allocator.destroy(session);
                return err;
            };
            owned_gateway = session;

            var identify = gateway_options.identify;
            identify.shard = .{ shard.id, shard.total };
            try session.sendIdentify(identify);
            if (gateway_options.start_heartbeat) try session.startHeartbeat();
            self.gateway = session;
        }

        if (options.voice) |voice_options| {
            if (self.gateway == null) return error.VoiceRequiresGateway;
            const client_voice = try allocator.create(voice_mod.Voice);
            client_voice.* = voice_mod.Voice.init(voice_options);
            errdefer allocator.destroy(client_voice);
            try self.subscribe(client_voice, voice_mod.Voice.onEvent);
            self.voice_client = client_voice;
        }

        return self;
    }

    pub fn deinit(self: *Client) void {
        if (self.voice_client) |client_voice| {
            client_voice.deinit();
            self.allocator.destroy(client_voice);
            self.voice_client = null;
        }
        if (self.gateway) |session| {
            session.deinit();
            self.allocator.destroy(session);
            self.gateway = null;
        }
        self.rest.deinit();
        self.listener_count = 0;
        self.* = undefined;
    }

    pub fn isRestOnly(self: *const Client) bool {
        return self.gateway == null;
    }

    /// True when a Gateway session is owned. Connection is not readiness.
    pub fn isConnected(self: *const Client) bool {
        return self.gateway != null;
    }

    /// True after READY/RESUMED and false after a close or reconnect decision.
    pub fn isReady(self: *const Client) bool {
        return self.ready;
    }

    /// Null unless `Options.voice` was set. The facade does not open a voice
    /// transport; callers execute the controller's join/leave actions.
    pub fn voice(self: *Client) ?*voice_mod.Voice {
        return self.voice_client;
    }

    /// Forward the main-Gateway recovery decision to the optional voice
    /// controller. A no-op when voice is disabled.
    pub fn notifyGatewayReconnect(self: *Client, decision: gateway.Decision) !void {
        if (self.voice_client) |client_voice| try client_voice.onGatewayReconnect(decision);
    }

    pub fn shardId(self: *const Client) sharding.ShardId {
        return self.shard;
    }

    pub fn ownsGuild(self: *const Client, guild_id: protocol.Snowflake) bool {
        return self.shard_set.routeOwned(guild_id) != null;
    }

    pub fn subscribe(self: *Client, context: *anyopaque, callback: Callback) Error!void {
        _ = try self.on(context, callback);
    }

    /// Registers a listener for every dispatch. The returned handle can be
    /// removed with `off`; removal is safe during a callback.
    pub fn on(self: *Client, context: *anyopaque, callback: Callback) Error!ListenerId {
        return self.addListener(context, callback, false);
    }

    /// Registers a listener that removes itself before its first invocation.
    pub fn once(self: *Client, context: *anyopaque, callback: Callback) Error!ListenerId {
        return self.addListener(context, callback, true);
    }

    fn addListener(self: *Client, context: *anyopaque, callback: Callback, is_once: bool) Error!ListenerId {
        if (self.listener_count == max_listeners) return error.TooManyListeners;
        for (&self.listeners) |*listener| {
            if (listener.active) continue;
            const id = self.next_listener_id;
            self.next_listener_id +%= 1;
            if (self.next_listener_id == 0) self.next_listener_id = 1;
            listener.* = .{
                .id = id,
                .active = true,
                .once = is_once,
                .context = context,
                .callback = callback,
            };
            self.listener_count += 1;
            return id;
        }
        return error.TooManyListeners;
    }

    /// Removes a listener by handle. Returns false for an unknown or removed id.
    pub fn off(self: *Client, id: ListenerId) bool {
        for (&self.listeners) |*listener| {
            if (!listener.active or listener.id != id) continue;
            listener.active = false;
            self.listener_count -= 1;
            return true;
        }
        return false;
    }

    /// Decodes one dispatch and calls listeners in registration order. An empty
    /// registry is a safe no-op. Unknown events are delivered as `.raw`.
    /// Listeners added during a callback run on the next dispatch; listeners
    /// removed during a callback are skipped.
    pub fn dispatch(self: *Client, allocator: std.mem.Allocator, event: gateway.dispatch.Event) !usize {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const decoded = try gateway.events.decode(
            arena.allocator(),
            event.name,
            event.sequence,
            event.payload,
            self.max_event_bytes,
        );
        if (std.mem.eql(u8, event.name, "READY") or std.mem.eql(u8, event.name, "RESUMED")) {
            self.ready = true;
        }

        var snapshot: [max_listeners]ListenerId = undefined;
        var snapshot_len: usize = 0;
        for (self.listeners) |listener| {
            if (!listener.active) continue;
            snapshot[snapshot_len] = listener.id;
            snapshot_len += 1;
        }

        var called: usize = 0;
        for (snapshot[0..snapshot_len]) |id| {
            const listener = self.findActive(id) orelse continue;
            if (listener.once) {
                listener.active = false;
                self.listener_count -= 1;
            }
            const context = listener.context;
            const callback = listener.callback;
            try callback(context, decoded);
            called += 1;
        }
        return called;
    }

    fn findActive(self: *Client, id: ListenerId) ?*Listener {
        for (&self.listeners) |*listener| {
            if (listener.active and listener.id == id) return listener;
        }
        return null;
    }

    /// Reads one Gateway frame. The caller owns the I/O thread; no handler blocks
    /// the acknowledgement because Gateway has no HTTP acknowledgement.
    pub fn pump(self: *Client, allocator: std.mem.Allocator) !PumpResult {
        const session = self.gateway orelse return error.RestOnly;
        const detailed = try session.nextDetailed();
        switch (detailed.message.kind) {
            .close => {
                self.ready = false;
                if (session.lastDecision()) |decision| try self.notifyGatewayReconnect(decision);
                return .closed;
            },
            .binary => return .ignored,
            .text => {
                const parsed = detailed.parsed orelse return .ignored;
                switch (parsed.kind) {
                    .dispatch => {
                        _ = try self.dispatch(allocator, .{
                            .name = parsed.name(),
                            .sequence = parsed.sequence,
                            .payload = detailed.message.data,
                        });
                        return .handled;
                    },
                    .reconnect, .invalid_session => {
                        self.ready = false;
                        if (session.lastDecision()) |decision| try self.notifyGatewayReconnect(decision);
                        return .reconnect_required;
                    },
                    else => return .ignored,
                }
            },
        }
    }
};

const TestListener = struct {
    calls: usize = 0,
    raw: bool = false,
    name: []const u8 = "",
};

fn testCallback(context: *anyopaque, event: gateway.events.Event) anyerror!void {
    const state: *TestListener = @ptrCast(@alignCast(context));
    state.calls += 1;
    switch (event) {
        .raw => |raw| {
            state.raw = true;
            state.name = raw.name;
        },
        else => {},
    }
}

test "REST-only init never initializes a session" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();
    try std.testing.expect(client.isRestOnly());
    try std.testing.expectEqual(@as(u16, 0), client.shardId().id);
    try std.testing.expectEqual(@as(u16, 1), client.shardId().total);
    try std.testing.expectError(error.RestOnly, client.pump(std.testing.allocator));
}

test "unknown events dispatch as raw and an empty registry is safe" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    const raw_event = gateway.dispatch.Event{
        .name = "FUTURE_EVENT",
        .sequence = 7,
        .payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":7,\"d\":{}}",
    };
    try std.testing.expectEqual(@as(usize, 0), try client.dispatch(std.testing.allocator, raw_event));

    var state = TestListener{};
    try client.subscribe(&state, testCallback);
    try std.testing.expectEqual(@as(usize, 1), try client.dispatch(std.testing.allocator, raw_event));
    try std.testing.expect(state.raw);
    try std.testing.expectEqualStrings("FUTURE_EVENT", state.name);
}

test "listener bound and shard validation" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var marker: u8 = 0;
    var index: usize = 0;
    while (index < max_listeners) : (index += 1) {
        try client.subscribe(&marker, testCallback);
    }
    try std.testing.expectError(error.TooManyListeners, client.subscribe(&marker, testCallback));

    try std.testing.expectError(
        error.InvalidTotal,
        Client.init(std.testing.allocator, std.testing.io, .{ .shard_total = 0 }),
    );
    try std.testing.expectError(
        error.OutOfRangeShard,
        Client.init(std.testing.allocator, std.testing.io, .{ .shard_id = 2, .shard_total = 2 }),
    );
}

test "guild ownership uses the documented shard formula" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{
        .shard_id = 1,
        .shard_total = 2,
    });
    defer client.deinit();

    const guild = try protocol.Snowflake.parse("41771983423143937");
    const expected = (41771983423143937 >> 22) % 2;
    try std.testing.expectEqual(expected == 1, client.ownsGuild(guild));
}

const RemoveDuringDispatch = struct {
    client: *Client,
    target: ListenerId,
    calls: usize = 0,

    fn callback(context: *anyopaque, _: gateway.events.Event) anyerror!void {
        const self: *RemoveDuringDispatch = @ptrCast(@alignCast(context));
        self.calls += 1;
        _ = self.client.off(self.target);
    }
};

const AddDuringDispatch = struct {
    client: *Client,
    context: *anyopaque,
    callback: Callback,
    added: bool = false,
    calls: usize = 0,

    fn run(context: *anyopaque, _: gateway.events.Event) anyerror!void {
        const self: *AddDuringDispatch = @ptrCast(@alignCast(context));
        self.calls += 1;
        if (!self.added) {
            self.added = true;
            _ = try self.client.on(self.context, self.callback);
        }
    }
};

test "on, once and off have deterministic lifecycle" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var a = TestListener{};
    var b = TestListener{};
    const id_a = try client.on(&a, testCallback);
    const id_b = try client.once(&b, testCallback);

    const event = gateway.dispatch.Event{
        .name = "FUTURE_EVENT",
        .sequence = 1,
        .payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":1,\"d\":{}}",
    };
    try std.testing.expectEqual(@as(usize, 2), try client.dispatch(std.testing.allocator, event));
    try std.testing.expectEqual(@as(usize, 1), a.calls);
    try std.testing.expectEqual(@as(usize, 1), b.calls);

    try std.testing.expect(client.off(id_a));
    try std.testing.expect(!client.off(id_a));
    try std.testing.expect(!client.off(id_b));
    try std.testing.expectEqual(@as(usize, 0), try client.dispatch(std.testing.allocator, event));
}

test "listeners removed during dispatch are skipped" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var b = TestListener{};
    var c = TestListener{};
    var remover = RemoveDuringDispatch{ .client = &client, .target = 0 };
    _ = try client.on(&remover, RemoveDuringDispatch.callback);
    const id_b = try client.on(&b, testCallback);
    remover.target = id_b;
    _ = try client.on(&c, testCallback);

    const event = gateway.dispatch.Event{
        .name = "FUTURE_EVENT",
        .sequence = 2,
        .payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":2,\"d\":{}}",
    };
    try std.testing.expectEqual(@as(usize, 2), try client.dispatch(std.testing.allocator, event));
    try std.testing.expectEqual(@as(usize, 1), remover.calls);
    try std.testing.expectEqual(@as(usize, 0), b.calls);
    try std.testing.expectEqual(@as(usize, 1), c.calls);
}

test "listeners added during dispatch run on the next dispatch" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var added = TestListener{};
    var adder = AddDuringDispatch{
        .client = &client,
        .context = &added,
        .callback = testCallback,
    };
    _ = try client.on(&adder, AddDuringDispatch.run);

    const event = gateway.dispatch.Event{
        .name = "FUTURE_EVENT",
        .sequence = 3,
        .payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":3,\"d\":{}}",
    };
    try std.testing.expectEqual(@as(usize, 1), try client.dispatch(std.testing.allocator, event));
    try std.testing.expectEqual(@as(usize, 1), adder.calls);
    try std.testing.expectEqual(@as(usize, 0), added.calls);

    try std.testing.expectEqual(@as(usize, 2), try client.dispatch(std.testing.allocator, event));
    try std.testing.expectEqual(@as(usize, 2), adder.calls);
    try std.testing.expectEqual(@as(usize, 1), added.calls);
}

test "listener capacity is bounded and reclaimed" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var states: [max_listeners]TestListener = undefined;
    for (&states) |*state| state.* = .{};
    var ids: [max_listeners]ListenerId = undefined;
    for (&states, 0..) |*state, index| ids[index] = try client.on(state, testCallback);
    try std.testing.expectError(error.TooManyListeners, client.on(&states[0], testCallback));
    try std.testing.expect(client.off(ids[3]));
    _ = try client.on(&states[3], testCallback);
}

test "ready follows READY and RESUMED dispatches" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    try std.testing.expect(!client.isConnected());
    try std.testing.expect(!client.isReady());

    const ready_event = gateway.dispatch.Event{
        .name = "READY",
        .sequence = 1,
        .payload = "{\"op\":0,\"t\":\"READY\",\"s\":1,\"d\":{\"session_id\":\"s\",\"resume_gateway_url\":\"wss://r\"}}",
    };
    _ = try client.dispatch(std.testing.allocator, ready_event);
    try std.testing.expect(client.isReady());

    const resumed_event = gateway.dispatch.Event{
        .name = "RESUMED",
        .sequence = 2,
        .payload = "{\"op\":0,\"t\":\"RESUMED\",\"s\":2,\"d\":{}}",
    };
    _ = try client.dispatch(std.testing.allocator, resumed_event);
    try std.testing.expect(client.isReady());
}
