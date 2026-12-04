//! Independently usable Discord REST client transport.
//!
//! This module does not require Gateway, client, builders or voice. It uses
//! `std.http.Client` with bounded bodies, explicit redirects and credential
//! separation.

const std = @import("std");
const transport = @import("transport.zig");
const rest_errors = @import("errors.zig");
const retry = @import("retry.zig");
const limiter = @import("limiter.zig");
const protocol = @import("protocol");

pub const Auth = transport.Auth;

pub const Options = struct {
    /// Explicit REST version. Defaults to v10; no downgrade or fallback occurs.
    api_version: protocol.ApiVersion = .default,
    /// Testing/embedding override. When null, the version base URL is used.
    base_url: ?[]const u8 = null,
    auth: Auth = .none,
    /// Takes ownership when supplied; the client frees the bundle in deinit.
    ca_bundle: ?std.crypto.Certificate.Bundle = null,
    max_response_bytes: usize = 8 * 1024 * 1024,
    max_redirects: u8 = 3,
    /// Bounded number of requests waiting on admission.
    max_pending_requests: usize = 64,
    /// Upper bound for waiting on learned buckets in `send` (non-retry) calls.
    max_admission_wait_ms: u64 = 30_000,
    /// Discord rejects bot requests without a recognisable User-Agent (40333).
    /// The slice is borrowed for the client lifetime.
    user_agent: []const u8 = "DiscordBot (https://github.com/greyfoundry/diszig, 0.1.0-beta.1)",
};

pub const RequestOptions = struct {
    body: ?[]const u8 = null,
    extra_headers: []const std.http.Header = &.{},
    max_response_bytes: ?usize = null,
};

pub const Response = struct {
    status: u16,
    body: []u8,
    allocator: std.mem.Allocator,
    rate: RateInfo = .{},

    pub fn deinit(self: *Response) void {
        self.allocator.free(self.body);
        self.* = undefined;
    }
};

/// Bounded copy of the rate-limit response fields the scheduler consumes.
pub const RateInfo = struct {
    bucket: [limiter.max_bucket_id]u8 = undefined,
    bucket_len: usize = 0,
    limit: ?u32 = null,
    remaining: ?u32 = null,
    reset_after_ms: ?u64 = null,
    retry_after_ms: ?u64 = null,
    global: bool = false,
    status: u16 = 200,

    pub fn info(self: *const RateInfo) limiter.ResponseInfo {
        return .{
            .bucket_id = if (self.bucket_len > 0) self.bucket[0..self.bucket_len] else null,
            .limit = self.limit,
            .remaining = self.remaining,
            .reset_after_ms = self.reset_after_ms,
            .retry_after_ms = self.retry_after_ms,
            .global = self.global,
            .status = self.status,
        };
    }
};

pub const Error = error{
    BaseUrlTooLong,
    AuthTooLong,
    InvalidAuth,
    InvalidUserAgent,
    CrossOriginRedirect,
    RedirectRequiresResend,
    TooManyRedirects,
    TransportReadFailed,
    UnsupportedContentEncoding,
    InvalidPendingCapacity,
    RateLimitQueueFull,
    RateLimitStateFull,
    RateLimited,
    DeadlineExceeded,
    RouteKeyTooLong,
};

