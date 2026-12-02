//! Live Discord voice join probe (manual, environment-driven).
//!
//! This is the first end-to-end VOICE-06 probe: it reads credentials from the
//! process environment, opens REST and the main Gateway, asks to join the
//! configured voice channel, correlates the two voice events, connects the
//! voice websocket, performs UDP discovery and Select Protocol, handles the
//! DAVE control/binary opcodes through the native libdave adapter, sends one
//! canonical Opus silence frame, attempts to receive one packet, and leaves.
//!
//! It never prints or stores the bot token, voice token, voice session ID or
//! transport key. The caller owns the process environment and the Discord
//! application; this binary only reports a sanitized result line.
//!
//! Build with `zig build voice-live -Dlibdave-dir=<dir>`; run once with a
//! wall-clock bound. Default builds never link this file or libdave.

const std = @import("std");
const diszig = @import("diszig");
const voice = diszig.voice;
const dave_native = @import("voice_dave_native");
const net = std.Io.net;
const json = std.json;

const max_dave_version: u16 = 1;
const intents: u64 = (1 << 0) | (1 << 7); // GUILDS | GUILD_VOICE_STATES
const overall_timeout_ms: i64 = 150_000;
const voice_timeout_ms: i64 = 90_000;
const max_message_bytes: usize = 512 * 1024;
const max_dave_payload: usize = 20 * 1024;
const user_agent = "DiscordBot (https://github.com/greyfoundry/diszig, 0.0.0)";
const handshake_headers = "User-Agent: " ++ user_agent;

/// Canonical Opus silence frame; documented for interpolation and used here
/// without linking an encoder. It is still a real Opus payload.
const opus_silence = [_]u8{ 0xF8, 0xFF, 0xFE };

const Result = struct {
    rest: bool = false,
    gateway_ready: bool = false,
    state_update: bool = false,
    server_update: bool = false,
    correlated: bool = false,
    voice_ws: bool = false,
    hello: bool = false,
    udp: bool = false,
    select: bool = false,
    session: bool = false,
    dave_external: bool = false,
    dave_key_package: bool = false,
    dave_proposals: bool = false,
    dave_commit: bool = false,
    dave_welcome: bool = false,
    dave_execute: bool = false,
    dave_ready: bool = false,
    existing_members: bool = false,
    audio_sent: bool = false,
    leave_sent: bool = false,
    received_packets: usize = 0,
    decrypted_packets: usize = 0,
    decrypt_failures: usize = 0,
    dave_version: u16 = 0,
    dave_epoch: u64 = 0,
    mode: []const u8 = "none",
    close_code: ?u16 = null,

    fn complete(self: *const Result) bool {
        return self.rest and
            self.gateway_ready and
            self.correlated and
            self.voice_ws and
            self.hello and
            self.udp and
            self.select and
            self.session and
            self.dave_ready and
            self.audio_sent and
            self.leave_sent;
    }
};

const Watchdog = struct {
    connection: *diszig.gateway.transport.Connection,
    deadline_ms: i64,
    io: std.Io,
    done: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    fired: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,

    fn start(self: *Watchdog) !void {
        self.thread = try std.Thread.spawn(.{}, watch, .{self});
    }

    fn watch(self: *Watchdog) void {
        while (!self.done.load(.acquire)) {
            const now = nowMs(self.io);
            if (now >= self.deadline_ms) {
                self.fired.store(true, .release);
                self.connection.close(4000, "probe deadline");
                return;
            }
            const remaining: u64 = @intCast(self.deadline_ms - now);
            std.Io.sleep(self.io, .fromMilliseconds(@min(remaining, 100)), .awake) catch {};
        }
    }

    fn stop(self: *Watchdog) void {
        self.done.store(true, .release);
        if (self.thread) |thread| {
            thread.join();
            self.thread = null;
        }
    }
};

/// Owns the UDP deadline for platforms (currently Windows std.Io.Threaded) that
/// cannot submit a timed datagram receive. Closing the socket from this thread
/// is the cancellation mechanism; the main thread stops it after every receive.
const UdpWatchdog = struct {
    transport: *voice.udp_transport.Transport,
    deadline_ms: i64,
    io: std.Io,
    done: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    closed: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,

    fn start(self: *UdpWatchdog) !void {
        self.thread = try std.Thread.spawn(.{}, watch, .{self});
    }

    fn watch(self: *UdpWatchdog) void {
        while (!self.done.load(.acquire)) {
            const now = nowMs(self.io);
            if (now >= self.deadline_ms) {
                self.closed.store(true, .release);
                self.transport.socket.close(self.io);
                return;
            }
            const remaining: u64 = @intCast(self.deadline_ms - now);
            std.Io.sleep(self.io, .fromMilliseconds(@min(remaining, 50)), .awake) catch {};
        }
    }

    fn stop(self: *UdpWatchdog) void {
        self.done.store(true, .release);
        if (self.thread) |thread| {
            thread.join();
            self.thread = null;
        }
    }
};

const Dave = struct {
    coordinator: voice.dave_live.Coordinator,
    version: u16 = 0,
    external_ready: bool = false,
    external_applied: bool = false,
    external: [max_dave_payload]u8 = undefined,
    external_len: usize = 0,
    epoch_prepared: bool = false,
    group_applied: bool = false,
    pending_epoch: ?u64 = null,
    pending_epoch_version: u16 = 0,
};

