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
const managers_mod = @import("managers.zig");
const cache_mod = @import("cache.zig");

const Snowflake = protocol.Snowflake;

pub const max_listeners = 16;
pub const default_max_event_bytes: usize = 1024 * 1024;

pub const Error = error{
    MultipleShardsUnsupported,
    RestOnly,
    TooManyListeners,
    VoiceRequiresGateway,
} || sharding.assignment.Error;

pub const Callback = *const fn (context: *anyopaque, event: gateway.events.Event) anyerror!void;

pub const HandlerErrorSink = struct {
    context: *anyopaque,
    callback: *const fn (context: *anyopaque, err: anyerror) void,
};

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
    /// Shared, caller-owned Identify coordination; called before every Identify,
    /// including initialization. A denial fails closed. Resume does not call it.
    identify_gate: ?IdentifyGate = null,
};

pub const IdentifyGate = struct {
    context: *anyopaque,
    acquire: *const fn (context: *anyopaque, shard: sharding.ShardId) anyerror!void,
};

pub const ManagedReconnectOptions = struct {
    base_ms: u64 = 1000,
    max_ms: u64 = 60_000,
    max_attempts: u32 = 8,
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
    /// Fixed capacity of the optional owned dispatch queue.
    dispatch_capacity: usize = 256,
    /// Receives handler errors from the owned worker. Synchronous `pump`
    /// still returns the error to its caller.
    handler_error: ?HandlerErrorSink = null,
    /// Resource cache capacities and TTL. `cache_enabled = false` is the
    /// explicit cache-off recipe.
    managers: managers_mod.Options = .{},
};

/// Beginner configuration: one bot token, intents and the default Gateway URL.
pub const Config = struct {
    token: []const u8,
    intents: u64,
    gateway_url: []const u8 = "wss://gateway.discord.gg/?v=10&encoding=json",
    compression: gateway.Compression = .none,
    allow_privileged: bool = false,
    max_event_bytes: usize = default_max_event_bytes,
};

pub const PumpResult = enum {
    handled,
    ignored,
    closed,
    reconnect_required,
    overloaded,
};