pub const Client = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    http: std.http.Client,
    api_version: protocol.ApiVersion,
    base_url: [256]u8 = undefined,
    base_url_len: usize = 0,
    auth_buffer: [256]u8 = undefined,
    auth_len: usize = 0,
    max_response_bytes: usize,
    max_redirects: u8,
    user_agent: []const u8,
    limiter: limiter.Limiter,
    max_admission_wait_ms: u64,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, options: Options) !Client {
        var self = Client{
            .allocator = allocator,
            .io = io,
            .http = .{
                .allocator = allocator,
                .io = io,
                .read_buffer_size = 16 * 1024,
            },
            .api_version = options.api_version,
            .max_response_bytes = options.max_response_bytes,
            .max_redirects = options.max_redirects,
            .user_agent = options.user_agent,
            .limiter = limiter.Limiter.init(options.max_pending_requests),
            .max_admission_wait_ms = options.max_admission_wait_ms,
        };

        if (options.max_pending_requests == 0) return error.InvalidPendingCapacity;

        if (options.user_agent.len == 0 or options.user_agent.len > 256) return error.InvalidUserAgent;
        for (options.user_agent) |c| {
            if (c == '\r' or c == '\n' or c == 0) return error.InvalidUserAgent;
        }

        const base_url = options.base_url orelse options.api_version.baseUrl();
        if (base_url.len > self.base_url.len) return error.BaseUrlTooLong;
        @memcpy(self.base_url[0..base_url.len], base_url);
        self.base_url_len = base_url.len;

        const auth_value = transport.writeAuthHeader(options.auth, &self.auth_buffer) catch |err| switch (err) {
            error.TokenTooLong => return error.AuthTooLong,
            error.InvalidToken => return error.InvalidAuth,
        };
        self.auth_len = auth_value.len;

        if (options.ca_bundle) |bundle| {
            self.http.ca_bundle = bundle;
            self.http.now = std.Io.Timestamp.now(io, .real);
        }
        return self;
    }

    pub fn deinit(self: *Client) void {
        @memset(&self.auth_buffer, 0);
        self.http.deinit();
        self.* = undefined;
    }

    pub fn authHeader(self: *const Client) []const u8 {
        return self.auth_buffer[0..self.auth_len];
    }

    pub fn apiVersion(self: *const Client) protocol.ApiVersion {
        return self.api_version;
    }

    pub fn baseUrl(self: *const Client) []const u8 {
        return self.base_url[0..self.base_url_len];
    }

    /// Marks the limiter canceled, so the next admission returns
    /// `error.Canceled` instead of waiting. There is no background worker to
    /// wake and no thread/lock model inside the client: this is a one-way
    /// shutdown signal for a caller that owns the client, not an interrupt for
    /// a request already in flight. `sendRetry` also stops before its next
    /// attempt or wait once cancellation is visible.
    pub fn cancelPending(self: *Client) void {
        self.limiter.cancelPending();
    }

    fn maxBody(self: *const Client, options: RequestOptions) usize {
        return options.max_response_bytes orelse self.max_response_bytes;
    }

    fn nowMs(self: *Client) i64 {
        return @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).nanoseconds, std.time.ns_per_ms));
    }

    /// Runs a request under the bounded retry policy. Non-idempotent requests
    /// are never replayed after a transport error; the caller gets
    /// `error.AmbiguousWrite` instead. Admission and response feedback share
    /// one route key for the whole operation.
    pub fn sendRetry(
        self: *Client,
        method: std.http.Method,
        path: []const u8,
        options: RequestOptions,
        idempotency: retry.Idempotency,
        policy: retry.Policy,
    ) !Response {
        var state = retry.Retry.init(policy, self.nowMs());
        var key_buffer: [256]u8 = undefined;
        const key = try self.routeKey(method, path, &key_buffer);
        while (true) {
            const remaining = state.remainingMs(self.nowMs()) orelse return error.DeadlineExceeded;
            var internal = self.sendAdmitted(method, path, options, key, remaining) catch |err| {
                if (err == error.DeadlineExceeded or err == error.RateLimitQueueFull or
                    err == error.RateLimitStateFull or err == error.Canceled)
                {
                    return err;
                }
                const outcome = state.afterTransportError(
                    idempotency,
                    options.body != null,
                    self.nowMs(),
                );
                switch (outcome) {
                    .retry_after_ms => |delay| {
                        try std.Io.sleep(self.io, .fromMilliseconds(@intCast(delay)), .awake);
                        continue;
                    },
                    .ambiguous => return error.AmbiguousWrite,
                    .canceled => return error.Canceled,
                    else => return err,
                }
            };

            const outcome = state.afterResponse(
                internal.response.status,
                idempotency,
                internal.rate.retry_after_ms,
                self.nowMs(),
            );
            switch (outcome) {
                .success => return internal.response,
                .retry_after_ms => |delay| {
                    internal.response.deinit();
                    try std.Io.sleep(self.io, .fromMilliseconds(@intCast(delay)), .awake);
                },
                .ambiguous => {
                    internal.response.deinit();
                    return error.AmbiguousWrite;
                },
                .canceled => {
                    internal.response.deinit();
                    return error.Canceled;
                },
                .fail => return internal.response,
            }
        }
    }

    pub fn send(
        self: *Client,
        method: std.http.Method,
        path: []const u8,
        options: RequestOptions,
    ) !Response {
        var key_buffer: [256]u8 = undefined;
        const key = try self.routeKey(method, path, &key_buffer);
        const internal = try self.sendAdmitted(method, path, options, key, self.max_admission_wait_ms);
        return internal.response;
    }

    /// Acquires admission, performs the request, releases admission and learns
    /// the response's bucket. One admission covers redirects in the operation.
    fn sendAdmitted(
        self: *Client,
        method: std.http.Method,
        path: []const u8,
        options: RequestOptions,
        key: []const u8,
        max_wait_ms: u64,
    ) !Internal {
        try self.admit(key, max_wait_ms);
        defer self.limiter.release();
        var internal = try self.perform(method, path, options);
        self.limiter.learn(key, internal.rate.info(), self.nowMs()) catch {};
        internal.response.rate = internal.rate;
        return internal;
    }

    fn admit(self: *Client, key: []const u8, max_wait_ms: u64) !void {
        while (true) {
            const admission = self.limiter.acquire(key, self.nowMs()) catch |err| switch (err) {
                error.QueueFull => return error.RateLimitQueueFull,
                error.RouteTableFull, error.BucketTableFull, error.KeyTooLong => return error.RateLimitStateFull,
                error.Canceled => return error.Canceled,
            };
            switch (admission) {
                .granted => return,
                .wait_ms => |delay| {
                    if (delay > max_wait_ms) return error.DeadlineExceeded;
                    try std.Io.sleep(self.io, .fromMilliseconds(@intCast(delay)), .awake);
                },
            }
        }
    }

    fn routeKey(self: *Client, method: std.http.Method, path: []const u8, buffer: []u8) ![]const u8 {
        _ = self;
        var writer = std.Io.Writer.fixed(buffer);
        writer.print("{s} ", .{@tagName(method)}) catch return error.RouteKeyTooLong;
        const target = path[0 .. std.mem.indexOfScalar(u8, path, '?') orelse path.len];
        var segments = std.mem.splitScalar(u8, target, '/');
        var first = true;
        while (segments.next()) |segment| {
            if (segment.len == 0) continue;
            if (!first) writer.writeByte('/') catch return error.RouteKeyTooLong;
            first = false;
            if (isNumeric(segment)) {
                writer.writeAll("{}") catch return error.RouteKeyTooLong;
            } else {
                writer.writeAll(segment) catch return error.RouteKeyTooLong;
            }
        }
        return writer.buffered();
    }

    fn perform(
        self: *Client,
        method: std.http.Method,
        path: []const u8,
        options: RequestOptions,
    ) !Internal {
        var uri_buffer: [1024]u8 = undefined;
        var uri = try transport.buildUri(self.base_url[0..self.base_url_len], path, &uri_buffer);

        var location_buffer: [2048]u8 = undefined;
        var hops: u8 = 0;
        while (true) {
            const attempt = try self.sendOnce(method, uri, options, &location_buffer);
            switch (attempt) {
                .response => |response| return response,
                .redirect => |location| {
                    if (options.body != null) return error.RedirectRequiresResend;
                    if (hops >= self.max_redirects) return error.TooManyRedirects;
                    const next = std.Uri.parse(location) catch return error.CrossOriginRedirect;
                    if (!transport.sameOrigin(uri, next)) return error.CrossOriginRedirect;
                    uri = next;
                    hops += 1;
                },
            }
        }
    }

    const Internal = struct {
        response: Response,
        rate: RateInfo,
    };

    const Attempt = union(enum) {
        response: Internal,
        redirect: []const u8,
    };

    fn sendOnce(
        self: *Client,
        method: std.http.Method,
        uri: std.Uri,
        options: RequestOptions,
        location_buffer: []u8,
    ) !Attempt {
        const auth_override: std.http.Client.Request.Headers.Value = if (self.auth_len == 0)
            .default
        else
            .{ .override = self.authHeader() };

        var request = try self.http.request(method, uri, .{
            .redirect_behavior = .unhandled,
            .headers = .{
                .authorization = auth_override,
                .user_agent = .{ .override = self.user_agent },
            },
            .extra_headers = options.extra_headers,
        });
        defer request.deinit();

        if (options.body) |body| {
            request.transfer_encoding = .{ .content_length = body.len };
            var body_writer = try request.sendBodyUnflushed(&.{});
            try body_writer.writer.writeAll(body);
            try body_writer.end();
            try request.connection.?.flush();
        } else {
            try request.sendBodiless();
        }

        var head_buffer: [32 * 1024]u8 = undefined;
        var response = try request.receiveHead(&head_buffer);

        if (response.head.status.class() == .redirect) {
            const location = response.head.location orelse return error.CrossOriginRedirect;
            if (location.len > location_buffer.len) return error.CrossOriginRedirect;
            @memcpy(location_buffer[0..location.len], location);
            return .{ .redirect = location_buffer[0..location.len] };
        }

        const status: u16 = @intCast(@backingInt(response.head.status));
        var rate = parseRateHeaders(response.head, status);
        if (!(rest_errors.Status{ .code = status }).bodyExpected()) {
            return .{ .response = .{
                .response = .{
                    .status = status,
                    .body = try self.allocator.alloc(u8, 0),
                    .allocator = self.allocator,
                },
                .rate = rate,
            } };
        }

        var transfer_buffer: [64]u8 = undefined;
        const decompress_buffer: []u8 = switch (response.head.content_encoding) {
            .identity => &.{},
            .gzip, .deflate => try self.allocator.alloc(u8, std.compress.flate.max_window_len),
            .zstd => try self.allocator.alloc(u8, std.compress.zstd.default_window_len),
            else => return error.UnsupportedContentEncoding,
        };
        defer if (decompress_buffer.len > 0) self.allocator.free(decompress_buffer);
        var decompress: std.http.Decompress = undefined;
        const reader = response.readerDecompressing(&transfer_buffer, &decompress, decompress_buffer);
        const body = reader.allocRemaining(
            self.allocator,
            .limited(self.maxBody(options)),
        ) catch |err| switch (err) {
            error.ReadFailed => {
                if (response.bodyErr()) |body_error| return body_error;
                return error.TransportReadFailed;
            },
            else => |e| return e,
        };
        if (status == 429) applyRetryBody(self.allocator, &rate, body);
        return .{ .response = .{
            .response = .{
                .status = status,
                .body = body,
                .allocator = self.allocator,
            },
            .rate = rate,
        } };
    }
};