const Probe = struct {
    result: Result = .{},
    allocator: std.mem.Allocator = undefined,
    io: std.Io = undefined,
    guild_id: diszig.Snowflake = undefined,
    channel_id: diszig.Snowflake = undefined,
    self_id: diszig.Snowflake = undefined,
    main_session: ?diszig.gateway.Session = null,
    voice_conn: ?voice.transport.Connection = null,
    udp: ?voice.udp_transport.Transport = null,
    dave: ?Dave = null,
    main_watchdog: ?Watchdog = null,
    voice_watchdog: ?Watchdog = null,
    out: ?*std.Io.Writer = null,
    ssrc: ?u32 = null,
    self_text: [32]u8 = undefined,
    self_text_len: usize = 0,
    remote_user: [32]u8 = @splat(0),
    remote_user_len: usize = 0,
    existing_members: bool = false,

    fn deinit(self: *Probe) void {
        // Stop external readers first so teardown does not race a watchdog.
        if (self.main_watchdog) |*watchdog| watchdog.stop();
        if (self.voice_watchdog) |*watchdog| watchdog.stop();

        if (self.main_session) |*session| {
            var leave_buffer: [192]u8 = undefined;
            const payload = std.fmt.bufPrint(
                &leave_buffer,
                "{{\"op\":4,\"d\":{{\"guild_id\":\"{d}\",\"channel_id\":null,\"self_mute\":true,\"self_deaf\":true}}}}",
                .{self.guild_id.toU64()},
            ) catch null;
            if (payload) |bytes| {
                if (session.connection.sendText(bytes)) |_| {
                    self.result.leave_sent = true;
                } else |_| {}
            }
        }

        if (self.voice_conn) |*connection| {
            connection.close(1000, "probe done");
            connection.deinit();
            self.voice_conn = null;
        }
        if (self.dave) |*dave| {
            dave.coordinator.close();
            self.dave = null;
        }
        if (self.udp) |*udp| {
            udp.close(self.io);
            self.udp = null;
        }
        if (self.main_session) |*session| {
            session.deinit();
            self.main_session = null;
        }
    }

    fn mainConnection(self: *Probe) *diszig.gateway.transport.Connection {
        const session = if (self.main_session) |*value| value else unreachable;
        return &session.connection;
    }

    fn voiceConnection(self: *Probe) *voice.transport.Connection {
        return if (self.voice_conn) |*value| value else unreachable;
    }

    fn remoteUser(self: *const Probe) ?[]const u8 {
        if (self.remote_user_len == 0) return null;
        return self.remote_user[0..self.remote_user_len];
    }

    fn setRemoteUser(self: *Probe, id: []const u8) void {
        if (id.len == 0 or id.len > self.remote_user.len) return;
        @memcpy(self.remote_user[0..id.len], id);
        self.remote_user_len = id.len;
    }
};

pub fn main(init: std.process.Init) !void {
    var stdout_buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const out = &stdout.interface;

    var probe = Probe{
        .allocator = init.arena.allocator(),
        .io = init.io,
        .out = out,
    };

    run(init, out, &probe) catch |err| {
        try out.print("voice-live: error={s}\n", .{@errorName(err)});
    };

    probe.deinit();
    try printResult(out, &probe.result);
    try out.flush();

    if (!probe.result.complete()) std.process.exit(1);
}