pub const FetchOptions = struct {
    /// Write the authoritative result into the owned cache.
    cache: bool = true,
    /// Ignore a cached entry and fetch from REST.
    force: bool = false,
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
    listener_mutex: std.Io.Mutex = .init,
    ready: std.atomic.Value(bool) = .init(false),
    resources: managers_mod.Managers,
    dispatch_queue: gateway.dispatch.Queue,
    queue_mutex: std.Io.Mutex = .init,
    queue_condition: std.Io.Condition = .init,
    worker: ?std.Thread = null,
    worker_stop: std.atomic.Value(bool) = .init(false),
    stop_requested: std.atomic.Value(bool) = .init(false),
    handler_error: ?HandlerErrorSink = null,
    gateway_options: ?GatewayOptions = null,
    resume_url_buffer: [gateway.recovery.max_resume_url]u8 = undefined,
    identify_not_before_ms: u64 = 0,
    invalid_session_delay_ms: u64 = 0,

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
            .dispatch_queue = undefined,
            .resources = undefined,
            .handler_error = options.handler_error,
            .gateway_options = options.gateway,
        };
        errdefer self.rest.deinit();

        self.dispatch_queue = try gateway.dispatch.Queue.init(allocator, .{
            .capacity = options.dispatch_capacity,
            .max_event_bytes = options.max_event_bytes,
        });
        errdefer self.dispatch_queue.deinit();

        self.resources = try managers_mod.Managers.init(allocator, options.managers);
        errdefer self.resources.deinit();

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
            if (gateway_options.identify_gate) |gate| try gate.acquire(gate.context, shard);
            if (!session.recovery.identify.tryConsume(self.nowMs())) return error.IdentifyBudgetExhausted;
            self.identify_not_before_ms = self.nowMs() +| 5000;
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

    /// Beginner entrypoint. The token and intents are used for both REST and
    /// Gateway Identify; the token is borrowed for the client lifetime.
    pub fn initFromConfig(
        allocator: std.mem.Allocator,
        io: std.Io,
        config: Config,
    ) !Client {
        return Client.init(allocator, io, .{
            .rest = .{ .auth = .{ .bot = config.token } },
            .gateway = .{
                .url = config.gateway_url,
                .identify = .{
                    .token = config.token,
                    .intents = config.intents,
                    .allow_privileged = config.allow_privileged,
                },
                .compression = config.compression,
                .start_heartbeat = true,
            },
            .max_event_bytes = config.max_event_bytes,
        });
    }

    pub fn deinit(self: *Client) void {
        self.stopDispatch();
        self.resources.deinit();
        self.dispatch_queue.deinit();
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
        return self.ready.load(.acquire);
    }

    /// Number of heartbeats actually sent by the owned Gateway session.
    pub fn heartbeatCount(self: *Client) !u64 {
        const session = self.gateway orelse return 0;
        return session.heartbeatCount();
    }

    /// Null unless `Options.voice` was set. The facade does not open a voice
    /// transport; callers execute the controller's join/leave actions.
    pub fn voice(self: *Client) ?*voice_mod.Voice {
        return self.voice_client;
    }

    /// Owned bounded resource cache fed by typed Gateway events.
    pub fn managers(self: *Client) *managers_mod.Managers {
        return &self.resources;
    }

    /// Effective permissions for a cached member in a cached channel. The
    /// gateway must have populated the member, guild, role and channel rows;
    /// a partial role list returns `error.IncompleteMember`.
    pub fn effectivePermissions(
        self: *Client,
        guild_id: Snowflake,
        channel_id: Snowflake,
        user_id: Snowflake,
    ) !protocol.permissions.Permissions {
        return self.resources.effectivePermissions(guild_id, channel_id, user_id, self.nowMs());
    }

    fn nowMs(self: *Client) u64 {
        const ns = std.Io.Timestamp.now(self.io, .real).nanoseconds;
        if (ns <= 0) return 0;
        return @intCast(@divTrunc(ns, std.time.ns_per_ms));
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
        self.listener_mutex.lockUncancelable(self.io);
        defer self.listener_mutex.unlock(self.io);
        return self.addListener(context, callback, false);
    }

    /// Registers a listener that removes itself before its first invocation.
    pub fn once(self: *Client, context: *anyopaque, callback: Callback) Error!ListenerId {
        self.listener_mutex.lockUncancelable(self.io);
        defer self.listener_mutex.unlock(self.io);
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
        self.listener_mutex.lockUncancelable(self.io);
        defer self.listener_mutex.unlock(self.io);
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
            self.ready.store(true, .release);
        }

        self.resources.applyGatewayEvent(decoded, self.nowMs()) catch |err| {
            if (self.handler_error) |sink| sink.callback(sink.context, err);
        };

        var snapshot: [max_listeners]ListenerId = undefined;
        var snapshot_len: usize = 0;
        self.listener_mutex.lockUncancelable(self.io);
        for (self.listeners) |listener| {
            if (!listener.active) continue;
            snapshot[snapshot_len] = listener.id;
            snapshot_len += 1;
        }
        self.listener_mutex.unlock(self.io);

        var called: usize = 0;
        for (snapshot[0..snapshot_len]) |id| {
            self.listener_mutex.lockUncancelable(self.io);
            const listener = self.findActiveLocked(id);
            if (listener == null) {
                self.listener_mutex.unlock(self.io);
                continue;
            }
            if (listener.?.once) {
                listener.?.active = false;
                self.listener_count -= 1;
            }
            const context = listener.?.context;
            const callback = listener.?.callback;
            self.listener_mutex.unlock(self.io);
            try callback(context, decoded);
            called += 1;
        }
        return called;
    }

    fn findActiveLocked(self: *Client, id: ListenerId) ?*Listener {
        for (&self.listeners) |*listener| {
            if (listener.active and listener.id == id) return listener;
        }
        return null;
    }

    /// Starts the optional owned dispatch worker. The client must not be moved
    /// after this call; `deinit` stops and joins the worker. Without this call,
    /// `pump` dispatches synchronously.
    pub fn startDispatch(self: *Client) !void {
        if (self.worker != null) return error.AlreadyRunning;
        self.worker_stop.store(false, .release);
        self.worker = try std.Thread.spawn(.{}, workerMain, .{self});
    }

    /// Stops accepting queued work, drains the current queue, and joins the
    /// worker. A handler already running is allowed to finish.
    pub fn stopDispatch(self: *Client) void {
        const worker = self.worker orelse return;
        self.queue_mutex.lockUncancelable(self.io);
        self.worker_stop.store(true, .release);
        self.queue_condition.broadcast(self.io);
        self.queue_mutex.unlock(self.io);
        worker.join();
        self.worker = null;
    }

    /// Queues a raw dispatch for the owned worker. Returns `error.QueueFull`
    /// when the fixed queue is full; the drop counter is incremented.
    pub fn enqueueEvent(self: *Client, name: []const u8, sequence: ?i64, payload: []const u8) !void {
        self.queue_mutex.lockUncancelable(self.io);
        defer self.queue_mutex.unlock(self.io);
        try self.dispatch_queue.tryPush(name, sequence, payload);
        self.queue_condition.signal(self.io);
    }

    /// Runs the simple facade: starts the owned dispatch worker and pumps until
    /// a close, a reconnect decision, or `stop`. The client must not be moved
    /// while this runs. Call `stop` from another thread between pumps to end it.
    pub fn run(self: *Client, allocator: std.mem.Allocator) !void {
        if (self.gateway == null) return error.RestOnly;
        if (self.worker == null) try self.startDispatch();
        self.stop_requested.store(false, .release);
        while (!self.stop_requested.load(.acquire)) {
            const result = self.pump(allocator) catch |err| switch (err) {
                error.Closed => break,
                else => return err,
            };
            switch (result) {
                .closed => break,
                .reconnect_required => return error.ReconnectRequired,
                else => {},
            }
        }
    }

    /// Owns recovery after the initial successful connection. Call from one I/O
    /// owner, never concurrently with run/pump/deinit. stop() cancels backoff;
    /// like run(), a blocked socket read must first return before stop is seen.
    pub fn runManaged(self: *Client, allocator: std.mem.Allocator, policy: ManagedReconnectOptions) !void {
        const options = self.gateway_options orelse return error.RestOnly;
        const initial = self.gateway orelse return error.RestOnly;
        if (self.shard.total > 1 and options.identify_gate == null) return error.IdentifyCoordinatorRequired;
        if (!options.start_heartbeat or policy.base_ms == 0 or policy.max_ms < policy.base_ms) return error.InvalidConfiguration;
        initial.recovery.backoff = gateway.recovery.Backoff.init(policy.base_ms, policy.max_ms, policy.max_attempts);
        if (self.worker == null) try self.startDispatch();
        defer self.stopDispatch();
        self.stop_requested.store(false, .release);
        while (!self.stop_requested.load(.acquire)) {
            const result = self.pump(allocator) catch |err| blk: {
                if (self.stop_requested.load(.acquire)) return;
                try self.io.checkCancel();
                const session = self.gateway orelse return err;
                // A heartbeat abort produces different read errors across OSes.
                if (!session.isZombie() and !session.driverFailed()) switch (err) {
                    error.Closed, error.ConnectionResetByPeer, error.Unexpected => {},
                    else => return err,
                };
                const decision = session.lastDecision() orelse session.onTransportLost();
                self.ready.store(false, .release);
                try self.notifyGatewayReconnect(decision);
                break :blk PumpResult.reconnect_required;
            };
            if (result == .overloaded) return error.DispatchOverloaded;
            if (result != .closed and result != .reconnect_required) continue;
            const session = self.gateway orelse return error.RestOnly;
            switch (session.lastDecision() orelse return error.MissingRecoveryDecision) {
                .stop => return,
                .fatal => return error.FatalGatewayClose,
                .exhausted => return error.RecoveryExhausted,
                .resume_session, .reidentify => |decision| try self.reconnectManaged(options, decision),
            }
        }
    }

    fn reconnectManaged(self: *Client, options: GatewayOptions, decision: gateway.Decision) !void {
        const previous = self.gateway orelse return error.RestOnly;
        var recovery = previous.recovery;
        defer recovery.state.clear();
        previous.deinit();
        self.allocator.destroy(previous);
        self.gateway = null;
        const initial_url = try gateway.Url.parse(options.url);
        const resume_url = recovery.state.url();
        @memcpy(self.resume_url_buffer[0..resume_url.len], resume_url);
        var url = if (decision == .resume_session) try gateway.Url.parse(self.resume_url_buffer[0..resume_url.len]) else initial_url;
        if (initial_url.tls and !url.tls) return error.InsecureResumeUrl;
        // Discord's Resume URL changes the host, not the configured API version.
        url.path = initial_url.path;
        while (true) {
            const backoff = recovery.backoff.next() orelse return error.RecoveryExhausted;
            var random_bytes: [8]u8 = undefined;
            self.io.random(&random_bytes);
            const jitter = std.mem.readInt(u64, &random_bytes, .little) % (backoff / 2 + 1);
            const delay = @max(@max(@min(recovery.backoff.max_ms, backoff +| jitter), self.invalid_session_delay_ms), if (decision == .reidentify) self.identify_not_before_ms -| self.nowMs() else 0);
            if (!try self.waitReconnect(delay)) return;
            const next = try self.allocator.create(gateway.Session);
            next.* = gateway.Session.connect(self.allocator, self.io, .{
                .transport = .{
                    .url = url,
                    .compression = options.compression,
                    .max_message_bytes = options.max_payload_bytes,
                    .handshake_timeout_ms = options.handshake_timeout_ms,
                },
                .initial_jitter = options.initial_jitter,
                .max_payload_bytes = options.max_payload_bytes,
            }) catch |err| {
                self.allocator.destroy(next);
                switch (err) {
                    error.ConnectionRefused, error.NetworkUnreachable, error.ConnectionResetByPeer, error.Closed, error.Timeout, error.ConnectionTimedOut, error.UnexpectedTimeout, error.HelloTimeout, error.ConnectionAborted, error.HostLacksNetworkAddresses => continue,
                    else => return err,
                }
            };
            errdefer {
                next.deinit();
                self.allocator.destroy(next);
            }
            next.recovery = recovery;
            next.heartbeat.setSequence(recovery.state.sequence);
            if (self.stop_requested.load(.acquire)) {
                next.deinit();
                self.allocator.destroy(next);
                return;
            }
            if (decision == .resume_session) {
                try next.sendResume(options.identify.token);
            } else {
                if (options.identify_gate) |gate| try gate.acquire(gate.context, self.shard);
                var identify = options.identify;
                identify.shard = .{ self.shard.id, self.shard.total };
                self.identify_not_before_ms = self.nowMs() +| 5000;
                try next.sendIdentify(identify);
            }
            try next.startHeartbeat();
            self.gateway = next;
            self.invalid_session_delay_ms = 0;
            return;
        }
    }

    fn waitReconnect(self: *Client, delay_ms: u64) !bool {
        var remaining = delay_ms;
        while (remaining > 0) {
            if (self.stop_requested.load(.acquire)) return false;
            const slice = @min(remaining, 50);
            try std.Io.sleep(self.io, .fromMilliseconds(@intCast(slice)), .awake);
            remaining -= slice;
        }
        return !self.stop_requested.load(.acquire);
    }

    /// Requests that a running loop stops before its next pump or backoff slice.
    pub fn stop(self: *Client) void {
        self.stop_requested.store(true, .release);
    }

    fn userFromWire(self: *Client, wire: protocol.models.users.UserResponse) !managers_mod.User {
        var value = managers_mod.User{ .id = wire.id, .bot = wire.bot };
        errdefer value.deinit(self.allocator);
        value.username = try self.allocator.dupe(u8, wire.username);
        if (wire.global_name) |name| value.global_name = try self.allocator.dupe(u8, name);
        return value;
    }

    /// Fetches a user over REST. A cached present user is returned unless
    /// `force` is set; an authoritative response promotes the cache. The
    /// returned value is owned by the caller and must be deinitialized.
    pub fn fetchUser(self: *Client, id: Snowflake, options: FetchOptions) !?managers_mod.User {
        if (options.cache and !options.force) {
            if (self.resources.user(id)) |cached| return try cached.clone(self.allocator);
        }

        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.users.getUser(&self.rest, &path_buffer, id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.users.UserResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedUser;

        var value = try self.userFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.users.put(id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Fetches the token owner (`/users/@me`) and caches it under its own id.
    pub fn fetchCurrentUser(self: *Client, options: FetchOptions) !managers_mod.User {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.users.getCurrent(&self.rest, &path_buffer);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.users.UserResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        var value = try self.userFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.users.put(value.id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Opens (or returns) the direct-message channel with a recipient.
    pub fn createDm(self: *Client, recipient_id: Snowflake, options: FetchOptions) !managers_mod.Channel {
        var path_buffer: [64]u8 = undefined;
        var id_buffer: [20]u8 = undefined;
        var writer = std.Io.Writer.fixed(&id_buffer);
        try writer.print("{{\"recipient_id\":\"{d}\"}}", .{recipient_id.toU64()});

        var response = try rest.endpoints.users.createDm(&self.rest, &path_buffer, writer.buffered());
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.events.channels.Channel,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        var value = try self.channelFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.channels.put(value.id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    fn messageFromWire(self: *Client, wire: protocol.models.messages.MessageResponse) !managers_mod.Message {
        var value = managers_mod.Message{
            .id = wire.id,
            .channel_id = wire.channel_id,
            .author_id = wire.author.id,
            .pinned = wire.pinned,
        };
        errdefer value.deinit(self.allocator);
        value.content = .{ .value = try self.allocator.dupe(u8, wire.content) };
        value.edited_timestamp = if (wire.edited_timestamp) |timestamp|
            .{ .value = try self.allocator.dupe(u8, timestamp) }
        else
            .null;
        return value;
    }

    /// Fetches a message over REST and caches the authoritative result.
    pub fn fetchMessage(
        self: *Client,
        channel_id: Snowflake,
        message_id: Snowflake,
        options: FetchOptions,
    ) !?managers_mod.Message {
        if (options.cache and !options.force) {
            if (self.resources.message(message_id)) |cached| return try cached.clone(self.allocator);
        }

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.messages.getMessage(&self.rest, &path_buffer, channel_id, message_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != message_id.toU64()) return error.MismatchedMessage;

        var value = try self.messageFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.messages.put(message_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Sends a JSON message body and caches the returned authoritative message.
    pub fn sendMessage(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
        options: FetchOptions,
    ) !managers_mod.Message {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.messages.createMessage(
            &self.rest,
            &path_buffer,
            channel_id,
            json_body,
            "application/json",
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        var value = try self.messageFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.messages.put(value.id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Edits a message and caches the updated authoritative response.
    pub fn editMessage(
        self: *Client,
        channel_id: Snowflake,
        message_id: Snowflake,
        json_body: []const u8,
        options: FetchOptions,
    ) !managers_mod.Message {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.messages.updateMessage(
            &self.rest,
            &path_buffer,
            channel_id,
            message_id,
            json_body,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != message_id.toU64()) return error.MismatchedMessage;
        var value = try self.messageFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.messages.put(message_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Deletes a message and tombstones a cached entry. A miss remains a miss.
    pub fn deleteMessage(self: *Client, channel_id: Snowflake, message_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.messages.deleteMessage(&self.rest, &path_buffer, channel_id, message_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        _ = self.resources.messages.mark(message_id.toU64(), .deleted);
    }

    fn channelFromWire(self: *Client, wire: protocol.events.channels.Channel) !managers_mod.Channel {
        return managers_mod.channelFromWire(wire, self.allocator);
    }

    /// Fetches a channel over REST and caches the authoritative result.
    pub fn fetchChannel(self: *Client, channel_id: Snowflake, options: FetchOptions) !?managers_mod.Channel {
        if (options.cache and !options.force) {
            if (self.resources.channelStatus(channel_id, self.nowMs()) == .present) {
                if (self.resources.channel(channel_id)) |cached| return try cached.clone(self.allocator);
            }
        }

        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.channels.getChannel(&self.rest, &path_buffer, channel_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.events.channels.Channel,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != channel_id.toU64()) return error.MismatchedChannel;

        var value = try self.channelFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.channels.put(channel_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Deletes a channel and tombstones a cached entry.
    pub fn deleteChannel(self: *Client, channel_id: Snowflake) !void {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.channels.deleteChannel(&self.rest, &path_buffer, channel_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        _ = self.resources.channels.mark(channel_id.toU64(), .deleted);
    }

    /// Grants a role and mirrors the change in the cached member when present.
    pub fn addMemberRole(self: *Client, guild_id: Snowflake, user_id: Snowflake, role_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.members.addMemberRole(
            &self.rest,
            &path_buffer,
            guild_id,
            user_id,
            role_id,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        try self.resources.addCachedRole(guild_id, user_id, role_id, self.nowMs());
    }

    /// Revokes a role and mirrors the change in the cached member when present.
    pub fn removeMemberRole(self: *Client, guild_id: Snowflake, user_id: Snowflake, role_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.members.deleteMemberRole(
            &self.rest,
            &path_buffer,
            guild_id,
            user_id,
            role_id,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        try self.resources.removeCachedRole(guild_id, user_id, role_id, self.nowMs());
    }

    /// Kicks a member and tombstones a cached row.
    pub fn kickMember(self: *Client, guild_id: Snowflake, user_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.members.deleteMember(&self.rest, &path_buffer, guild_id, user_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        _ = self.resources.members.mark(managers_mod.memberKeyFor(guild_id, user_id), .deleted);
    }

    /// Bans a member. `delete_message_seconds` is the documented window; the
    /// ban list is not cached by the facade.
    pub fn banMember(
        self: *Client,
        guild_id: Snowflake,
        user_id: Snowflake,
        delete_message_seconds: u64,
        reason: ?[]const u8,
    ) !void {
        var body_buffer: [96]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        try writer.print("{{\"delete_message_seconds\":{d}}}", .{delete_message_seconds});

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.bans.createBan(
            &self.rest,
            &path_buffer,
            guild_id,
            user_id,
            writer.buffered(),
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        _ = self.resources.members.mark(managers_mod.memberKeyFor(guild_id, user_id), .deleted);
    }

    /// Lifts a guild ban and clears any cached tombstone for the member.
    pub fn unbanMember(self: *Client, guild_id: Snowflake, user_id: Snowflake, reason: ?[]const u8) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.bans.deleteBan(&self.rest, &path_buffer, guild_id, user_id, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        _ = self.resources.members.remove(managers_mod.memberKeyFor(guild_id, user_id));
    }

    /// Applies a communication timeout, or clears it with null. `until` must be
    /// an ISO8601 timestamp; other characters are rejected before the request.
    pub fn timeoutMember(
        self: *Client,
        guild_id: Snowflake,
        user_id: Snowflake,
        until: ?[]const u8,
    ) !managers_mod.Member {
        var body_buffer: [128]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        if (until) |value| {
            for (value) |char| {
                if (!std.ascii.isDigit(char) and char != 'T' and char != 't' and
                    char != ':' and char != '.' and char != '-' and char != '+' and char != 'Z' and char != 'z')
                {
                    return error.InvalidTimestamp;
                }
            }
            try writer.print("{{\"communication_disabled_until\":\"{s}\"}}", .{value});
        } else {
            try writer.writeAll("{\"communication_disabled_until\":null}");
        }

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.members.updateMember(
            &self.rest,
            &path_buffer,
            guild_id,
            user_id,
            writer.buffered(),
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildMemberResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.user.id.toU64() != user_id.toU64()) return error.MismatchedMember;

        var value = managers_mod.Member{ .guild_id = guild_id, .user_id = user_id };
        errdefer value.deinit(self.allocator);
        if (parsed.value.nick) |nick| value.nick = .{ .value = try self.allocator.dupe(u8, nick) };
        if (parsed.value.roles.len != 0) value.roles = try self.allocator.dupe(Snowflake, parsed.value.roles);
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.storeMember(value, self.nowMs());
        return snapshot;
    }

    /// Edits guild settings and refreshes the cached guild row.
    pub fn editGuild(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.Guild {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.guilds.updateGuild(&self.rest, &path_buffer, guild_id, json_body, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != guild_id.toU64()) return error.MismatchedGuild;

        var value = managers_mod.Guild{ .id = parsed.value.id, .owner_id = parsed.value.owner_id };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, parsed.value.name);

        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.guilds.put(guild_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Leaves a guild and drops its dependent cached rows.
    pub fn leaveGuild(self: *Client, guild_id: Snowflake) !void {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.users.leaveGuild(&self.rest, &path_buffer, guild_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        self.resources.forgetGuild(guild_id);
    }

    /// Deletes a guild owned by the bot. Discord rejects this for any guild the
    /// bot does not own. On success the cached guild is tombstoned and its
    /// dependent rows are dropped. The request is not replayed after an
    /// ambiguous transport failure.
    pub fn deleteGuild(self: *Client, guild_id: Snowflake) !void {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.guilds.deleteGuild(&self.rest, &path_buffer, guild_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        self.resources.forgetGuild(guild_id);
    }

    /// Fetches a guild's vanity URL as an owned snapshot. A guild without a
    /// vanity URL (or one the bot cannot view) returns null.
    pub fn fetchGuildVanity(self: *Client, guild_id: Snowflake) !?managers_mod.Vanity {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.guilds.getVanity(&self.rest, &path_buffer, guild_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.VanityURLResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        return .{
            .code = try self.allocator.dupe(u8, parsed.value.code),
            .uses = parsed.value.uses,
        };
    }

    /// Fetches an invite by opaque code as an owned snapshot. A missing or
    /// expired invite returns null. This handles guild, group-DM and friend
    /// invite shapes because only documented optional fields are projected.
    pub fn fetchInvite(self: *Client, code: []const u8) !?managers_mod.Invite {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.invites.getInvite(&self.rest, &path_buffer, code, .{});
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.inviteFromBody(response.body, null);
    }

    /// Creates an invite for a channel from the caller's JSON body.
    pub fn createChannelInvite(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
    ) !managers_mod.Invite {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.invites.createInvite(
            &self.rest,
            &path_buffer,
            channel_id,
            json_body,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.inviteFromBody(response.body, channel_id);
    }

    /// Deletes an invite by code with an optional audit-log reason.
    pub fn deleteInvite(self: *Client, code: []const u8, reason: ?[]const u8) !void {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.invites.deleteInvite(&self.rest, &path_buffer, code, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    fn inviteFromBody(self: *Client, body: []const u8, expected_channel: ?Snowflake) !managers_mod.Invite {
        var parsed = try std.json.parseFromSlice(
            protocol.models.invites.InviteResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected_channel) |id| {
            if (parsed.value.channel.id.toU64() != id.toU64()) return error.MismatchedChannel;
        }
        return self.inviteFromWire(parsed.value);
    }

    fn inviteFromWire(
        self: *Client,
        wire: protocol.models.invites.InviteResponse,
    ) !managers_mod.Invite {
        var value = managers_mod.Invite{
            .code = try self.allocator.dupe(u8, wire.code),
            .channel_id = wire.channel.id,
            .guild_id = wire.guild_id,
            .uses = wire.uses,
            .max_uses = wire.max_uses,
            .max_age = wire.max_age,
            .temporary = wire.temporary,
        };
        errdefer value.deinit(self.allocator);
        if (wire.inviter) |inviter| value.inviter_id = inviter.id;
        if (wire.created_at) |created_at| value.created_at = try self.allocator.dupe(u8, created_at);
        if (wire.expires_at) |expires_at| value.expires_at = try self.allocator.dupe(u8, expires_at);
        return value;
    }

    /// Fetches a role over REST and caches the authoritative result.
    pub fn fetchRole(
        self: *Client,
        guild_id: Snowflake,
        role_id: Snowflake,
        options: FetchOptions,
    ) !?managers_mod.Role {
        if (options.cache and !options.force) {
            if (self.resources.role(role_id)) |cached| return try cached.clone(self.allocator);
        }

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.roles.getRole(&self.rest, &path_buffer, guild_id, role_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.events.roles.Role,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != role_id.toU64()) return error.MismatchedRole;

        var value = try managers_mod.roleFromWire(guild_id, parsed.value, self.allocator);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.roles.put(role_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Creates a role and caches the returned row.
    pub fn createRole(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.Role {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.roles.createRole(&self.rest, &path_buffer, guild_id, json_body, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return self.storeRole(guild_id, response.body, null);
    }

    /// Edits a role and caches the returned row.
    pub fn editRole(
        self: *Client,
        guild_id: Snowflake,
        role_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.Role {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.roles.modifyRole(
            &self.rest,
            &path_buffer,
            guild_id,
            role_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return self.storeRole(guild_id, response.body, role_id);
    }

    fn storeRole(
        self: *Client,
        guild_id: Snowflake,
        body: []const u8,
        expected: ?Snowflake,
    ) !managers_mod.Role {
        var parsed = try std.json.parseFromSlice(
            protocol.events.roles.Role,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedRole;
        }
        var value = try managers_mod.roleFromWire(guild_id, parsed.value, self.allocator);
        errdefer value.deinit(self.allocator);
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.roles.put(value.id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Deletes a role and tombstones a cached row. Members that still list the
    /// role make permission checks fail closed until an event refreshes them.
    pub fn deleteRole(self: *Client, guild_id: Snowflake, role_id: Snowflake, reason: ?[]const u8) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.roles.deleteRole(&self.rest, &path_buffer, guild_id, role_id, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        _ = self.resources.roles.mark(role_id.toU64(), .deleted);
    }

    /// Fetches a ban entry. A missing ban returns null; the ban list is not
    /// cached by the facade.
    pub fn fetchBan(self: *Client, guild_id: Snowflake, user_id: Snowflake) !?managers_mod.Ban {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.bans.getBan(&self.rest, &path_buffer, guild_id, user_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildBanResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.user.id.toU64() != user_id.toU64()) return error.MismatchedUser;

        var value = managers_mod.Ban{ .user_id = parsed.value.user.id };
        errdefer value.deinit(self.allocator);
        value.username = try self.allocator.dupe(u8, parsed.value.user.username);
        if (parsed.value.reason) |reason| value.reason = try self.allocator.dupe(u8, reason);
        return value;
    }

    /// Lists guild bans as an owned snapshot. The guild ban cache is not
    /// touched; callers own and release every returned entry.
    pub fn listBans(
        self: *Client,
        guild_id: Snowflake,
        query: rest.endpoints.bans.ListQuery,
    ) !managers_mod.Bans {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.bans.listBans(&self.rest, &path_buffer, guild_id, query);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.guilds.GuildBanResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.Ban, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            items[index] = .{ .user_id = wire.user.id };
            filled += 1;
            items[index].username = try self.allocator.dupe(u8, wire.user.username);
            if (wire.reason) |reason| items[index].reason = try self.allocator.dupe(u8, reason);
        }
        return .{ .items = items };
    }

    /// Fetches a guild audit-log page. The returned `Result` owns an arena and
    /// keeps the protocol response values valid until `deinit`.
    pub fn fetchAuditLog(
        self: *Client,
        guild_id: Snowflake,
        query: rest.endpoints.audit.Query,
    ) !rest.endpoints.audit.Result {
        var path_buffer: [256]u8 = undefined;
        return rest.endpoints.audit.getAuditLog(&self.rest, self.allocator, &path_buffer, guild_id, query);
    }

    /// Lists thread members as an owned snapshot.
    pub fn listThreadMembers(
        self: *Client,
        channel_id: Snowflake,
        query: rest.endpoints.threads.MembersQuery,
    ) !managers_mod.ThreadMembers {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.threads.listMembers(&self.rest, &path_buffer, channel_id, query);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.channels.ThreadMemberResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.ThreadMember, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            items[index] = .{
                .thread_id = wire.id,
                .user_id = wire.user_id,
                .join_timestamp = try self.allocator.dupe(u8, wire.join_timestamp),
                .flags = wire.flags,
            };
            filled += 1;
        }
        return .{ .items = items };
    }

    /// Lists the Discord-provided default soundboard sounds.
    pub fn listDefaultSounds(self: *Client) !managers_mod.SoundboardSounds {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.getDefaultSounds(&self.rest, &path_buffer);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.ListGuildSoundboardSoundsResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.SoundboardSound, parsed.value.items.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value.items, 0..) |wire, index| {
            items[index] = try self.soundFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    /// Lists the guilds the current user is a member of, as an owned snapshot.
    pub fn listCurrentUserGuilds(
        self: *Client,
        query: rest.endpoints.users.GuildQuery,
    ) !managers_mod.MyGuilds {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.users.getGuilds(&self.rest, &path_buffer, query);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.guilds.MyGuildResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.MyGuild, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            items[index] = try self.myGuildFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    fn myGuildFromWire(
        self: *Client,
        wire: protocol.models.guilds.MyGuildResponse,
    ) !managers_mod.MyGuild {
        const permissions = std.fmt.parseInt(u64, wire.permissions, 10) catch return error.InvalidResponse;
        var value = managers_mod.MyGuild{
            .id = wire.id,
            .name = try self.allocator.dupe(u8, wire.name),
            .owner = wire.owner,
            .permissions = permissions,
        };
        errdefer value.deinit(self.allocator);

        const features = try self.allocator.alloc([]u8, wire.features.len);
        var filled: usize = 0;
        errdefer {
            for (features[0..filled]) |feature| self.allocator.free(feature);
            self.allocator.free(features);
        }
        for (wire.features, 0..) |feature, index| {
            features[index] = try self.allocator.dupe(u8, feature.raw);
            filled += 1;
        }
        value.features = features;
        return value;
    }

    /// Ends a poll and returns an owned snapshot with joined vote counts.
    pub fn endPoll(
        self: *Client,
        channel_id: Snowflake,
        message_id: Snowflake,
    ) !managers_mod.Poll {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.polls.expirePoll(&self.rest, &path_buffer, channel_id, message_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.PollResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        var value = managers_mod.Poll{
            .allow_multiselect = parsed.value.allow_multiselect,
            .is_finalized = parsed.value.results.is_finalized,
            .answers = try self.allocator.alloc(managers_mod.PollAnswer, parsed.value.answers.len),
        };
        var filled: usize = 0;
        errdefer {
            for (value.answers[0..filled]) |*answer| answer.deinit(self.allocator);
            self.allocator.free(value.answers);
            if (value.question) |question| self.allocator.free(question);
            if (value.expiry) |expiry| self.allocator.free(expiry);
        }

        if (parsed.value.layout_type.known()) |layout| value.layout_type = @backingInt(layout);
        if (parsed.value.question.text) |text| value.question = try self.allocator.dupe(u8, text);
        value.expiry = try self.allocator.dupe(u8, parsed.value.expiry);

        for (parsed.value.answers, 0..) |wire, index| {
            value.answers[index] = .{ .answer_id = wire.answer_id };
            filled += 1;
            if (wire.poll_media.text) |text| value.answers[index].text = try self.allocator.dupe(u8, text);
            if (wire.poll_media.emoji) |emoji| {
                value.answers[index].emoji_id = emoji.id;
                if (emoji.name) |name| value.answers[index].emoji_name = try self.allocator.dupe(u8, name);
            }
            for (parsed.value.results.answer_counts) |entry| {
                if (entry.id != wire.answer_id) continue;
                value.answers[index].count = entry.count;
                value.answers[index].me_voted = entry.me_voted;
            }
        }
        return value;
    }

    /// Fetches a guild emoji as an owned snapshot. A missing emoji returns null.
    pub fn fetchGuildEmoji(
        self: *Client,
        guild_id: Snowflake,
        emoji_id: Snowflake,
    ) !?managers_mod.Emoji {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.emoji.getGuildEmoji(&self.rest, &path_buffer, guild_id, emoji_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.emojiFromBody(response.body, emoji_id);
    }

    /// Creates a guild emoji and returns the authoritative owned snapshot.
    pub fn createGuildEmoji(self: *Client, guild_id: Snowflake, json_body: []const u8, reason: ?[]const u8) !managers_mod.Emoji {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.emoji.createGuildEmoji(&self.rest, &path_buffer, guild_id, json_body, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.emojiFromBody(response.body, null);
    }

    /// Deletes a guild emoji. Emoji rows are not cached, so there is no local
    /// state to mutate.
    pub fn deleteGuildEmoji(self: *Client, guild_id: Snowflake, emoji_id: Snowflake, reason: ?[]const u8) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.emoji.deleteGuildEmoji(&self.rest, &path_buffer, guild_id, emoji_id, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Lists the application's own emojis as an owned snapshot.
    pub fn listApplicationEmojis(self: *Client, application_id: Snowflake) !managers_mod.Emojis {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.emoji.listApplicationEmojis(&self.rest, &path_buffer, application_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.applications.ListApplicationEmojisResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.Emoji, parsed.value.items.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value.items, 0..) |wire, index| {
            items[index] = try self.emojiFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    /// Fetches one application emoji. A missing emoji returns null.
    pub fn fetchApplicationEmoji(
        self: *Client,
        application_id: Snowflake,
        emoji_id: Snowflake,
    ) !?managers_mod.Emoji {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.emoji.getApplicationEmoji(
            &self.rest,
            &path_buffer,
            application_id,
            emoji_id,
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.emojiFromBody(response.body, emoji_id);
    }

    fn emojiFromBody(self: *Client, body: []const u8, expected: ?Snowflake) !managers_mod.Emoji {
        var parsed = try std.json.parseFromSlice(
            protocol.models.resources.EmojiResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedEmoji;
        }
        return self.emojiFromWire(parsed.value);
    }

    fn emojiFromWire(self: *Client, wire: protocol.models.resources.EmojiResponse) !managers_mod.Emoji {
        var value = managers_mod.Emoji{
            .id = wire.id,
            .animated = wire.animated,
            .managed = wire.managed,
            .require_colons = wire.require_colons,
            .available = wire.available,
        };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, wire.name);
        if (wire.roles.len != 0) value.roles = try self.allocator.dupe(Snowflake, wire.roles);
        return value;
    }

    /// Fetches a guild sticker as an owned snapshot. A missing sticker returns
    /// null; a response whose id differs from the request is rejected.
    pub fn fetchGuildSticker(
        self: *Client,
        guild_id: Snowflake,
        sticker_id: Snowflake,
    ) !?managers_mod.Sticker {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.stickers.getGuildSticker(
            &self.rest,
            &path_buffer,
            guild_id,
            sticker_id,
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.stickerFromBody(response.body, sticker_id);
    }

    /// Lists guild stickers as an owned snapshot list. The caller owns the
    /// result and must call `deinit`.
    pub fn listGuildStickers(self: *Client, guild_id: Snowflake) !managers_mod.Stickers {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.stickers.listGuildStickers(&self.rest, &path_buffer, guild_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.guilds.GuildStickerResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.Sticker, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            items[index] = try self.stickerFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    fn stickerFromBody(self: *Client, body: []const u8, expected: ?Snowflake) !managers_mod.Sticker {
        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildStickerResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedSticker;
        }
        return try self.stickerFromWire(parsed.value);
    }

    fn stickerFromWire(
        self: *Client,
        wire: protocol.models.guilds.GuildStickerResponse,
    ) !managers_mod.Sticker {
        var value = managers_mod.Sticker{
            .id = wire.id,
            .guild_id = wire.guild_id,
            .kind = @backingInt(wire.type),
            .format = @backingInt(wire.format_type),
            .available = wire.available,
            .user_id = if (wire.user) |user| user.id else null,
        };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, wire.name);
        value.tags = try self.allocator.dupe(u8, wire.tags);
        if (wire.description) |description| {
            value.description = try self.allocator.dupe(u8, description);
        }
        return value;
    }

    /// Creates a guild sticker from the caller's JSON body and returns the
    /// authoritative owned snapshot.
    pub fn createGuildSticker(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.Sticker {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.stickers.createSticker(
            &self.rest,
            &path_buffer,
            guild_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.stickerFromBody(response.body, null);
    }

    /// Edits a guild sticker and returns the authoritative owned snapshot.
    pub fn editGuildSticker(
        self: *Client,
        guild_id: Snowflake,
        sticker_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.Sticker {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.stickers.patchSticker(
            &self.rest,
            &path_buffer,
            guild_id,
            sticker_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.stickerFromBody(response.body, sticker_id);
    }

    /// Deletes a guild sticker. Sticker rows are not cached by the facade.
    pub fn deleteGuildSticker(
        self: *Client,
        guild_id: Snowflake,
        sticker_id: Snowflake,
        reason: ?[]const u8,
    ) !void {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.stickers.deleteSticker(
            &self.rest,
            &path_buffer,
            guild_id,
            sticker_id,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Lists the Discord sticker packs as an owned snapshot with nested owned
    /// standard-sticker rows.
    pub fn listStickerPacks(self: *Client) !managers_mod.StickerPacks {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.stickers.listPacks(&self.rest, &path_buffer);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.resources.StickerPackCollectionResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.StickerPack, parsed.value.sticker_packs.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value.sticker_packs, 0..) |wire, index| {
            items[index] = try self.stickerPackFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    fn stickerPackFromWire(
        self: *Client,
        wire: protocol.models.resources.StickerPackResponse,
    ) !managers_mod.StickerPack {
        const name = try self.allocator.dupe(u8, wire.name);
        errdefer self.allocator.free(name);
        const description = try self.allocator.dupe(u8, wire.description);
        errdefer self.allocator.free(description);
        const stickers = try self.allocator.alloc(managers_mod.Sticker, wire.stickers.len);
        var filled: usize = 0;
        errdefer {
            for (stickers[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(stickers);
        }
        for (wire.stickers, 0..) |sticker_wire, index| {
            stickers[index] = try self.stickerFromStandardWire(sticker_wire);
            filled += 1;
        }
        return .{
            .id = wire.id,
            .sku_id = wire.sku_id,
            .name = name,
            .description = description,
            .cover_sticker_id = wire.cover_sticker_id,
            .stickers = stickers,
        };
    }

    fn stickerFromStandardWire(
        self: *Client,
        wire: protocol.models.resources.StandardStickerResponse,
    ) !managers_mod.Sticker {
        var value = managers_mod.Sticker{
            .id = wire.id,
            .kind = @backingInt(wire.type),
            .format = if (wire.format_type) |format| @backingInt(format) else null,
            .available = false,
        };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, wire.name);
        value.tags = try self.allocator.dupe(u8, wire.tags);
        if (wire.description) |description| {
            value.description = try self.allocator.dupe(u8, description);
        }
        return value;
    }

    /// Lists guild soundboard sounds as an owned snapshot list.
    pub fn listGuildSounds(self: *Client, guild_id: Snowflake) !managers_mod.SoundboardSounds {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.listSounds(&self.rest, &path_buffer, guild_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            struct { items: []const protocol.models.voice_control.SoundboardSoundResponse },
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.SoundboardSound, parsed.value.items.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value.items, 0..) |wire, index| {
            items[index] = try self.soundFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    /// Fetches one guild soundboard sound. A missing sound returns null.
    pub fn fetchGuildSound(
        self: *Client,
        guild_id: Snowflake,
        sound_id: Snowflake,
    ) !?managers_mod.SoundboardSound {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.getSound(&self.rest, &path_buffer, guild_id, sound_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.soundFromBody(response.body, sound_id);
    }

    /// Creates a guild soundboard sound from the caller's JSON body.
    pub fn createGuildSound(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.SoundboardSound {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.createSound(
            &self.rest,
            &path_buffer,
            guild_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.soundFromBody(response.body, null);
    }

    /// Edits a guild soundboard sound and returns the authoritative snapshot.
    pub fn editGuildSound(
        self: *Client,
        guild_id: Snowflake,
        sound_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.SoundboardSound {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.patchSound(
            &self.rest,
            &path_buffer,
            guild_id,
            sound_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.soundFromBody(response.body, sound_id);
    }

    /// Deletes a guild soundboard sound.
    pub fn deleteGuildSound(
        self: *Client,
        guild_id: Snowflake,
        sound_id: Snowflake,
        reason: ?[]const u8,
    ) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.deleteSound(
            &self.rest,
            &path_buffer,
            guild_id,
            sound_id,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    fn soundFromBody(
        self: *Client,
        body: []const u8,
        expected: ?Snowflake,
    ) !managers_mod.SoundboardSound {
        var parsed = try std.json.parseFromSlice(
            protocol.models.voice_control.SoundboardSoundResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.sound_id.toU64() != id.toU64()) return error.MismatchedSound;
        }
        return try self.soundFromWire(parsed.value);
    }

    /// Plays a sound in a voice channel. The request is non-idempotent and is
    /// never retried automatically after a transport error.
    pub fn sendSound(self: *Client, channel_id: Snowflake, sound_id: Snowflake, source_guild_id: ?Snowflake) !void {
        var body_buffer: [128]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        try writer.print("{{\"sound_id\":\"{d}\"", .{sound_id.toU64()});
        if (source_guild_id) |guild| {
            try writer.print(",\"source_guild_id\":\"{d}\"", .{guild.toU64()});
        }
        try writer.writeByte('}');

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.soundboard.sendSound(
            &self.rest,
            &path_buffer,
            channel_id,
            writer.buffered(),
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    fn soundFromWire(
        self: *Client,
        wire: protocol.models.voice_control.SoundboardSoundResponse,
    ) !managers_mod.SoundboardSound {
        var value = managers_mod.SoundboardSound{
            .sound_id = wire.sound_id,
            .volume = wire.volume,
            .emoji_id = wire.emoji_id,
            .available = wire.available,
            .guild_id = wire.guild_id,
        };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, wire.name);
        if (wire.emoji_name) |name| value.emoji_name = try self.allocator.dupe(u8, name);
        return value;
    }

    /// Fetches the stage instance attached to a channel. A channel without an
    /// active stage instance returns null.
    pub fn fetchStageInstance(self: *Client, channel_id: Snowflake) !?managers_mod.StageInstance {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.stages.getStage(&self.rest, &path_buffer, channel_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.stageFromBody(response.body, channel_id);
    }

    /// Creates a stage instance. The facade injects the documented
    /// `channel_id` field, so `json_body` is the remaining edit body (for
    /// example `{"topic":"..."}`); a body that already sets `channel_id` is
    /// rejected rather than sent with a duplicate key.
    pub fn createStageInstance(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
    ) !managers_mod.StageInstance {
        const trimmed = std.mem.trim(u8, json_body, " \t\r\n");
        if (trimmed.len < 2 or trimmed[0] != '{' or trimmed[trimmed.len - 1] != '}') {
            return error.InvalidBody;
        }
        const inner = std.mem.trim(u8, trimmed[1 .. trimmed.len - 1], " \t\r\n");
        if (std.mem.indexOf(u8, inner, "\"channel_id\"") != null) return error.InvalidBody;

        var body_buffer: [2048]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        try writer.print("{{\"channel_id\":\"{d}\"", .{channel_id.toU64()});
        if (inner.len != 0) {
            try writer.writeByte(',');
            try writer.writeAll(inner);
        }
        try writer.writeByte('}');

        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.stages.createStage(&self.rest, &path_buffer, writer.buffered());
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.stageFromBody(response.body, channel_id);
    }

    /// Edits the stage instance attached to a channel.
    pub fn editStageInstance(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
    ) !managers_mod.StageInstance {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.stages.updateStage(
            &self.rest,
            &path_buffer,
            channel_id,
            json_body,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.stageFromBody(response.body, channel_id);
    }

    /// Deletes the stage instance attached to a channel.
    pub fn deleteStageInstance(self: *Client, channel_id: Snowflake) !void {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.stages.deleteStage(&self.rest, &path_buffer, channel_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    fn stageFromBody(
        self: *Client,
        body: []const u8,
        expected_channel: ?Snowflake,
    ) !managers_mod.StageInstance {
        var parsed = try std.json.parseFromSlice(
            protocol.models.voice_control.StageInstanceResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected_channel) |id| {
            if (parsed.value.channel_id.toU64() != id.toU64()) return error.MismatchedChannel;
        }
        var value = managers_mod.StageInstance{
            .id = parsed.value.id,
            .guild_id = parsed.value.guild_id,
            .channel_id = parsed.value.channel_id,
            .topic = try self.allocator.dupe(u8, parsed.value.topic),
            .discoverable_disabled = parsed.value.discoverable_disabled,
            .guild_scheduled_event_id = parsed.value.guild_scheduled_event_id,
        };
        errdefer value.deinit(self.allocator);
        if (parsed.value.privacy_level.known()) |level| value.privacy_level = @backingInt(level);
        return value;
    }

    /// Lists the voice regions visible to the bot as an owned snapshot.
    pub fn listVoiceRegions(self: *Client) !managers_mod.VoiceRegions {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.voice.getRegions(&self.rest, &path_buffer);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.voice_control.VoiceRegionResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.VoiceRegion, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            items[index] = try self.voiceRegionFromWire(wire);
            filled += 1;
        }
        return .{ .items = items };
    }

    fn voiceRegionFromWire(
        self: *Client,
        wire: protocol.models.voice_control.VoiceRegionResponse,
    ) !managers_mod.VoiceRegion {
        const id = try self.allocator.dupe(u8, wire.id);
        errdefer self.allocator.free(id);
        const name = try self.allocator.dupe(u8, wire.name);
        return .{
            .id = id,
            .name = name,
            .optimal = wire.optimal,
            .custom = wire.custom,
            .deprecated = wire.deprecated,
        };
    }

    /// Fetches a public guild template as an owned snapshot.
    pub fn getPublicTemplate(self: *Client, code: []const u8) !?managers_mod.GuildTemplate {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.templates.getPublic(&self.rest, &path_buffer, code);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.templateFromBody(response.body);
    }

    /// Creates a guild template from the caller's JSON body.
    pub fn createGuildTemplate(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
    ) !managers_mod.GuildTemplate {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.templates.create(&self.rest, &path_buffer, guild_id, json_body);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.templateFromBody(response.body);
    }

    /// Creates a guild from a public template. Discord treats this as a create,
    /// so the request is never replayed after an ambiguous transport failure.
    /// The returned guild is cached and the caller owns a snapshot.
    pub fn createGuildFromTemplate(
        self: *Client,
        code: []const u8,
        json_body: []const u8,
    ) !managers_mod.Guild {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.templates.createGuildFromTemplate(
            &self.rest,
            &path_buffer,
            code,
            json_body,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.cacheGuildFromBody(response.body, null);
    }

    /// Deletes a guild template by code.
    pub fn deleteGuildTemplate(self: *Client, guild_id: Snowflake, code: []const u8) !void {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.templates.delete(&self.rest, &path_buffer, guild_id, code);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    fn templateFromBody(self: *Client, body: []const u8) !managers_mod.GuildTemplate {
        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildTemplateResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        var value = managers_mod.GuildTemplate{
            .usage_count = parsed.value.usage_count,
            .creator_id = parsed.value.creator_id,
            .source_guild_id = parsed.value.source_guild_id,
        };
        errdefer value.deinit(self.allocator);
        value.code = try self.allocator.dupe(u8, parsed.value.code);
        value.name = try self.allocator.dupe(u8, parsed.value.name);
        value.created_at = try self.allocator.dupe(u8, parsed.value.created_at);
        value.updated_at = try self.allocator.dupe(u8, parsed.value.updated_at);
        if (parsed.value.description) |description| {
            value.description = try self.allocator.dupe(u8, description);
        }
        return value;
    }

    fn cacheGuildFromBody(self: *Client, body: []const u8, expected: ?Snowflake) !managers_mod.Guild {
        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedGuild;
        }

        var value = managers_mod.Guild{ .id = parsed.value.id, .owner_id = parsed.value.owner_id };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, parsed.value.name);

        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.guilds.put(value.id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Lists an application's SKUs as an owned snapshot. A 404 is treated as an
    /// error because it means the application is unknown or not owned by the
    /// caller; a successful empty array yields an empty `Skus` list rather than
    /// a synthetic placeholder.
    pub fn listSkus(self: *Client, application_id: Snowflake) !managers_mod.Skus {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.skus.listSkus(&self.rest, &path_buffer, application_id);
        defer response.deinit();
        if (response.status == 404) return error.UnexpectedStatus;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.monetization.SkuResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.Sku, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            const name = try self.allocator.dupe(u8, wire.name);
            const slug = self.allocator.dupe(u8, wire.slug) catch |err| {
                self.allocator.free(name);
                return err;
            };
            items[index] = .{
                .id = wire.id,
                .application_id = wire.application_id,
                .name = name,
                .slug = slug,
                .flags = wire.flags,
            };
            filled += 1;
            if (wire.type.known()) |kind| items[index].kind = @backingInt(kind);
        }
        return .{ .items = items };
    }

    /// Fetches one subscription for a SKU. A missing subscription returns null.
    pub fn fetchSubscription(
        self: *Client,
        sku_id: Snowflake,
        subscription_id: Snowflake,
    ) !?managers_mod.Subscription {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.subscriptions.getSubscription(
            &self.rest,
            &path_buffer,
            sku_id,
            subscription_id,
            .{},
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.monetization.SubscriptionResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != subscription_id.toU64()) return error.MismatchedSubscription;

        var value = managers_mod.Subscription{
            .id = parsed.value.id,
            .user_id = parsed.value.user_id,
        };
        errdefer value.deinit(self.allocator);
        if (parsed.value.sku_ids.len != 0) {
            value.sku_ids = try self.allocator.dupe(Snowflake, parsed.value.sku_ids);
        }
        if (parsed.value.entitlement_ids.len != 0) {
            value.entitlement_ids = try self.allocator.dupe(Snowflake, parsed.value.entitlement_ids);
        }
        value.current_period_end = try self.allocator.dupe(u8, parsed.value.current_period_end);
        if (parsed.value.canceled_at) |canceled_at| {
            value.canceled_at = try self.allocator.dupe(u8, canceled_at);
        }
        if (parsed.value.status.known()) |status| value.status = @backingInt(status);
        return value;
    }

    /// Fetches one entitlement for an application. A missing entitlement
    /// returns null.
    pub fn fetchEntitlement(
        self: *Client,
        application_id: Snowflake,
        entitlement_id: Snowflake,
    ) !?managers_mod.Entitlement {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.entitlements.get(
            &self.rest,
            &path_buffer,
            application_id,
            entitlement_id,
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.monetization.EntitlementResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != entitlement_id.toU64()) return error.MismatchedEntitlement;

        var value = managers_mod.Entitlement{
            .id = parsed.value.id,
            .sku_id = parsed.value.sku_id,
            .application_id = parsed.value.application_id,
            .deleted = parsed.value.deleted,
            .user_id = parsed.value.user_id,
            .guild_id = parsed.value.guild_id,
        };
        errdefer value.deinit(self.allocator);
        if (parsed.value.type.known()) |kind| value.kind = @backingInt(kind);
        if (parsed.value.starts_at) |starts_at| value.starts_at = try self.allocator.dupe(u8, starts_at);
        if (parsed.value.ends_at) |ends_at| value.ends_at = try self.allocator.dupe(u8, ends_at);
        return value;
    }

    /// Consumes an entitlement. The write is non-idempotent and is never
    /// retried automatically after a transport error.
    pub fn consumeEntitlement(self: *Client, application_id: Snowflake, entitlement_id: Snowflake) !void {
        var path_buffer: [160]u8 = undefined;
        var response = try rest.endpoints.entitlements.consume(
            &self.rest,
            &path_buffer,
            application_id,
            entitlement_id,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Fetches the token owner's application object.
    pub fn fetchCurrentApplication(self: *Client) !managers_mod.Application {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.oauth.getApplication(&self.rest, &path_buffer);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.applications.ApplicationResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        return self.applicationFromWire(parsed.value);
    }

    /// Fetches one application by id, including team details when present. A
    /// missing application returns null.
    pub fn fetchApplication(self: *Client, application_id: Snowflake) !?managers_mod.Application {
        var path_buffer: [96]u8 = undefined;
        var response = try rest.endpoints.applications.getApplication(&self.rest, &path_buffer, application_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.applications.ApplicationResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != application_id.toU64()) return error.MismatchedApplication;
        return try self.applicationFromWire(parsed.value);
    }

    fn applicationFromWire(
        self: *Client,
        wire: protocol.models.applications.ApplicationResponse,
    ) !managers_mod.Application {
        var value = managers_mod.Application{
            .id = wire.id,
            .flags = wire.flags,
            .bot_public = wire.bot_public,
            .bot_require_code_grant = wire.bot_require_code_grant,
        };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, wire.name);
        value.description = try self.allocator.dupe(u8, wire.description);
        if (wire.bot) |bot| value.bot_id = bot.id;
        if (wire.team) |team| value.team = try managers_mod.teamFromWire(team, self.allocator);
        return value;
    }

    /// Lists a guild's auto-moderation rules as owned snapshots. A 404 is an
    /// error: the guild is unknown or not accessible to the caller.
    pub fn listAutomodRules(self: *Client, guild_id: Snowflake) !managers_mod.AutomodRules {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.automod.listRules(&self.rest, &path_buffer, guild_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            []const protocol.models.automod.AutoModerationRuleResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();

        const items = try self.allocator.alloc(managers_mod.AutomodRule, parsed.value.len);
        var filled: usize = 0;
        errdefer {
            for (items[0..filled]) |*item| item.deinit(self.allocator);
            self.allocator.free(items);
        }
        for (parsed.value, 0..) |wire, index| {
            items[index] = try managers_mod.automodRuleFromWire(wire, self.allocator);
            filled += 1;
        }
        return .{ .items = items };
    }

    /// Fetches one auto-moderation rule. A missing rule returns null.
    pub fn fetchAutomodRule(
        self: *Client,
        guild_id: Snowflake,
        rule_id: Snowflake,
    ) !?managers_mod.AutomodRule {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.automod.getRule(&self.rest, &path_buffer, guild_id, rule_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.automod.AutoModerationRuleResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != rule_id.toU64()) return error.MismatchedAutomodRule;
        return try managers_mod.automodRuleFromWire(parsed.value, self.allocator);
    }

    /// Creates a rule from the caller's JSON body and returns the authoritative
    /// snapshot. The write is non-idempotent and is never retried automatically.
    pub fn createAutomodRule(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.AutomodRule {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.automod.createRule(
            &self.rest,
            &path_buffer,
            guild_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.automod.AutoModerationRuleResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        return try managers_mod.automodRuleFromWire(parsed.value, self.allocator);
    }

    /// Edits a rule and returns the authoritative snapshot.
    pub fn editAutomodRule(
        self: *Client,
        guild_id: Snowflake,
        rule_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.AutomodRule {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.automod.modifyRule(
            &self.rest,
            &path_buffer,
            guild_id,
            rule_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.automod.AutoModerationRuleResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != rule_id.toU64()) return error.MismatchedAutomodRule;
        return try managers_mod.automodRuleFromWire(parsed.value, self.allocator);
    }

    /// Deletes a rule. A 404 is an error because the mutation did not apply.
    pub fn deleteAutomodRule(
        self: *Client,
        guild_id: Snowflake,
        rule_id: Snowflake,
        reason: ?[]const u8,
    ) !void {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.automod.deleteRule(&self.rest, &path_buffer, guild_id, rule_id, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Replaces a forum/media channel's tag list through the documented
    /// `available_tags` edit body and caches the returned channel.
    pub fn setForumTags(
        self: *Client,
        channel_id: Snowflake,
        tags: []const managers_mod.ForumTag,
    ) !managers_mod.Channel {
        var body_buffer: [8192]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        try writer.writeAll("{\"available_tags\":[");
        for (tags, 0..) |tag, index| {
            if (index != 0) try writer.writeByte(',');
            try writer.print("{{\"id\":\"{d}\",\"name\":", .{tag.id.toU64()});
            try std.json.Stringify.value(tag.name orelse "", .{}, &writer);
            try writer.writeAll(",\"moderated\":");
            try writer.writeAll(if (tag.moderated) "true" else "false");
            if (tag.emoji_id) |emoji_id| {
                try writer.print(",\"emoji_id\":\"{d}\"", .{emoji_id.toU64()});
            } else if (tag.emoji_name) |emoji_name| {
                try writer.writeAll(",\"emoji_name\":");
                try std.json.Stringify.value(emoji_name, .{}, &writer);
            }
            try writer.writeByte('}');
        }
        try writer.writeAll("]}");
        return self.editChannel(channel_id, writer.buffered(), .{});
    }

    /// Fetches a scheduled event. A missing event returns null.
    pub fn fetchScheduledEvent(
        self: *Client,
        guild_id: Snowflake,
        event_id: Snowflake,
        with_user_count: bool,
    ) !?managers_mod.ScheduledEvent {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.scheduled.get(
            &self.rest,
            &path_buffer,
            guild_id,
            event_id,
            .{ .with_user_count = if (with_user_count) true else null },
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.scheduledEventFromBody(response.body, event_id);
    }

    /// Creates a scheduled event from the caller's JSON body.
    pub fn createScheduledEvent(
        self: *Client,
        guild_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.ScheduledEvent {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.scheduled.createEvent(
            &self.rest,
            &path_buffer,
            guild_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.scheduledEventFromBody(response.body, null);
    }

    /// Edits a scheduled event and returns the authoritative snapshot.
    pub fn editScheduledEvent(
        self: *Client,
        guild_id: Snowflake,
        event_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.ScheduledEvent {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.scheduled.patch(
            &self.rest,
            &path_buffer,
            guild_id,
            event_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.scheduledEventFromBody(response.body, event_id);
    }

    /// Deletes a scheduled event.
    pub fn deleteScheduledEvent(
        self: *Client,
        guild_id: Snowflake,
        event_id: Snowflake,
        reason: ?[]const u8,
    ) !void {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.scheduled.delete(&self.rest, &path_buffer, guild_id, event_id, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    fn scheduledEventFromBody(
        self: *Client,
        body: []const u8,
        expected: ?Snowflake,
    ) !managers_mod.ScheduledEvent {
        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildScheduledEventResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedScheduledEvent;
        }

        var value = managers_mod.ScheduledEvent{
            .id = parsed.value.id,
            .guild_id = parsed.value.guild_id,
            .channel_id = parsed.value.channel_id,
            .user_count = parsed.value.user_count,
        };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, parsed.value.name);
        value.scheduled_start_time = try self.allocator.dupe(u8, parsed.value.scheduled_start_time);
        if (parsed.value.description) |description| {
            value.description = try self.allocator.dupe(u8, description);
        }
        if (parsed.value.scheduled_end_time) |end_time| {
            value.scheduled_end_time = try self.allocator.dupe(u8, end_time);
        }
        if (parsed.value.entity_metadata) |metadata| {
            if (metadata.location) |location| value.location = try self.allocator.dupe(u8, location);
        }
        if (parsed.value.status.known()) |status| value.status = @backingInt(status);
        if (parsed.value.entity_type.known()) |entity_type| value.entity_type = @backingInt(entity_type);
        return value;
    }

    /// Fetches a webhook by id. The token, when present in the response, is not
    /// retained; `has_token` reports it instead.
    pub fn fetchWebhook(self: *Client, webhook_id: Snowflake) !?managers_mod.Webhook {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.webhooks.getWebhook(&self.rest, &path_buffer, webhook_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.webhookFromBody(response.body, webhook_id);
    }

    /// Fetches a webhook with its token. The token is never stored or logged.
    pub fn fetchWebhookWithToken(
        self: *Client,
        webhook_id: Snowflake,
        token: []const u8,
    ) !?managers_mod.Webhook {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.webhooks.getWebhookWithToken(
            &self.rest,
            &path_buffer,
            webhook_id,
            token,
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.webhookFromBody(response.body, webhook_id);
    }

    /// Executes a JSON webhook request. A 204 response returns null; a
    /// successful message response is decoded even when `wait` was false
    /// (Discord forces a response for interaction tokens and file uploads).
    /// The write is never retried automatically after a transport error.
    pub fn executeWebhook(
        self: *Client,
        webhook_id: Snowflake,
        token: []const u8,
        json_body: []const u8,
        wait: bool,
        thread_id: ?Snowflake,
    ) !?managers_mod.Message {
        var path_buffer: [256]u8 = undefined;
        var response = try rest.endpoints.interactions.execute(
            &self.rest,
            &path_buffer,
            webhook_id,
            token,
            json_body,
            "application/json",
            .{ .wait = if (wait) true else null, .thread_id = thread_id },
        );
        defer response.deinit();
        if (response.status == 204) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        return try self.messageFromWire(parsed.value);
    }

    /// Deletes a webhook by id with an optional audit-log reason.
    pub fn deleteWebhook(self: *Client, webhook_id: Snowflake, reason: ?[]const u8) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.webhooks.deleteWebhook(&self.rest, &path_buffer, webhook_id, reason);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Deletes a webhook using its token. The token is used only as the path
    /// credential and is never stored.
    pub fn deleteWebhookWithToken(
        self: *Client,
        webhook_id: Snowflake,
        token: []const u8,
    ) !void {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.webhooks.deleteWebhookWithToken(
            &self.rest,
            &path_buffer,
            webhook_id,
            token,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Fetches one message previously posted by a webhook. A missing message
    /// returns null. The token is used only as an opaque path credential; it is
    /// never stored, logged or copied into the returned snapshot.
    pub fn fetchWebhookMessage(
        self: *Client,
        webhook_id: Snowflake,
        token: []const u8,
        message_id: Snowflake,
    ) !?managers_mod.Message {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.webhooks.getWebhookMessage(
            &self.rest,
            &path_buffer,
            webhook_id,
            token,
            message_id,
        );
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != message_id.toU64()) return error.MismatchedMessage;
        return try self.messageFromWire(parsed.value);
    }

    /// Edits one message previously posted by a webhook. The token is used only
    /// as an opaque path credential; it is never stored or logged. The result
    /// is owned by the caller and is not written into the message cache.
    pub fn editWebhookMessage(
        self: *Client,
        webhook_id: Snowflake,
        token: []const u8,
        message_id: Snowflake,
        json_body: []const u8,
    ) !managers_mod.Message {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.webhooks.updateWebhookMessage(
            &self.rest,
            &path_buffer,
            webhook_id,
            token,
            message_id,
            json_body,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != message_id.toU64()) return error.MismatchedMessage;
        return try self.messageFromWire(parsed.value);
    }

    /// Creates a channel webhook from the caller's JSON body. A token in the
    /// response is flagged but never retained.
    pub fn createWebhook(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
    ) !managers_mod.Webhook {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.webhooks.createWebhook(
            &self.rest,
            &path_buffer,
            channel_id,
            json_body,
            null,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.webhookFromBody(response.body, null);
    }

    /// Edits a webhook by id with an optional audit-log reason. A token in the
    /// response is flagged but never retained.
    pub fn editWebhook(
        self: *Client,
        webhook_id: Snowflake,
        json_body: []const u8,
        reason: ?[]const u8,
    ) !managers_mod.Webhook {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.webhooks.updateWebhook(
            &self.rest,
            &path_buffer,
            webhook_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return try self.webhookFromBody(response.body, webhook_id);
    }

    fn webhookFromBody(self: *Client, body: []const u8, expected: ?Snowflake) !managers_mod.Webhook {
        var parsed = try std.json.parseFromSlice(
            protocol.models.webhooks.WebhookResponse,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (expected) |id| {
            if (parsed.value.id.toU64() != id.toU64()) return error.MismatchedWebhook;
        }

        var value = managers_mod.Webhook{
            .id = parsed.value.id,
            .guild_id = parsed.value.guild_id,
            .channel_id = parsed.value.channel_id,
            .application_id = parsed.value.application_id,
            .has_token = parsed.value.token != null,
        };
        errdefer value.deinit(self.allocator);
        if (parsed.value.name) |name| value.name = try self.allocator.dupe(u8, name);
        if (parsed.value.type.known()) |kind| value.kind = @backingInt(kind);
        return value;
    }

    /// Fetches a guild member over REST and caches the authoritative result.
    pub fn fetchMember(
        self: *Client,
        guild_id: Snowflake,
        user_id: Snowflake,
        options: FetchOptions,
    ) !?managers_mod.Member {
        if (options.cache and !options.force) {
            if (self.resources.member(guild_id, user_id)) |cached| return try cached.clone(self.allocator);
        }

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.members.getMember(&self.rest, &path_buffer, guild_id, user_id);
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildMemberResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.user.id.toU64() != user_id.toU64()) return error.MismatchedMember;

        var value = managers_mod.Member{ .guild_id = guild_id, .user_id = user_id };
        errdefer value.deinit(self.allocator);
        if (parsed.value.nick) |nick| value.nick = .{ .value = try self.allocator.dupe(u8, nick) };

        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.storeMember(value, self.nowMs());
        return snapshot;
    }

    /// Adds the current user's reaction to a message. `emoji` uses the
    /// documented `name:id` form for custom emoji.
    pub fn react(self: *Client, channel_id: Snowflake, message_id: Snowflake, emoji: []const u8) !void {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.reactions.putOwn(&self.rest, &path_buffer, channel_id, message_id, emoji);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Removes the current user's reaction from a message.
    pub fn removeReaction(self: *Client, channel_id: Snowflake, message_id: Snowflake, emoji: []const u8) !void {
        var path_buffer: [192]u8 = undefined;
        var response = try rest.endpoints.reactions.deleteOwn(&self.rest, &path_buffer, channel_id, message_id, emoji);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Pins a message using the current (non-legacy) pin route.
    pub fn pinMessage(self: *Client, channel_id: Snowflake, message_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.pins.pin(&self.rest, &path_buffer, channel_id, message_id, false);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Unpins a message using the current (non-legacy) pin route.
    pub fn unpinMessage(self: *Client, channel_id: Snowflake, message_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.pins.unpin(&self.rest, &path_buffer, channel_id, message_id, false);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Crossposts a message in an announcement channel and caches the result.
    pub fn crosspostMessage(
        self: *Client,
        channel_id: Snowflake,
        message_id: Snowflake,
        options: FetchOptions,
    ) !managers_mod.Message {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.messages.crosspost(&self.rest, &path_buffer, channel_id, message_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.messages.MessageResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != message_id.toU64()) return error.MismatchedMessage;
        var value = try self.messageFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.messages.put(message_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Deletes 2-100 messages. Duplicates and messages older than the
    /// two-week bulk window are rejected before any request is sent.
    pub fn bulkDeleteMessages(self: *Client, channel_id: Snowflake, ids: []const Snowflake) !void {
        if (ids.len < 2) return error.TooFewMessages;
        if (ids.len > 100) return error.TooManyMessages;

        const now_ms = self.nowMs();
        const two_weeks_ms: u64 = 14 * 24 * 60 * 60 * 1000;
        for (ids, 0..) |id, index| {
            if (now_ms > id.timestampMs() and now_ms - id.timestampMs() > two_weeks_ms) return error.MessageTooOld;
            for (ids[0..index]) |seen| {
                if (seen.toU64() == id.toU64()) return error.DuplicateMessage;
            }
        }

        var body_buffer: [2304]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        try writer.writeAll("{\"messages\":[");
        for (ids, 0..) |id, index| {
            if (index != 0) try writer.writeByte(',');
            try id.writeDecimal(&writer);
        }
        try writer.writeAll("]}");

        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.messages.bulkDelete(&self.rest, &path_buffer, channel_id, writer.buffered());
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        for (ids) |id| _ = self.resources.messages.mark(id.toU64(), .deleted);
    }

    /// Edits a channel and caches the authoritative response.
    pub fn editChannel(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
        options: FetchOptions,
    ) !managers_mod.Channel {
        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.channels.updateChannel(&self.rest, &path_buffer, channel_id, json_body);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.events.channels.Channel,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != channel_id.toU64()) return error.MismatchedChannel;

        var value = try self.channelFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.channels.put(channel_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Applies the documented bulk channel-position body for a guild.
    pub fn moveChannels(self: *Client, guild_id: Snowflake, json_body: []const u8, reason: ?[]const u8) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.guilds.updateChannelPositions(
            &self.rest,
            &path_buffer,
            guild_id,
            json_body,
            reason,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Starts a standalone thread and caches the returned channel.
    pub fn startThread(
        self: *Client,
        channel_id: Snowflake,
        json_body: []const u8,
        options: FetchOptions,
    ) !managers_mod.Channel {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.threads.startThread(&self.rest, &path_buffer, channel_id, json_body);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return self.storeThread(response.body, options);
    }

    /// Creates a thread anchored to a message and caches the returned channel.
    pub fn createThreadFromMessage(
        self: *Client,
        channel_id: Snowflake,
        message_id: Snowflake,
        json_body: []const u8,
        options: FetchOptions,
    ) !managers_mod.Channel {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.threads.createFromMessage(
            &self.rest,
            &path_buffer,
            channel_id,
            message_id,
            json_body,
        );
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
        return self.storeThread(response.body, options);
    }

    fn storeThread(self: *Client, body: []const u8, options: FetchOptions) !managers_mod.Channel {
        var parsed = try std.json.parseFromSlice(
            protocol.events.channels.Channel,
            self.allocator,
            body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        var value = try self.channelFromWire(parsed.value);
        errdefer value.deinit(self.allocator);
        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.channels.put(value.id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    /// Adds the current user to a thread.
    pub fn joinThread(self: *Client, channel_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.threads.join(&self.rest, &path_buffer, channel_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Removes the current user from a thread.
    pub fn leaveThread(self: *Client, channel_id: Snowflake) !void {
        var path_buffer: [128]u8 = undefined;
        var response = try rest.endpoints.threads.removeSelf(&self.rest, &path_buffer, channel_id);
        defer response.deinit();
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;
    }

    /// Archives or locks a thread through the documented channel edit body.
    pub fn setThreadArchived(
        self: *Client,
        channel_id: Snowflake,
        archived: bool,
        locked: bool,
    ) !managers_mod.Channel {
        var body_buffer: [64]u8 = undefined;
        var writer = std.Io.Writer.fixed(&body_buffer);
        try writer.print("{{\"archived\":{},\"locked\":{}}}", .{ archived, locked });
        return self.editChannel(channel_id, writer.buffered(), .{});
    }

    /// Fetches a guild over REST and caches the authoritative result.
    pub fn fetchGuild(self: *Client, guild_id: Snowflake, options: FetchOptions) !?managers_mod.Guild {
        if (options.cache and !options.force) {
            if (self.resources.guild(guild_id)) |cached| return try cached.clone(self.allocator);
        }

        var path_buffer: [64]u8 = undefined;
        var response = try rest.endpoints.guilds.getGuild(&self.rest, &path_buffer, guild_id, .{});
        defer response.deinit();
        if (response.status == 404) return null;
        if (response.status < 200 or response.status >= 300) return error.UnexpectedStatus;

        var parsed = try std.json.parseFromSlice(
            protocol.models.guilds.GuildResponse,
            self.allocator,
            response.body,
            .{ .ignore_unknown_fields = true },
        );
        defer parsed.deinit();
        if (parsed.value.id.toU64() != guild_id.toU64()) return error.MismatchedGuild;

        var value = managers_mod.Guild{ .id = parsed.value.id, .owner_id = parsed.value.owner_id };
        errdefer value.deinit(self.allocator);
        value.name = try self.allocator.dupe(u8, parsed.value.name);

        if (!options.cache) return value;
        var snapshot = try value.clone(self.allocator);
        errdefer snapshot.deinit(self.allocator);
        self.resources.guilds.put(guild_id.toU64(), value, .present, self.nowMs());
        return snapshot;
    }

    fn workerMain(client: *Client) void {
        while (true) {
            client.queue_mutex.lockUncancelable(client.io);
            while (client.dispatch_queue.pending() == 0 and !client.worker_stop.load(.acquire)) {
                client.queue_condition.wait(client.io, &client.queue_mutex) catch {};
            }
            if (client.worker_stop.load(.acquire) and client.dispatch_queue.pending() == 0) {
                client.queue_mutex.unlock(client.io);
                return;
            }
            const event = client.dispatch_queue.pop().?;
            var owned = event.copy(client.allocator) catch {
                client.dispatch_queue.release();
                client.queue_mutex.unlock(client.io);
                continue;
            };
            client.dispatch_queue.release();
            client.queue_mutex.unlock(client.io);
            _ = client.dispatch(client.allocator, .{
                .name = owned.name,
                .sequence = owned.sequence,
                .payload = owned.payload,
            }) catch |err| {
                if (client.handler_error) |sink| sink.callback(sink.context, err);
            };
            owned.deinit();
        }
    }

    /// Reads one Gateway frame. The caller owns the I/O thread; no handler blocks
    /// the acknowledgement because Gateway has no HTTP acknowledgement.
    pub fn pump(self: *Client, allocator: std.mem.Allocator) !PumpResult {
        const session = self.gateway orelse return error.RestOnly;
        const detailed = try session.nextDetailed();
        switch (detailed.message.kind) {
            .close => {
                self.ready.store(false, .release);
                if (session.lastDecision()) |decision| try self.notifyGatewayReconnect(decision);
                return .closed;
            },
            .binary => return .ignored,
            .text => {
                const parsed = detailed.parsed orelse return .ignored;
                switch (parsed.kind) {
                    .dispatch => {
                        if (self.worker != null) {
                            self.enqueueEvent(parsed.name(), parsed.sequence, detailed.message.data) catch |err| switch (err) {
                                error.QueueFull => return .overloaded,
                                else => return err,
                            };
                        } else {
                            _ = try self.dispatch(allocator, .{
                                .name = parsed.name(),
                                .sequence = parsed.sequence,
                                .payload = detailed.message.data,
                            });
                        }
                        return .handled;
                    },
                    .reconnect, .invalid_session => {
                        if (parsed.kind == .invalid_session) {
                            var random_bytes: [4]u8 = undefined;
                            self.io.random(&random_bytes);
                            self.invalid_session_delay_ms = 1000 + std.mem.readInt(u32, &random_bytes, .little) % 4001;
                        }
                        self.ready.store(false, .release);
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

test "managed reconnect refuses REST-only and cancellation interrupts backoff" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();
    try std.testing.expectError(error.RestOnly, client.runManaged(std.testing.allocator, .{}));
    client.stop();
    try std.testing.expect(!try client.waitReconnect(60_000));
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

const BlockingListener = struct {
    started: std.atomic.Value(bool) = .init(false),
    release: std.atomic.Value(bool) = .init(false),
    calls: usize = 0,

    fn callback(context: *anyopaque, _: gateway.events.Event) anyerror!void {
        const self: *BlockingListener = @ptrCast(@alignCast(context));
        self.calls += 1;
        self.started.store(true, .release);
        while (!self.release.load(.acquire)) std.atomic.spinLoopHint();
    }
};

test "owned dispatch runs handlers off the enqueue path and joins on stop" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    var blocking = BlockingListener{};
    defer blocking.release.store(true, .release);
    _ = try client.on(&blocking, BlockingListener.callback);
    try client.startDispatch();
    try client.enqueueEvent("FUTURE_EVENT", 1, "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":1,\"d\":{}}");

    var attempts: usize = 0;
    while (!blocking.started.load(.acquire) and attempts < 2000) : (attempts += 1) {
        std.Io.sleep(std.testing.io, .fromMilliseconds(1), .awake) catch {};
    }
    try std.testing.expect(blocking.started.load(.acquire));

    blocking.release.store(true, .release);
    client.stopDispatch();
    try std.testing.expectEqual(@as(usize, 1), blocking.calls);
}

test "owned dispatch overload is explicit" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{ .dispatch_capacity = 1 });
    defer client.deinit();
    try client.enqueueEvent("A", 1, "{}");
    try std.testing.expectError(error.QueueFull, client.enqueueEvent("B", 2, "{}"));
}

const HandlerErrorRecord = struct {
    last: ?anyerror = null,

    fn record(context: *anyopaque, err: anyerror) void {
        const self: *HandlerErrorRecord = @ptrCast(@alignCast(context));
        self.last = err;
    }
};

const FailingHandler = struct {
    fn callback(_: *anyopaque, _: gateway.events.Event) anyerror!void {
        return error.HandlerFailed;
    }
};

test "owned dispatch reports handler errors to the sink" {
    var record = HandlerErrorRecord{};
    var client = try Client.init(std.testing.allocator, std.testing.io, .{
        .handler_error = .{ .context = &record, .callback = HandlerErrorRecord.record },
    });
    defer client.deinit();

    var context: u8 = 0;
    _ = try client.on(&context, FailingHandler.callback);
    try client.startDispatch();
    try client.enqueueEvent("FUTURE_EVENT", 1, "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":1,\"d\":{}}");
    client.stopDispatch();
    try std.testing.expectEqual(error.HandlerFailed, record.last.?);
}

test "beginner config validates the token and run rejects REST-only" {
    try std.testing.expectError(
        error.InvalidAuth,
        Client.initFromConfig(std.testing.allocator, std.testing.io, .{ .token = "", .intents = 0 }),
    );

    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();
    try std.testing.expectError(error.RestOnly, client.run(std.testing.allocator));
}

test "client dispatch feeds the owned resource cache" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();

    const event = gateway.dispatch.Event{
        .name = "MESSAGE_CREATE",
        .sequence = 1,
        .payload = "{\"op\":0,\"t\":\"MESSAGE_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"channel_id\":\"2\",\"content\":\"hi\"}}",
    };
    _ = try client.dispatch(std.testing.allocator, event);

    const id = try Snowflake.parse("1");
    try std.testing.expectEqual(cache_mod.Lookup.present, client.managers().messageStatus(id, 0));
    try std.testing.expectEqualStrings("hi", client.managers().message(id).?.content.get().?);
}