fn parseRateHeaders(head: std.http.Client.Response.Head, status: u16) RateInfo {
    var rate = RateInfo{ .status = status };
    var iterator = head.iterateHeaders();
    while (iterator.next()) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, "x-ratelimit-bucket")) {
            const len = @min(header.value.len, rate.bucket.len);
            @memcpy(rate.bucket[0..len], header.value[0..len]);
            rate.bucket_len = len;
        } else if (std.ascii.eqlIgnoreCase(header.name, "x-ratelimit-limit")) {
            rate.limit = std.fmt.parseInt(u32, header.value, 10) catch null;
        } else if (std.ascii.eqlIgnoreCase(header.name, "x-ratelimit-remaining")) {
            rate.remaining = std.fmt.parseInt(u32, header.value, 10) catch null;
        } else if (std.ascii.eqlIgnoreCase(header.name, "x-ratelimit-reset-after")) {
            rate.reset_after_ms = limiter.parseSecondsToMs(header.value);
        } else if (std.ascii.eqlIgnoreCase(header.name, "retry-after")) {
            rate.retry_after_ms = limiter.parseSecondsToMs(header.value);
        } else if (std.ascii.eqlIgnoreCase(header.name, "x-ratelimit-global")) {
            rate.global = std.ascii.eqlIgnoreCase(header.value, "true");
        } else if (std.ascii.eqlIgnoreCase(header.name, "x-ratelimit-scope")) {
            if (std.ascii.eqlIgnoreCase(header.value, "global")) rate.global = true;
        }
    }
    if (status == 429 and rate.retry_after_ms == null) rate.retry_after_ms = rate.reset_after_ms;
    return rate;
}