fn run(init: std.process.Init, out: *std.Io.Writer, probe: *Probe) !void {
    const env = init.environ_map;
    const allocator = probe.allocator;

    const token = env.get("DISCORD_BOT_TOKEN") orelse return error.MissingBotToken;
    const guild_text = env.get("DISCORD_GUILD_ID") orelse return error.MissingGuildId;
    const channel_text = env.get("DISCORD_VOICE_CHANNEL_ID") orelse return error.MissingChannelId;
    validateTokenShape(token) catch return error.InvalidBotToken;
    probe.guild_id = diszig.Snowflake.parse(guild_text) catch return error.InvalidGuildId;
    probe.channel_id = diszig.Snowflake.parse(channel_text) catch return error.InvalidChannelId;
    if (env.get("DISCORD_SECOND_USER_ID")) |second| {
        const second_id = diszig.Snowflake.parse(second) catch return error.InvalidSecondUserId;
        var id_buffer: [32]u8 = undefined;
        const text = try std.fmt.bufPrint(&id_buffer, "{d}", .{second_id.toU64()});
        probe.setRemoteUser(text);
    }

    try out.print(
        "voice-live: env guild={d} channel={d} second_user={s}\n",
        .{ probe.guild_id.toU64(), probe.channel_id.toU64(), if (probe.remoteUser() != null) "present" else "absent" },
    );

    // REST: GET /gateway/bot proves the token and returns the gateway URL.
    var rest_client = try diszig.rest.Client.init(allocator, init.io, .{
        .auth = .{ .bot = token },
    });
    defer rest_client.deinit();

    var path_buffer: [128]u8 = undefined;
    var gateway_response = diszig.rest.endpoints.discovery.getGatewayBot(&rest_client, &path_buffer) catch return error.RestGatewayRequest;
    defer gateway_response.deinit();
    if (gateway_response.status != 200) return error.RestGatewayStatus;
    const GatewayBody = struct { url: []const u8 };
    const gateway_body = json.parseFromSliceLeaky(GatewayBody, allocator, gateway_response.body, .{
        .ignore_unknown_fields = true,
    }) catch |err| {
        try out.print("voice-live: rest gateway body_len={d} parse={s}\n", .{ gateway_response.body.len, @errorName(err) });
        return error.RestGatewayBody;
    };
    probe.result.rest = true;
    try out.print("voice-live: rest ok gateway_url_len={d}\n", .{gateway_body.url.len});

    var me_path: [64]u8 = undefined;
    var me_response = diszig.rest.endpoints.users.getCurrent(&rest_client, &me_path) catch return error.RestIdentityRequest;
    defer me_response.deinit();
    if (me_response.status != 200) return error.RestIdentityStatus;
    const MeBody = struct { id: []const u8 };
    const me = json.parseFromSliceLeaky(MeBody, allocator, me_response.body, .{
        .ignore_unknown_fields = true,
    }) catch return error.RestIdentityBody;
    probe.self_id = diszig.Snowflake.parse(me.id) catch return error.RestIdentityId;
    try out.print("voice-live: identity user={d}\n", .{probe.self_id.toU64()});

    // Main Gateway websocket from the REST-provided URL.
    var gateway_url_buffer: [512]u8 = undefined;
    const trimmed = std.mem.trimEnd(u8, gateway_body.url, "/");
    const gateway_url_text = if (std.mem.indexOfScalar(u8, trimmed, '?') != null)
        try std.fmt.bufPrint(&gateway_url_buffer, "{s}&v=10&encoding=json", .{trimmed})
    else
        try std.fmt.bufPrint(&gateway_url_buffer, "{s}/?v=10&encoding=json", .{trimmed});
    const gateway_url = try diszig.gateway.Url.parse(gateway_url_text);

    probe.main_session = try diszig.gateway.Session.connect(allocator, init.io, .{
        .transport = .{
            .url = gateway_url,
            .max_message_bytes = max_message_bytes,
            .read_buffer_bytes = 16 * 1024,
            .handshake_timeout_ms = 10_000,
            .compression = .none,
            .extra_handshake_headers = handshake_headers,
        },
        .initial_jitter = 0.0,
    });
    const session = if (probe.main_session) |*value| value else unreachable;

    probe.main_watchdog = .{
        .connection = &session.connection,
        .deadline_ms = nowMs(init.io) + overall_timeout_ms,
        .io = init.io,
    };
    if (probe.main_watchdog) |*watchdog| try watchdog.start();

    try session.startHeartbeat();
    try session.sendIdentify(.{
        .token = token,
        .intents = intents,
        .properties = .{ .os = "windows", .browser = "diszig-live", .device = "diszig-live" },
    });

    try waitForMainReady(probe, out);
    probe.result.gateway_ready = true;

    // Ask the main Gateway to join the configured channel.
    var update_buffer: [192]u8 = undefined;
    const update = try std.fmt.bufPrint(
        &update_buffer,
        "{{\"op\":4,\"d\":{{\"guild_id\":\"{d}\",\"channel_id\":\"{d}\",\"self_mute\":false,\"self_deaf\":false}}}}",
        .{ probe.guild_id.toU64(), probe.channel_id.toU64() },
    );
    try session.connection.sendText(update);
    try out.print("voice-live: voice state update sent\n", .{});

    var session_id: [128]u8 = undefined;
    var session_id_len: usize = 0;
    var voice_token: [512]u8 = undefined;
    var voice_token_len: usize = 0;
    var endpoint: [256]u8 = undefined;
    var endpoint_len: usize = 0;

    var main_arena = std.heap.ArenaAllocator.init(allocator);
    defer main_arena.deinit();

    while (!probe.result.correlated) {
        _ = main_arena.reset(.retain_capacity);
        const detailed = session.nextDetailed() catch |err| {
            if (probe.main_watchdog.?.fired.load(.acquire)) return error.MainGatewayTimeout;
            return err;
        };
        if (detailed.message.kind == .close) {
            probe.result.close_code = detailed.message.close_code;
            return error.MainGatewayClosed;
        }
        if (detailed.message.kind != .text) continue;
        const parsed = detailed.parsed orelse continue;
        if (parsed.kind != .dispatch) continue;

        const MainWire = struct {
            op: i64,
            t: ?[]const u8 = null,
            d: ?json.Value = null,
        };
        const wire = json.parseFromSliceLeaky(MainWire, main_arena.allocator(), detailed.message.data, .{
            .ignore_unknown_fields = true,
        }) catch continue;
        const value = wire.d orelse continue;

        if (std.mem.eql(u8, parsed.name(), "VOICE_STATE_UPDATE")) {
            const State = struct {
                guild_id: []const u8,
                channel_id: ?[]const u8 = null,
                session_id: ?[]const u8 = null,
                user_id: []const u8,
            };
            const state = json.parseFromValueLeaky(State, main_arena.allocator(), value, .{
                .ignore_unknown_fields = true,
            }) catch continue;
            const guild = diszig.Snowflake.parse(state.guild_id) catch continue;
            const user = diszig.Snowflake.parse(state.user_id) catch continue;
            if (guild.toU64() != probe.guild_id.toU64() or user.toU64() != probe.self_id.toU64()) continue;
            if (state.channel_id == null) continue;
            const sid = state.session_id orelse continue;
            if (sid.len == 0 or sid.len > session_id.len) return error.InvalidVoiceSessionId;
            @memcpy(session_id[0..sid.len], sid);
            session_id_len = sid.len;
            probe.result.state_update = true;
            try out.print("voice-live: state update session_len={d}\n", .{sid.len});
        } else if (std.mem.eql(u8, parsed.name(), "VOICE_SERVER_UPDATE")) {
            const Server = struct {
                guild_id: ?[]const u8 = null,
                token: []const u8,
                endpoint: []const u8,
            };
            const server = json.parseFromValueLeaky(Server, main_arena.allocator(), value, .{
                .ignore_unknown_fields = true,
            }) catch continue;
            if (server.guild_id) |server_guild_text| {
                const guild = diszig.Snowflake.parse(server_guild_text) catch continue;
                if (guild.toU64() != probe.guild_id.toU64()) continue;
            }
            if (server.token.len == 0 or server.token.len > voice_token.len) return error.InvalidVoiceToken;
            if (server.endpoint.len == 0 or server.endpoint.len > endpoint.len) return error.InvalidVoiceEndpoint;
            @memcpy(voice_token[0..server.token.len], server.token);
            voice_token_len = server.token.len;
            @memcpy(endpoint[0..server.endpoint.len], server.endpoint);
            endpoint_len = server.endpoint.len;
            probe.result.server_update = true;
            try out.print("voice-live: server update endpoint_len={d}\n", .{server.endpoint.len});
        }

        probe.result.correlated = probe.result.state_update and probe.result.server_update and session_id_len > 0 and voice_token_len > 0 and endpoint_len > 0;
    }
    try out.print("voice-live: correlated session_id_len={d} token_len={d}\n", .{ session_id_len, voice_token_len });
    defer @memset(&voice_token, 0);

    // DAVE backend before the voice socket so Identify can advertise support.
    try createDave(probe, session_id[0..session_id_len]);

    probe.voice_conn = try voice.transport.Connection.connect(allocator, init.io, .{
        .endpoint = endpoint[0..endpoint_len],
        .max_message_bytes = max_message_bytes,
        .read_buffer_bytes = 16 * 1024,
        .handshake_timeout_ms = 10_000,
        .max_dave_version = max_dave_version,
        .extra_handshake_headers = handshake_headers,
    });
    probe.result.voice_ws = true;
    const voice_connection = if (probe.voice_conn) |*value| value else unreachable;
    probe.voice_watchdog = .{
        .connection = &voice_connection.inner,
        .deadline_ms = nowMs(init.io) + voice_timeout_ms,
        .io = init.io,
    };
    if (probe.voice_watchdog) |*watchdog| try watchdog.start();
    try out.print("voice-live: voice websocket connected\n", .{});

    try runVoice(probe, out, session_id[0..session_id_len], voice_token[0..voice_token_len]);

    try out.print(
        "voice-live: joined mode={s} dave_version={d} dave_ready={s} audio_sent={s} recv={d} decrypted={d}\n",
        .{
            probe.result.mode,
            probe.result.dave_version,
            yn(probe.result.dave_ready),
            yn(probe.result.audio_sent),
            probe.result.received_packets,
            probe.result.decrypted_packets,
        },
    );
}

