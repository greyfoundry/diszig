//! Advanced client configuration in one program: beginner `Config`, full
//! `Options`, REST-only versus Gateway values, bounded manager caches, a
//! caller-owned allocator/Io, and a durable `FileStore` journal in a temporary
//! directory.
//!
//! No network request is made. A real Gateway client would set
//! `.gateway = gateway_options`, and `Client.init` would connect; this example
//! keeps `.gateway = null` and inspects the option value instead. The
//! `FileStore` is created and immediately released, so it only proves path and
//! cleanup behaviour.

const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    var stdout_buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const out = &stdout.interface;

    // Caller-owned allocator and Io. Both outlive the client and every module;
    // `Client.deinit` releases owned resources but never frees the allocator or
    // closes the Io implementation. `DebugAllocator` is used here to prove the
    // example releases everything it allocates.
    var debug_allocator = std.heap.DebugAllocator(.{}){};
    const allocator = debug_allocator.allocator();

    const token = "token-read-from-the-environment";
    const config = diszig.client.client.Config{
        .token = token,
        .intents = diszig.intents.guilds | diszig.intents.guild_messages,
        .allow_privileged = false,
    };

    const gateway_options = diszig.client.GatewayOptions{
        .url = config.gateway_url,
        .identify = .{
            .token = config.token,
            .intents = config.intents,
            .allow_privileged = config.allow_privileged,
        },
        .compression = .zlib_stream,
        .max_payload_bytes = 1024 * 1024,
        .handshake_timeout_ms = 5_000,
        .initial_jitter = 0.1,
        .start_heartbeat = true,
    };

    const options = diszig.client.Options{
        .rest = .{
            .api_version = .v10,
            .max_response_bytes = 2 * 1024 * 1024,
            .max_redirects = 2,
            .max_pending_requests = 16,
            .max_admission_wait_ms = 10_000,
        },
        // Null keeps the facade REST-only. Setting `.gateway = gateway_options`
        // would make `Client.init` open a WebSocket session.
        .gateway = null,
        .shard_id = 0,
        .shard_total = 1,
        .max_event_bytes = 512 * 1024,
        .dispatch_capacity = 64,
        .managers = .{
            .users = 32,
            .guilds = 8,
            .channels = 64,
            .members = 128,
            .messages = 16,
            .roles = 32,
            .ttl_ms = 30_000,
            .cache_enabled = true,
        },
    };

    {
        var client = try diszig.client.Client.init(allocator, init.io, options);
        defer client.deinit();

        try out.print(
            "config-intents={d} gateway-url-set={any} gateway-configured={any} compression={s} rest-only={any} api={s}\n",
            .{
                config.intents,
                config.gateway_url.len != 0,
                options.gateway != null,
                @tagName(gateway_options.compression),
                client.isRestOnly(),
                client.rest.apiVersion().path(),
            },
        );
        try out.print(
            "cache users={d} guilds={d} channels={d} members={d} messages={d} roles={d} ttl_ms={any} enabled={any}\n",
            .{
                client.managers().users.capacity(),
                client.managers().guilds.capacity(),
                client.managers().channels.capacity(),
                client.managers().members.capacity(),
                client.managers().messages.capacity(),
                client.managers().roles.capacity(),
                options.managers.ttl_ms,
                options.managers.cache_enabled,
            },
        );
    }

    // Durable single-worker journal under a temporary directory. The directory
    // handle stays open for the store's lifetime; `FileStore` never closes it,
    // and `deinit` releases only the journal and its in-memory entries.
    var temp_path_buffer: [160]u8 = undefined;
    const now_ns = std.Io.Timestamp.now(init.io, .real).nanoseconds;
    const temp_path = try std.fmt.bufPrint(
        &temp_path_buffer,
        ".local/tmp/advanced-config-{d}",
        .{now_ns},
    );
    const cwd = std.Io.Dir.cwd();
    {
        var temp_dir = try cwd.createDirPathOpen(init.io, temp_path, .{});
        defer {
            temp_dir.close(init.io);
            cwd.deleteTree(init.io, temp_path) catch {};
        }

        var store = try diszig.client.store.FileStore.init(allocator, init.io, "journal.bin", .{
            .dir = temp_dir,
            .capacity = 8,
            .max_key_bytes = 64,
            .max_value_bytes = 256,
            .max_journal_bytes = 4096,
            .fsync = .never,
        });
        defer store.deinit();

        try out.print(
            "filestore-path={s}/journal.bin bytes={d} live-entries=0\n",
            .{ temp_path, store.end_offset },
        );
    }

    const check = debug_allocator.deinit();
    try out.print("allocator=DebugAllocator io=std.process.Init leaked={any}\n", .{check});
    try out.flush();
    if (check == .leak) return error.LeakDetected;
}