fn isNumeric(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

/// Bounded copy of the 429 body fields the scheduler consumes.
const RetryBody = struct {
    retry_after_ms: ?u64 = null,
    global: bool = false,
};

fn parseRetryBody(allocator: std.mem.Allocator, body: []const u8) RetryBody {
    const Wire = struct {
        retry_after: ?f64 = null,
        global: ?bool = null,
    };
    var parsed = std.json.parseFromSlice(Wire, allocator, body, .{
        .ignore_unknown_fields = true,
    }) catch return .{};
    defer parsed.deinit();

    var out = RetryBody{ .global = parsed.value.global orelse false };
    const seconds = parsed.value.retry_after orelse return out;
    if (!std.math.isFinite(seconds) or seconds <= 0) return out;
    const millis = seconds * 1000.0;
    if (!std.math.isFinite(millis)) return out;
    // Reject at 2^64 rather than above it: every representable f64 below this
    // bound converts safely, and `@intFromFloat` traps on anything larger.
    if (millis >= @as(f64, @floatFromInt(std.math.maxInt(u64)))) return out;
    out.retry_after_ms = @intFromFloat(@ceil(millis));
    return out;
}

/// Applies a 429 response body to the header-derived rate information. A
/// parsed fractional `retry_after` (seconds) is authoritative; a `global`
/// boolean is honoured when present. Absent or malformed bodies leave the
/// header values alone, and non-429 bodies never change the rate state.
fn applyRetryBody(allocator: std.mem.Allocator, rate: *RateInfo, body: []const u8) void {
    if (rate.status != 429) return;
    const parsed = parseRetryBody(allocator, body);
    if (parsed.global) rate.global = true;
    if (parsed.retry_after_ms) |wait| rate.retry_after_ms = wait;
}

const head_429 =
    "HTTP/1.1 429 Too Many Requests\r\n" ++
    "Retry-After: 9\r\n" ++
    "X-RateLimit-Reset-After: 4\r\n" ++
    "X-RateLimit-Bucket: rate-bucket\r\n\r\n";

test "rate headers: fractional, malformed, absent and overflow values" {
    const fractional = try std.http.Client.Response.Head.parse(
        "HTTP/1.1 200 OK\r\n" ++
            "X-RateLimit-Bucket: abc\r\n" ++
            "X-RateLimit-Limit: 5\r\n" ++
            "X-RateLimit-Remaining: 0\r\n" ++
            "X-RateLimit-Reset-After: 0.75\r\n" ++
            "Retry-After: 1.5\r\n\r\n",
    );
    const rate = parseRateHeaders(fractional, 200);
    try std.testing.expectEqual(@as(?u64, 1500), rate.retry_after_ms);
    try std.testing.expectEqual(@as(?u64, 750), rate.reset_after_ms);
    try std.testing.expectEqual(@as(?u32, 5), rate.limit);
    try std.testing.expectEqual(@as(?u32, 0), rate.remaining);
    try std.testing.expectEqualStrings("abc", rate.bucket[0..rate.bucket_len]);
    try std.testing.expect(!rate.global);
    try std.testing.expectEqual(@as(u16, 200), rate.status);

    // Malformed seconds and overflowing integers must be absent, not zero or
    // wrapped: a wrong wait is worse than falling back to bounded backoff.
    const malformed = try std.http.Client.Response.Head.parse(
        "HTTP/1.1 200 OK\r\n" ++
            "Retry-After: soon\r\n" ++
            "X-RateLimit-Reset-After: 1.2x\r\n" ++
            "X-RateLimit-Limit: 4294967296\r\n" ++
            "X-RateLimit-Remaining: -1\r\n\r\n",
    );
    const malformed_rate = parseRateHeaders(malformed, 200);
    try std.testing.expectEqual(@as(?u64, null), malformed_rate.retry_after_ms);
    try std.testing.expectEqual(@as(?u64, null), malformed_rate.reset_after_ms);
    try std.testing.expectEqual(@as(?u32, null), malformed_rate.limit);
    try std.testing.expectEqual(@as(?u32, null), malformed_rate.remaining);

    // A 429 without any usable retry value keeps null so the retry policy uses
    // its own bounded backoff, while a reset-after-only 429 becomes the wait.
    const absent = try std.http.Client.Response.Head.parse("HTTP/1.1 429 Too Many Requests\r\n\r\n");
    const absent_rate = parseRateHeaders(absent, 429);
    try std.testing.expectEqual(@as(?u64, null), absent_rate.retry_after_ms);
    try std.testing.expectEqual(@as(usize, 0), absent_rate.bucket_len);
    try std.testing.expect(!absent_rate.global);

    const reset_only = try std.http.Client.Response.Head.parse(
        "HTTP/1.1 429 Too Many Requests\r\nX-RateLimit-Reset-After: 2.5\r\n\r\n",
    );
    try std.testing.expectEqual(@as(?u64, 2500), parseRateHeaders(reset_only, 429).retry_after_ms);

    const overflow = try std.http.Client.Response.Head.parse(
        "HTTP/1.1 429 Too Many Requests\r\n" ++
            "Retry-After: 18446744073709552\r\n" ++
            "X-RateLimit-Reset-After: 99999999999999999999999\r\n\r\n",
    );
    const overflow_rate = parseRateHeaders(overflow, 429);
    try std.testing.expectEqual(@as(?u64, null), overflow_rate.retry_after_ms);
    try std.testing.expectEqual(@as(?u64, null), overflow_rate.reset_after_ms);
}

test "429 body retry_after overrides the header and carries global" {
    const head = try std.http.Client.Response.Head.parse(head_429);
    var rate = parseRateHeaders(head, 429);
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);
    try std.testing.expect(!rate.global);

    applyRetryBody(std.testing.allocator, &rate, "{\"message\":\"slow down\",\"retry_after\":0.25,\"global\":true}");
    try std.testing.expectEqual(@as(?u64, 250), rate.retry_after_ms);
    try std.testing.expect(rate.global);
}