fn validateTokenShape(token: []const u8) !void {
    if (token.len == 0 or token.len > 512) return error.InvalidBotToken;
    for (token) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '.' or c == '_' or c == '-')) return error.InvalidBotToken;
    }
}

fn waitForMainReady(probe: *Probe, out: *std.Io.Writer) !void {
    const session = if (probe.main_session) |*value| value else unreachable;
    var arena = std.heap.ArenaAllocator.init(probe.allocator);
    defer arena.deinit();
    while (true) {
        _ = arena.reset(.retain_capacity);
        const detailed = session.nextDetailed() catch |err| {
            if (probe.main_watchdog.?.fired.load(.acquire)) return error.MainGatewayTimeout;
            return err;
        };
        if (detailed.message.kind == .close) {
            probe.result.close_code = detailed.message.close_code;
            return error.MainGatewayClosed;
        }
        if (detailed.message.kind != .text) continue;
        const parsed = detailed.parsed orelse continue;
        if (parsed.event == .ready) {
            // The READY payload is only used as a readiness signal; the bot
            // identity came from REST so no large cached object is needed.
            try out.print("voice-live: main gateway ready\n", .{});
            return;
        }
        if (parsed.kind == .dispatch or parsed.kind == .heartbeat or parsed.kind == .heartbeat_ack) continue;
        if (parsed.kind == .invalid_session or parsed.kind == .reconnect) return error.MainGatewaySessionInvalid;
    }
}

fn createDave(probe: *Probe, session_id: []const u8) !void {
    dave_native.silenceLogs();
    probe.self_text_len = (std.fmt.bufPrint(&probe.self_text, "{d}", .{probe.self_id.toU64()}) catch return error.InvalidIdentity).len;
    const backend = dave_native.createBackend(probe.allocator, .{
        .version = max_dave_version,
        .group_id = probe.channel_id.toU64(),
        .self_user_id = probe.self_text[0..probe.self_text_len],
        .auth_session_id = session_id,
    }) catch return error.DaveBackendUnavailable;
    const coordinator = voice.dave_live.Coordinator.init(backend, max_dave_version) catch |err| {
        backend.close();
        return err;
    };
    probe.dave = .{
        .coordinator = coordinator,
        .version = 0,
        .external_ready = false,
        .external_applied = false,
        .external_len = 0,
        .epoch_prepared = false,
        .group_applied = false,
        .pending_epoch = null,
        .pending_epoch_version = 0,
    };
}

fn runVoice(probe: *Probe, out: *std.Io.Writer, session_id: []const u8, voice_token: []const u8) !void {
    const connection = probe.voiceConnection();
    var arena = std.heap.ArenaAllocator.init(probe.allocator);
    defer arena.deinit();

    var hello_interval_ms: u32 = 0;
    var next_heartbeat_ms: i64 = 0;
    var last_seq: ?i64 = null;
    var ready_seen = false;
    var select_sent = false;
    var speaking_sent = false;

    // Voice Hello must be the first payload.
    while (true) {
        _ = arena.reset(.retain_capacity);
        const message = nextVoice(probe, connection) catch |err| return err;
        if (message.kind == .close) {
            probe.result.close_code = message.close_code;
            return error.VoiceClosed;
        }
        if (message.kind == .binary) {
            try handleDaveBinary(probe, message.data);
            continue;
        }
        if (message.kind != .text) continue;
        const envelope = try parseVoiceEnvelope(arena.allocator(), message.data);
        if (envelope.seq) |seq| last_seq = seq;
        if (envelope.op != @backingInt(voice.gateway.Opcode.hello)) {
            try handleVoiceText(probe, arena.allocator(), message.data, envelope.op, &ready_seen, &select_sent);
            continue;
        }
        const hello = voice.gateway.parsePayload(
            voice.gateway.Hello,
            arena.allocator(),
            message.data,
            .hello,
            max_message_bytes,
        ) catch |err| {
            try out.print("voice-live: hello parse error={s}\n", .{@errorName(err)});
            return error.InvalidVoiceHello;
        };
        hello_interval_ms = hello.heartbeat_interval;
        next_heartbeat_ms = nowMs(probe.io) + hello_interval_ms;
        probe.result.hello = true;
        try out.print("voice-live: voice hello interval_ms={d} v={d}\n", .{ hello.heartbeat_interval, hello.v });
        break;
    }

    // Voice Identify with DAVE support advertised.
    var identify_buffer: [1024]u8 = undefined;
    defer @memset(&identify_buffer, 0);
    const identify = try voice.gateway.writeIdentify(&identify_buffer, .{
        .server_id = probe.guild_id,
        .user_id = probe.self_id,
        .session_id = session_id,
        .token = voice_token,
        .max_dave_protocol_version = max_dave_version,
    });
    try connection.sendText(identify);

    while (true) {
        try maybeVoiceHeartbeat(probe, connection, hello_interval_ms, &next_heartbeat_ms, last_seq);
        _ = arena.reset(.retain_capacity);
        const message = nextVoice(probe, connection) catch |err| return err;
        if (message.kind == .close) {
            probe.result.close_code = message.close_code;
            return error.VoiceClosed;
        }
        if (message.kind == .binary) {
            const header = voice.gateway.parseBinaryHeader(message.data) catch continue;
            if (header.sequence) |seq| last_seq = seq;
            try handleDaveBinary(probe, message.data);
            try maybeFinishMedia(probe, connection, &speaking_sent);
            continue;
        }
        if (message.kind != .text) continue;

        const envelope = try parseVoiceEnvelope(arena.allocator(), message.data);
        if (envelope.seq) |seq| last_seq = seq;
        try handleVoiceText(
            probe,
            arena.allocator(),
            message.data,
            envelope.op,
            &ready_seen,
            &select_sent,
        );
        try maybeFinishMedia(probe, connection, &speaking_sent);
        if (probe.result.audio_sent) break;
    }

    // Best-effort receive path after sending. Bounded by UDP receive timeouts.
    try receiveAudio(probe, connection, hello_interval_ms, &next_heartbeat_ms, last_seq);
}