test "429 malformed, empty or non-429 body keeps header-derived waits" {
    const head = try std.http.Client.Response.Head.parse(head_429);
    var rate = parseRateHeaders(head, 429);

    applyRetryBody(std.testing.allocator, &rate, "");
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);
    applyRetryBody(std.testing.allocator, &rate, "{}");
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);
    try std.testing.expect(!rate.global);
    applyRetryBody(std.testing.allocator, &rate, "not json");
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);
    applyRetryBody(std.testing.allocator, &rate, "{\"retry_after\":\"soon\"}");
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);
    applyRetryBody(std.testing.allocator, &rate, "{\"retry_after\":0}");
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);
    applyRetryBody(std.testing.allocator, &rate, "{\"retry_after\":1e300}");
    try std.testing.expectEqual(@as(?u64, 9000), rate.retry_after_ms);

    var success = RateInfo{ .status = 200 };
    applyRetryBody(std.testing.allocator, &success, "{\"retry_after\":60,\"global\":true}");
    try std.testing.expectEqual(@as(?u64, null), success.retry_after_ms);
    try std.testing.expect(!success.global);
}

test "cancelPending makes the next admission fail explicitly" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{});
    defer client.deinit();
    client.cancelPending();
    try std.testing.expectError(error.Canceled, client.admit("GET /users/@me", 0));
    try std.testing.expectError(error.Canceled, client.send(.GET, "/users/@me", .{}));
}

test "auth header is distinct for bot and bearer" {
    var client = try Client.init(std.testing.allocator, std.testing.io, .{
        .auth = .{ .bearer = "abc" },
    });
    defer client.deinit();
    try std.testing.expectEqualStrings("Bearer abc", client.authHeader());
}