fn nextVoice(probe: *Probe, connection: *voice.transport.Connection) !voice.transport.Message {
    return connection.next() catch |err| {
        if (probe.voice_watchdog) |*watchdog| {
            if (watchdog.fired.load(.acquire)) return error.VoiceTimeout;
        }
        return err;
    };
}

fn parseVoiceEnvelope(allocator: std.mem.Allocator, text: []const u8) !struct { op: u8, seq: ?i64 } {
    const Wire = struct { op: u8, seq: ?i64 = null };
    const parsed = try json.parseFromSliceLeaky(Wire, allocator, text, .{ .ignore_unknown_fields = true });
    return .{ .op = parsed.op, .seq = parsed.seq };
}

fn handleVoiceText(
    probe: *Probe,
    allocator: std.mem.Allocator,
    text: []const u8,
    op: u8,
    ready_seen: *bool,
    select_sent: *bool,
) !void {
    switch (op) {
        @backingInt(voice.gateway.Opcode.ready) => {
            if (ready_seen.*) return;
            ready_seen.* = true;
            const ready = try voice.gateway.parsePayload(
                voice.gateway.Ready,
                allocator,
                text,
                .ready,
                max_message_bytes,
            );
            const mode = voice.gateway.selectEncryption(ready.modes) catch return error.NoSupportedEncryptionMode;
            probe.result.mode = mode.wire();
            probe.result.udp = false;
            probe.result.select = false;
            probe.ssrc = ready.ssrc;

            const server = try parseVoiceAddress(ready.ip, ready.port);
            if (probe.udp == null) {
                probe.udp = try voice.udp_transport.Transport.init(probe.io, .{
                    .bind_address = try net.IpAddress.parseIp4("0.0.0.0", 0),
                    .max_packet_bytes = 1500,
                    .receive_timeout_ms = 1000,
                });
            }
            const udp = if (probe.udp) |*value| value else unreachable;

            var request_buffer: [voice.udp.packet_len]u8 = undefined;
            var response_buffer: [voice.udp.packet_len]u8 = undefined;
            const discovery = try discoverUdp(
                probe,
                udp,
                server,
                ready.ssrc,
                &request_buffer,
                &response_buffer,
            );
            probe.result.udp = true;
            var local_buffer: [96]u8 = undefined;
            const local = std.fmt.bufPrint(&local_buffer, "{s}:{d}", .{ discovery.address, discovery.port }) catch "?";
            try stdoutPrint(probe, "voice-live: udp discovered local={s}\n", .{local});

            var select_buffer: [1024]u8 = undefined;
            const select = try voice.gateway.writeSelectProtocol(&select_buffer, .{
                .address = discovery.address,
                .port = discovery.port,
                .mode = mode,
            });
            try probe.voiceConnection().sendText(select);
            select_sent.* = true;
            probe.result.select = true;
            try stdoutPrint(probe, "voice-live: select protocol mode={s}\n", .{mode.wire()});
        },
        @backingInt(voice.gateway.Opcode.session_description) => {
            const description = try voice.gateway.parsePayload(
                voice.gateway.SessionDescription,
                allocator,
                text,
                .session_description,
                max_message_bytes,
            );
            if (description.secret_key.len != 32) return error.InvalidTransportKey;
            probe.result.session = true;
            probe.result.mode = description.mode.wire();
            probe.result.dave_version = description.dave_protocol_version orelse 0;

            var key: [32]u8 = undefined;
            @memcpy(&key, description.secret_key);
            defer @memset(&key, 0);
            const ready = if (probe.udp) |*udp| udp else return error.MissingUdpTransport;
            const ssrc = voiceSsrc(probe) orelse return error.MissingSsrc;
            ready.setSession(ssrc, description.mode, key);

            if (probe.dave) |*dave| {
                dave.version = probe.result.dave_version;
                try applyExternalSender(probe);
            }
            try stdoutPrint(
                probe,
                "voice-live: session description mode={s} key=32 dave_version={d}\n",
                .{ description.mode.wire(), probe.result.dave_version },
            );
        },
        @backingInt(voice.gateway.Opcode.heartbeat_ack) => {},
        @backingInt(voice.gateway.Opcode.clients_connect) => {
            const Connect = struct {
                op: u8,
                d: struct { user_ids: []const []const u8 },
            };
            const parsed = json.parseFromSliceLeaky(Connect, allocator, text, .{
                .ignore_unknown_fields = true,
            }) catch return;
            for (parsed.d.user_ids) |user_id| {
                const user = diszig.Snowflake.parse(user_id) catch continue;
                if (user.toU64() == probe.self_id.toU64()) continue;
                probe.setRemoteUser(user_id);
                if (probe.dave) |*dave| {
                    if (dave.coordinator.backend) |backend| {
                        dave_native.addRecognizedUser(backend, user_id) catch {};
                    }
                }
            }
            try stdoutPrint(probe, "voice-live: clients connect count={d}\n", .{parsed.d.user_ids.len});
            if (parsed.d.user_ids.len > 0) probe.existing_members = true;
        },
        @backingInt(voice.gateway.Opcode.speaking) => {
            const Speaking = struct {
                op: u8,
                d: struct {
                    user_id: ?[]const u8 = null,
                    ssrc: ?u32 = null,
                    speaking: ?u8 = null,
                },
            };
            const parsed = json.parseFromSliceLeaky(Speaking, allocator, text, .{
                .ignore_unknown_fields = true,
            }) catch return;
            if (parsed.d.user_id) |user_id| {
                const user = diszig.Snowflake.parse(user_id) catch return;
                if (user.toU64() == probe.self_id.toU64()) return;
                probe.setRemoteUser(user_id);
            }
        },
        @backingInt(voice.gateway.Opcode.dave_prepare_transition) => {
            const Prepare = struct {
                op: u8,
                d: struct { protocol_version: u16, transition_id: u16 },
            };
            const parsed = json.parseFromSliceLeaky(Prepare, allocator, text, .{
                .ignore_unknown_fields = true,
            }) catch return error.InvalidDaveControl;
            const dave = if (probe.dave) |*value| value else return error.DaveUnavailable;
            const action = dave.coordinator.onPrepareTransition(parsed.d.transition_id, parsed.d.protocol_version) catch return error.DaveTransitionRejected;
            switch (action) {
                .send_transition_ready => |id| try sendDaveTransitionReady(probe, id),
                .applied_transition => {},
                else => {},
            }
        },
        @backingInt(voice.gateway.Opcode.dave_execute_transition) => {
            const Execute = struct {
                op: u8,
                d: struct { transition_id: u16 },
            };
            const parsed = json.parseFromSliceLeaky(Execute, allocator, text, .{
                .ignore_unknown_fields = true,
            }) catch return error.InvalidDaveControl;
            const dave = if (probe.dave) |*value| value else return error.DaveUnavailable;
            const action = dave.coordinator.onExecuteTransition(parsed.d.transition_id) catch return error.DaveExecuteRejected;
            switch (action) {
                .applied_epoch => |epoch| {
                    probe.result.dave_epoch = epoch;
                    probe.result.dave_execute = true;
                    probe.result.dave_ready = dave.coordinator.mediaReady();
                    try stdoutPrint(probe, "voice-live: dave execute epoch={d} media_ready={s}\n", .{ epoch, yn(probe.result.dave_ready) });
                },
                .applied_transition => |id| {
                    probe.result.dave_execute = true;
                    try stdoutPrint(probe, "voice-live: dave transition id={d}\n", .{id});
                },
                else => {},
            }
        },
        @backingInt(voice.gateway.Opcode.dave_prepare_epoch) => {
            const Prepare = struct {
                op: u8,
                d: struct { epoch: u64, protocol_version: u16 },
            };
            const parsed = json.parseFromSliceLeaky(Prepare, allocator, text, .{
                .ignore_unknown_fields = true,
            }) catch return error.InvalidDaveControl;
            const dave = if (probe.dave) |*value| value else return error.DaveUnavailable;
            if (parsed.d.epoch != 1) {
                // Version changes for an existing group do not create a key
                // package; this probe only implements the initial group.
                try stdoutPrint(probe, "voice-live: dave prepare epoch={d} unsupported-existing-group\n", .{parsed.d.epoch});
                return;
            }
            if (dave.epoch_prepared) return;
            if (!dave.external_applied) {
                dave.pending_epoch = parsed.d.epoch;
                dave.pending_epoch_version = parsed.d.protocol_version;
                return;
            }
            const action = try dave.coordinator.onPrepareEpoch(parsed.d.epoch, parsed.d.protocol_version);
            switch (action) {
                .send_key_package => |bytes| {
                    try sendDaveBinary(probe, .dave_mls_key_package, bytes);
                    dave.epoch_prepared = true;
                    probe.result.dave_key_package = true;
                    try stdoutPrint(probe, "voice-live: dave key package bytes={d}\n", .{bytes.len});
                },
                else => {},
            }
        },
        else => {},
    }
}

fn handleDaveBinary(probe: *Probe, frame: []const u8) !void {
    const header = voice.gateway.parseBinaryHeader(frame) catch return error.InvalidDaveFrame;
    const dave = if (probe.dave) |*value| value else return error.DaveUnavailable;
    switch (header.opcode) {
        .dave_mls_external_sender => {
            if (header.payload.len == 0 or header.payload.len > dave.external.len) return error.InvalidDaveExternalSender;
            @memcpy(dave.external[0..header.payload.len], header.payload);
            dave.external_len = header.payload.len;
            dave.external_ready = true;
            probe.result.dave_external = true;
            try stdoutPrint(probe, "voice-live: dave external sender bytes={d}\n", .{header.payload.len});
            try applyExternalSender(probe);
        },
        .dave_mls_proposals => {
            probe.result.dave_proposals = true;
            if (!dave.epoch_prepared) return;
            // If someone was already in the call, they own the initial group
            // commit. Committing here races the existing member and Discord
            // will not execute the transition. Wait for announce/welcome.
            if (probe.existing_members) {
                try stdoutPrint(probe, "voice-live: waiting for existing member commit\n", .{});
                return;
            }
            const action = dave.coordinator.onProposals(header.payload) catch return error.DaveProposalsRejected;
            switch (action) {
                .send_commit_welcome => |bytes| {
                    try sendDaveBinary(probe, .dave_mls_commit_welcome, bytes);
                    probe.result.dave_commit = true;
                    try stdoutPrint(probe, "voice-live: dave commit welcome bytes={d}\n", .{bytes.len});
                },
                else => {},
            }
        },
        .dave_mls_announce_commit_transition => {
            if (header.payload.len < 2) return error.InvalidDaveFrame;
            const transition_id = std.mem.readInt(u16, header.payload[0..2], .big);
            const commit = header.payload[2..];
            const action = dave.coordinator.onCommit(transition_id, commit) catch return error.DaveCommitRejected;
            dave.group_applied = true;
            switch (action) {
                .send_transition_ready => |id| if (id != 0) try sendDaveTransitionReady(probe, id),
                .recreate_group_and_send_invalid_commit => |id| try sendDaveInvalidCommit(probe, id),
                else => {},
            }
            if (transition_id == 0) {
                _ = dave.coordinator.onExecuteTransition(0) catch {};
                probe.result.dave_ready = dave.coordinator.mediaReady();
            }
            try stdoutPrint(probe, "voice-live: dave commit applied transition={d} bytes={d}\n", .{ transition_id, commit.len });
        },
        .dave_mls_welcome => {
            if (header.payload.len < 2) return error.InvalidDaveFrame;
            const transition_id = std.mem.readInt(u16, header.payload[0..2], .big);
            const welcome = header.payload[2..];
            const action = dave.coordinator.onWelcome(transition_id, welcome) catch return error.DaveWelcomeRejected;
            dave.group_applied = true;
            probe.result.dave_welcome = true;
            switch (action) {
                .recreate_group_and_send_invalid_commit => |id| try sendDaveInvalidCommit(probe, id),
                else => {},
            }
            // Transition ID 0 is the initial group: it executes locally and must
            // NOT be acknowledged with opcode 23 (discord.js/DAVE reference).
            if (transition_id == 0) {
                _ = dave.coordinator.onExecuteTransition(0) catch {};
                probe.result.dave_ready = dave.coordinator.mediaReady();
            } else {
                try sendDaveTransitionReady(probe, transition_id);
            }
            try stdoutPrint(probe, "voice-live: dave welcome applied transition={d} bytes={d}\n", .{ transition_id, welcome.len });
        },
        else => {},
    }
}

fn applyExternalSender(probe: *Probe) !void {
    const dave = if (probe.dave) |*value| value else return;
    if (!dave.external_ready or dave.external_applied or dave.version == 0) return;
    _ = dave.coordinator.onExternalSender(dave.version, dave.external[0..dave.external_len]) catch return error.DaveExternalSenderRejected;
    dave.external_applied = true;

    if (dave.epoch_prepared) return;

    const epoch = dave.pending_epoch orelse 1;
    const version = if (dave.pending_epoch != null) dave.pending_epoch_version else dave.version;
    dave.pending_epoch = null;
    const action = dave.coordinator.onPrepareEpoch(epoch, version) catch return error.DavePrepareEpochRejected;
    switch (action) {
        .send_key_package => |bytes| {
            try sendDaveBinary(probe, .dave_mls_key_package, bytes);
            dave.epoch_prepared = true;
            probe.result.dave_key_package = true;
            try stdoutPrint(probe, "voice-live: dave key package bytes={d}\n", .{bytes.len});
        },
        else => {},
    }
}

fn sendDaveBinary(probe: *Probe, opcode: voice.gateway.Opcode, payload: []const u8) !void {
    try stdoutPrint(probe, "voice-live: send binary opcode={d} bytes={d}\n", .{ @backingInt(opcode), payload.len });
    var frame_buffer: [max_dave_payload + 1]u8 = undefined;
    const frame = try voice.gateway.writeBinaryMessage(&frame_buffer, opcode, payload);
    try probe.voiceConnection().sendBinary(frame);
}

fn sendDaveTransitionReady(probe: *Probe, transition_id: u16) !void {
    var buffer: [96]u8 = undefined;
    const payload = try voice.transitions.writeTransitionReady(&buffer, .{ .transition_id = transition_id });
    try probe.voiceConnection().sendText(payload);
    if (probe.dave) |*dave| probe.result.dave_ready = dave.coordinator.mediaReady();
    try stdoutPrint(probe, "voice-live: dave transition ready id={d}\n", .{transition_id});
}

fn sendDaveInvalidCommit(probe: *Probe, transition_id: u16) !void {
    var buffer: [96]u8 = undefined;
    const payload = try voice.transitions.writeInvalidCommitWelcome(&buffer, .{ .transition_id = transition_id });
    try probe.voiceConnection().sendText(payload);
    try stdoutPrint(probe, "voice-live: dave invalid commit id={d}\n", .{transition_id});
}

fn maybeVoiceHeartbeat(
    probe: *Probe,
    connection: *voice.transport.Connection,
    interval_ms: u32,
    next_heartbeat_ms: *i64,
    last_seq: ?i64,
) !void {
    if (interval_ms == 0) return;
    const now = nowMs(probe.io);
    if (now < next_heartbeat_ms.*) return;
    var buffer: [128]u8 = undefined;
    const payload = try voice.gateway.writeHeartbeat(&buffer, .{
        .version = 8,
        .nonce = now,
        .seq_ack = last_seq,
    });
    try connection.sendText(payload);
    next_heartbeat_ms.* = now + interval_ms;
}

fn maybeFinishMedia(probe: *Probe, connection: *voice.transport.Connection, speaking_sent: *bool) !void {
    if (probe.result.audio_sent) return;
    const dave = if (probe.dave) |*value| value else return;
    if (!dave.coordinator.mediaReady()) return;

    probe.result.dave_ready = true;
    const ssrc = voiceSsrc(probe) orelse return error.MissingSsrc;
    if (!speaking_sent.*) {
        var speaking_buffer: [128]u8 = undefined;
        const payload = try voice.gateway.writeSpeaking(&speaking_buffer, .{
            .speaking = 1,
            .delay = 0,
            .ssrc = ssrc,
        });
        try connection.sendText(payload);
        speaking_sent.* = true;
    }

    const udp = if (probe.udp) |*value| value else return error.MissingUdpTransport;
    var dave_buffer: [256]u8 = undefined;
    const encrypted = try dave.coordinator.encryptFrame(&dave_buffer, ssrc, &opus_silence);
    var rtp_buffer: [256]u8 = undefined;
    try udp.sendAudio(probe.io, encrypted, &rtp_buffer);
    probe.result.audio_sent = true;
    try stdoutPrint(
        probe,
        "voice-live: audio encrypted and sent opus={d} dave={d} rtp={d}\n",
        .{ opus_silence.len, encrypted.len, voice.rtp.encryptedSize(encrypted.len) },
    );
}

fn receiveAudio(
    probe: *Probe,
    connection: *voice.transport.Connection,
    interval_ms: u32,
    next_heartbeat_ms: *i64,
    last_seq: ?i64,
) !void {
    const udp = if (probe.udp) |*value| value else return;
    const dave = if (probe.dave) |*value| value else return;
    var packet_buffer: [1500]u8 = undefined;
    var plain_buffer: [1400]u8 = undefined;
    var dave_buffer: [1400]u8 = undefined;

    const deadline = nowMs(probe.io) + 20_000;
    while (nowMs(probe.io) < deadline) {
        try maybeVoiceHeartbeat(probe, connection, interval_ms, next_heartbeat_ms, last_seq);
        const message = udp.socket.receiveTimeout(probe.io, &packet_buffer, 1000) catch continue;
        const source_port = switch (message.from) {
            .ip4 => |addr| addr.port,
            .ip6 => |addr| addr.port,
        };
        try stdoutPrint(probe, "voice-live: udp source={s} port={d} len={d}\n", .{
            @tagName(message.from),
            source_port,
            message.data.len,
        });
        probe.result.received_packets += 1;
        const frame = udp.cipher.decrypt(&plain_buffer, message.data) catch {
            probe.result.decrypt_failures += 1;
            continue;
        };
        const remote = probe.remoteUser() orelse continue;
        const decrypted = dave.coordinator.decryptFrame(&dave_buffer, remote, frame) catch {
            probe.result.decrypt_failures += 1;
            continue;
        };
        probe.result.decrypted_packets += 1;
        try stdoutPrint(probe, "voice-live: received dave frame bytes={d}\n", .{decrypted.len});
    }
}

fn voiceSsrc(probe: *Probe) ?u32 {
    return probe.ssrc;
}

fn discoverUdp(
    probe: *Probe,
    udp: *voice.udp_transport.Transport,
    server: net.IpAddress,
    ssrc: u32,
    request_buffer: []u8,
    response_buffer: []u8,
) !voice.udp.Discovery {
    udp.server = server;
    udp.ssrc = ssrc;
    const request = try voice.udp.writeRequest(request_buffer, ssrc);
    try udp.socket.send(probe.io, &server, request);

    var watchdog = UdpWatchdog{
        .transport = udp,
        .deadline_ms = nowMs(probe.io) + 20000,
        .io = probe.io,
    };
    try watchdog.start();

    var attempts: u8 = 0;
    while (attempts < 4) : (attempts += 1) {
        const message = udp.socket.receiveBlocking(probe.io, response_buffer) catch |err| {
            watchdog.stop();
            if (watchdog.closed.load(.acquire)) {
                udp.cipher.deinit();
                probe.udp = null;
                return error.UdpDiscoveryTimeout;
            }
            return err;
        };
        if (voice.udp.parseResponse(message.data, ssrc)) |discovery| {
            watchdog.stop();
            return discovery;
        } else |_| continue;
    }
    watchdog.stop();
    return error.UdpDiscoveryRejected;
}

fn parseVoiceAddress(text: []const u8, port: u16) !net.IpAddress {
    return net.IpAddress.parseIp4(text, port) catch return net.IpAddress.parseIp6(text, port);
}

fn stdoutPrint(probe: *Probe, comptime format: []const u8, args: anytype) !void {
    const writer = probe.out orelse return;
    try writer.print(format, args);
}

fn nowMs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).nanoseconds, std.time.ns_per_ms));
}

fn yn(value: bool) []const u8 {
    return if (value) "yes" else "no";
}

fn printResult(out: *std.Io.Writer, result: *const Result) !void {
    try out.print(
        "voice-live: result rest={s} gateway={s} correlated={s} voice_ws={s} hello={s} udp={s} select={s} session={s} dave_ext={s} dave_key={s} dave_proposals={s} dave_commit={s} dave_welcome={s} dave_execute={s} dave_ready={s} audio={s} recv={d} decrypted={d} leave={s} mode={s} dave_version={d} epoch={d} close={?d} ok={s}\n",
        .{
            yn(result.rest),
            yn(result.gateway_ready),
            yn(result.correlated),
            yn(result.voice_ws),
            yn(result.hello),
            yn(result.udp),
            yn(result.select),
            yn(result.session),
            yn(result.dave_external),
            yn(result.dave_key_package),
            yn(result.dave_proposals),
            yn(result.dave_commit),
            yn(result.dave_welcome),
            yn(result.dave_execute),
            yn(result.dave_ready),
            yn(result.audio_sent),
            result.received_packets,
            result.decrypted_packets,
            yn(result.leave_sent),
            result.mode,
            result.dave_version,
            result.dave_epoch,
            result.close_code,
            yn(result.complete()),
        },
    );
}
