//! Optional host-integrated Discord REST proxy handler.
//!
//! This is the approved P19.2 single-tenant shape: the application owns the HTTP
//! listener, TLS termination and caller authentication; Diszig maps an already
//! authenticated request fragment onto one explicitly configured REST owner
//! (one bot token). No listener, daemon, redirect follow, arbitrary origin or
//! second rate limiter is created here.
//!
//! ## Security posture
//!
//! - Only origin-form targets under `/api/v10` are accepted. The caller cannot
//!   choose a host, scheme, port or API version.
//! - Only a small allowlist of headers is forwarded: `content-type`, `accept`
//!   and (optionally) `x-audit-log-reason`. Inbound `authorization`, cookies,
//!   framing and hop-by-hop headers are rejected or dropped.
//! - Token-bearing route classes (webhooks, interaction callbacks, OAuth2 and
//!   application activity instances) are rejected before any upstream request.
//! - Every header, target, body and response has an explicit finite bound.
//! - Request and response bodies are buffered within those bounds. This slice
//!   does not claim streaming parity.
//! - Nothing is retried. A 429 keeps its status and bounded body; the host
//!   decides whether to retry. A deadline maps to 504 and transport failures to
//!   a sanitized 502. No failure is reported as success.
//!
//! ## Ownership
//!
//! `Request` borrows its target, header values and body for the duration of
//! `Handler.handle`. The returned `Response.body` is newly owned by the caller
//! and must be released with `Response.deinit`. A `Handler` borrows the supplied
//! `client_mod.Client`; both must outlive every `handle` call. There is no background
//! work, so no join or wake step exists. The handler adds no synchronization:
//! the host must not call it concurrently with other use of the same REST owner
//! unless that owner provides its own thread-safety guarantee.

const std = @import("std");
const client_mod = @import("client.zig");
const audit = @import("audit.zig");
const limiter = @import("limiter.zig");

pub const version = "0.1.0-beta.1";

/// Absolute hard ceilings. `Options` may lower these per handler but may never
/// raise them, keeping stack and memory use predictable at untrusted boundaries.
pub const limits = struct {
    pub const target_bytes = 16 * 1024;
    pub const header_count = 256;
    pub const header_bytes = 256 * 1024;
    pub const body_bytes = 16 * 1024 * 1024;
    pub const response_bytes = 16 * 1024 * 1024;
};

pub const Header = struct {
    name: []const u8,
    value: []const u8,
};

pub const Request = struct {
    method: std.http.Method,
    /// Origin-form request target, for example
    /// `/api/v10/channels/2/messages?limit=10`.
    target: []const u8,
    headers: []const Header = &.{},
    body: []const u8 = "",
};

pub const Response = struct {
    status: u16,
    /// Owned by the caller; release with `deinit`.
    body: []u8,
    allocator: std.mem.Allocator,
    /// Whole seconds for a 429 Retry-After header, when Discord supplied one.
    retry_after_seconds: ?u64 = null,

    pub fn deinit(self: *Response) void {
        self.allocator.free(self.body);
        self.* = undefined;
    }
};

pub const Options = struct {
    max_target_bytes: usize = 2048,
    max_header_count: usize = 32,
    max_header_bytes: usize = 8 * 1024,
    max_body_bytes: usize = 1024 * 1024,
    max_response_bytes: usize = 1024 * 1024,
    /// When false, `x-audit-log-reason` is dropped instead of forwarded.
    allow_audit_reason: bool = true,
};

pub const ConfigError = error{
    UnsupportedApiVersion,
    ServiceTokenRequired,
    UnsupportedOrigin,
    InvalidOptions,
};

pub const RequestError = error{
    UnsupportedMethod,
    InvalidTarget,
    TargetTooLong,
    TargetBufferTooSmall,
    HeaderLimit,
    HeaderBytesLimit,
    InvalidHeader,
    DuplicateHeader,
    InboundAuthorization,
    ConflictingFraming,
    BodyTooLarge,
    AuditReasonTooLong,
    ForbiddenRoute,
};

pub const Handler = struct {
    client: *client_mod.Client,
    options: Options,

    /// Checked constructor. The client must use API v10, a Discord (or explicit
    /// loopback test) origin, and a bot token. The origin is fixed by the
    /// client; the request can never change it.
    pub fn init(client: *client_mod.Client, options: Options) ConfigError!Handler {
        if (client.apiVersion() != .v10) return error.UnsupportedApiVersion;
        if (!std.mem.startsWith(u8, client.authHeader(), "Bot ")) return error.ServiceTokenRequired;
        if (!isAllowedOrigin(client.baseUrl())) return error.UnsupportedOrigin;
        try validateOptions(options);
        return .{ .client = client, .options = options };
    }

    /// Maps one already-authenticated request onto the configured REST owner.
    ///
    /// Local policy rejections return a generic 400 response. Upstream failures
    /// return 502/503/504; upstream statuses and bodies (including 429) are
    /// preserved. Only allocation failures propagate as errors.
    pub fn handle(self: *Handler, request: Request) !Response {
        const allocator = self.client.allocator;
        const prepared = self.prepare(request) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return populateGeneralErrorResponse(allocator, 400, rejected_body),
        };
        defer allocator.free(prepared.target_buffer);
        defer allocator.free(prepared.headers);

        const upstream = self.client.send(request.method, prepared.target, .{
            .body = if (request.body.len == 0) null else request.body,
            .extra_headers = prepared.headers[0..prepared.header_count],
            .max_response_bytes = self.options.max_response_bytes,
        }) catch |err| return populateErrorResponse(allocator, err);

        // Take ownership of the upstream body: no copy, no second bound, and the
        // same allocator deinitializes it. `upstream` is intentionally not
        // deinitialized after this transfer.
        return .{
            .status = upstream.status,
            .body = upstream.body,
            .allocator = upstream.allocator,
            .retry_after_seconds = if (upstream.status == 429)
                retryAfterSecondsFromMs(upstream.rate.retry_after_ms)
            else
                null,
        };
    }

    const Prepared = struct {
        target_buffer: []u8,
        target: []const u8,
        headers: []std.http.Header,
        header_count: usize,
    };

    fn prepare(self: *Handler, request: Request) !Prepared {
        const allocator = self.client.allocator;
        if (request.headers.len > self.options.max_header_count) return error.HeaderLimit;
        if (request.body.len > self.options.max_body_bytes) return error.BodyTooLarge;
        if (!allowedMethod(request.method)) return error.UnsupportedMethod;

        const target_buffer = try allocator.alloc(u8, self.options.max_target_bytes);
        errdefer allocator.free(target_buffer);
        const target = try normalizeTarget(request.target, self.options.max_target_bytes, target_buffer);
        if (!allowedRoute(target)) return error.ForbiddenRoute;

        const headers = try allocator.alloc(std.http.Header, request.headers.len);
        errdefer allocator.free(headers);
        const count = try prepareHeaders(
            request.headers,
            request.body.len,
            self.options,
            headers,
        );

        return .{
            .target_buffer = target_buffer,
            .target = target,
            .headers = headers,
            .header_count = count,
        };
    }
};

/// Upstream-compatible alias for `Handler.init`.
pub fn proxyRequests(client: *client_mod.Client, options: Options) ConfigError!Handler {
    return Handler.init(client, options);
}

fn validateOptions(options: Options) ConfigError!void {
    if (options.max_target_bytes == 0 or options.max_target_bytes > limits.target_bytes) return error.InvalidOptions;
    if (options.max_header_count > limits.header_count) return error.InvalidOptions;
    if (options.max_header_bytes > limits.header_bytes) return error.InvalidOptions;
    if (options.max_body_bytes == 0 or options.max_body_bytes > limits.body_bytes) return error.InvalidOptions;
    if (options.max_response_bytes == 0 or options.max_response_bytes > limits.response_bytes) return error.InvalidOptions;
}

const api_prefix = "/api/v10";

fn isAllowedOrigin(base_url: []const u8) bool {
    if (std.mem.eql(u8, base_url, "https://discord.com/api/v10")) return true;
    const loopback = [_][]const u8{ "http://127.0.0.1", "http://localhost", "http://[::1]" };
    for (loopback) |prefix| {
        if (!std.mem.startsWith(u8, base_url, prefix)) continue;
        const tail = base_url[prefix.len..];
        if (tail.len == 0) return true;
        if (tail[0] != ':') return false;
        if (tail.len == 1) return false;
        for (tail[1..]) |c| {
            if (!std.ascii.isDigit(c)) return false;
        }
        return true;
    }
    return false;
}

fn allowedMethod(method: std.http.Method) bool {
    return switch (method) {
        .GET, .HEAD, .POST, .PUT, .DELETE, .OPTIONS, .PATCH => true,
        .CONNECT, .TRACE, .QUERY => false,
    };
}

/// Normalizes an origin-form target to a route relative to the fixed API
/// version. The returned slice points into `buffer`, which must be at least
/// `max_bytes` long. Encoded path segments and the query string are preserved
/// byte-for-byte; only validation decodes percent escapes.
pub fn normalizeTarget(target: []const u8, max_bytes: usize, buffer: []u8) RequestError![]const u8 {
    if (target.len == 0) return error.InvalidTarget;
    if (target.len > max_bytes) return error.TargetTooLong;
    if (buffer.len < target.len) return error.TargetBufferTooSmall;
    if (target[0] != '/') return error.InvalidTarget;
    if (target.len > 1 and target[1] == '/') return error.InvalidTarget;

    for (target) |c| {
        if (c == '\\' or c == '#' or c < 0x20 or c == 0x7f) return error.InvalidTarget;
    }

    const query_index = std.mem.indexOfScalar(u8, target, '?');
    const path = if (query_index) |index| target[0..index] else target;

    var writer = std.Io.Writer.fixed(buffer);
    if (std.mem.eql(u8, path, api_prefix)) {
        writer.writeByte('/') catch return error.TargetBufferTooSmall;
    } else {
        if (!std.mem.startsWith(u8, path, api_prefix ++ "/")) return error.InvalidTarget;
        const route_path = path[api_prefix.len..];
        try validatePath(route_path);
        writer.writeAll(route_path) catch return error.TargetBufferTooSmall;
    }

    if (query_index) |index| {
        try validateQueryEncoding(target[index + 1 ..]);
        writer.writeByte('?') catch return error.TargetBufferTooSmall;
        writer.writeAll(target[index + 1 ..]) catch return error.TargetBufferTooSmall;
    }
    return writer.buffered();
}

fn validateQueryEncoding(query: []const u8) RequestError!void {
    var index: usize = 0;
    while (index < query.len) : (index += 1) {
        if (query[index] != '%') continue;
        if (index + 2 >= query.len) return error.InvalidTarget;
        if (hexValue(query[index + 1]) == null or hexValue(query[index + 2]) == null) {
            return error.InvalidTarget;
        }
        index += 2;
    }
}

fn validatePath(path: []const u8) RequestError!void {
    std.debug.assert(path.len > 0 and path[0] == '/');
    var segment_start: usize = 1;
    var index: usize = 1;
    while (index <= path.len) : (index += 1) {
        if (index < path.len and path[index] != '/') continue;
        try validateSegment(path[segment_start..index]);
        segment_start = index + 1;
    }
}

fn validateSegment(segment: []const u8) RequestError!void {
    var index: usize = 0;
    var decoded_len: usize = 0;
    var last: u8 = 0;
    var previous: u8 = 0;

    while (index < segment.len) {
        var byte = segment[index];
        if (byte == '%') {
            if (index + 2 >= segment.len) return error.InvalidTarget;
            const high = hexValue(segment[index + 1]) orelse return error.InvalidTarget;
            const low = hexValue(segment[index + 2]) orelse return error.InvalidTarget;
            byte = (high << 4) | low;
            // Reject double encoding, encoded separators and encoded controls.
            if (byte == '%' or byte == '/' or byte == '\\' or byte < 0x20 or byte == 0x7f) {
                return error.InvalidTarget;
            }
            index += 3;
        } else {
            if (byte == '\\' or byte < 0x20 or byte == 0x7f) return error.InvalidTarget;
            index += 1;
        }

        previous = last;
        last = byte;
        decoded_len += 1;
    }

    if (decoded_len == 0) return error.InvalidTarget;
    // "." and ".." segments change the meaning of a path after any downstream
    // normalization, so reject both the raw and the percent-encoded spelling.
    if (last == '.' and (decoded_len == 1 or (decoded_len == 2 and previous == '.'))) {
        return error.InvalidTarget;
    }
}

fn hexValue(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn allowedRoute(target: []const u8) bool {
    const query_index = std.mem.indexOfScalar(u8, target, '?');
    const path = if (query_index) |index| target[0..index] else target;
    // Token-bearing classes in the approved single-token mode. `/webhooks` and
    // `/interactions` carry their own tokens in the path; `/oauth2` covers token
    // exchange and bearer-only routes; application activity instances are
    // excluded conservatively because they bind application-scoped state.
    if (isPrefix("/webhooks", path)) return false;
    if (isPrefix("/oauth2", path)) return false;
    if (isPrefix("/interactions", path)) return false;
    if (isActivityInstance(path)) return false;
    return true;
}

fn isPrefix(prefix: []const u8, path: []const u8) bool {
    if (std.mem.eql(u8, path, prefix)) return true;
    if (!std.mem.startsWith(u8, path, prefix)) return false;
    return path.len > prefix.len and path[prefix.len] == '/';
}

fn isActivityInstance(path: []const u8) bool {
    const prefix = "/applications/";
    if (!std.mem.startsWith(u8, path, prefix)) return false;
    const tail = path[prefix.len..];
    const slash = std.mem.indexOfScalar(u8, tail, '/') orelse return false;
    if (slash == 0) return false;
    const rest_path = tail[slash + 1 ..];
    return std.mem.eql(u8, rest_path, "activity-instances") or
        std.mem.startsWith(u8, rest_path, "activity-instances/");
}

fn validHeaderName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| {
        if (std.ascii.isAlphanumeric(c)) continue;
        switch (c) {
            '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => {},
            else => return false,
        }
    }
    return true;
}

fn validHeaderValue(value: []const u8) bool {
    for (value) |c| {
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

fn prepareHeaders(
    headers: []const Header,
    body_len: usize,
    options: Options,
    output: []std.http.Header,
) RequestError!usize {
    var total: usize = 0;
    var content_type: ?[]const u8 = null;
    var accept: ?[]const u8 = null;
    var audit_reason: ?[]const u8 = null;
    var saw_content_length = false;

    for (headers) |header| {
        total = std.math.add(usize, total, header.name.len) catch return error.HeaderBytesLimit;
        total = std.math.add(usize, total, header.value.len) catch return error.HeaderBytesLimit;
        total = std.math.add(usize, total, 4) catch return error.HeaderBytesLimit;
        if (total > options.max_header_bytes) return error.HeaderBytesLimit;
        if (!validHeaderName(header.name) or !validHeaderValue(header.value)) return error.InvalidHeader;

        if (std.ascii.eqlIgnoreCase(header.name, "authorization") or
            std.ascii.eqlIgnoreCase(header.name, "proxy-authorization"))
        {
            return error.InboundAuthorization;
        }
        if (std.ascii.eqlIgnoreCase(header.name, "transfer-encoding")) {
            return error.ConflictingFraming;
        }
        if (std.ascii.eqlIgnoreCase(header.name, "content-length")) {
            if (saw_content_length) return error.ConflictingFraming;
            saw_content_length = true;
            const declared = std.fmt.parseInt(usize, header.value, 10) catch return error.ConflictingFraming;
            if (declared != body_len) return error.ConflictingFraming;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(header.name, "content-type")) {
            if (content_type != null) return error.DuplicateHeader;
            if (header.value.len == 0) return error.InvalidHeader;
            content_type = header.value;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(header.name, "accept")) {
            if (accept != null) return error.DuplicateHeader;
            if (header.value.len == 0) return error.InvalidHeader;
            accept = header.value;
            continue;
        }
        if (std.ascii.eqlIgnoreCase(header.name, "x-audit-log-reason")) {
            if (!options.allow_audit_reason) continue;
            if (audit_reason != null) return error.DuplicateHeader;
            if (header.value.len == 0) return error.InvalidHeader;
            if (header.value.len > audit.max_reason_bytes) return error.AuditReasonTooLong;
            // Forwarded byte-for-byte. The host owns percent-encoding the
            // reason; this handler does not decode or re-encode it.
            audit_reason = header.value;
            continue;
        }
        // Everything else (Host, Cookie, Connection, User-Agent, hop-by-hop,
        // unknown extension headers) is intentionally dropped.
    }

    var count: usize = 0;
    if (content_type) |value| {
        output[count] = .{ .name = "content-type", .value = value };
        count += 1;
    }
    if (accept) |value| {
        output[count] = .{ .name = "accept", .value = value };
        count += 1;
    }
    if (audit_reason) |value| {
        output[count] = .{ .name = "x-audit-log-reason", .value = value };
        count += 1;
    }
    return count;
}

const rejected_body = "{\"message\":\"Invalid proxy request\",\"code\":0}";
const timeout_body = "{\"message\":\"Upstream request timed out\",\"code\":0}";
const transport_body = "{\"message\":\"Upstream request failed\",\"code\":0}";
const unavailable_body = "{\"message\":\"Upstream temporarily unavailable\",\"code\":0}";
const ratelimit_body = "{\"message\":\"You are being rate limited.\",\"code\":0}";

fn copyBody(allocator: std.mem.Allocator, body: []const u8) ![]u8 {
    if (body.len > limits.response_bytes) return error.BodyTooLarge;
    return allocator.dupe(u8, body);
}

/// Maps a success status and body. No rate-limit metadata is exposed and a
/// 204/304 keeps an empty body; success is never invented.
pub fn populateSuccessfulResponse(
    allocator: std.mem.Allocator,
    status: u16,
    body: []const u8,
) !Response {
    const effective_body = if (status >= 100 and status < 200 or status == 204 or status == 304)
        ""
    else
        body;
    return .{
        .status = status,
        .body = try copyBody(allocator, effective_body),
        .allocator = allocator,
    };
}

/// Preserves an ordinary upstream status and bounded body.
pub fn populateGeneralErrorResponse(
    allocator: std.mem.Allocator,
    status: u16,
    body: []const u8,
) !Response {
    return .{
        .status = status,
        .body = try copyBody(allocator, body),
        .allocator = allocator,
    };
}

/// Maps a rate-limit failure to 429 plus whole Retry-After seconds.
pub fn populateRatelimitErrorResponse(
    allocator: std.mem.Allocator,
    retry_after_seconds: ?u64,
    body: []const u8,
) !Response {
    const effective_body = if (body.len == 0) ratelimit_body else body;
    return .{
        .status = 429,
        .body = try copyBody(allocator, effective_body),
        .allocator = allocator,
        .retry_after_seconds = retry_after_seconds,
    };
}

/// Maps a deadline or cancellation to a sanitized 504.
pub fn populateAbortErrorResponse(allocator: std.mem.Allocator) !Response {
    return populateGeneralErrorResponse(allocator, 504, timeout_body);
}

/// Dispatches a transport/admission error to a documented safe response.
/// Unknown errors never reach the caller as a fabricated success.
pub fn populateErrorResponse(allocator: std.mem.Allocator, err: anyerror) !Response {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    if (err == error.DeadlineExceeded) return populateAbortErrorResponse(allocator);
    if (err == error.Canceled or err == error.RateLimitQueueFull or err == error.RateLimitStateFull) {
        return populateGeneralErrorResponse(allocator, 503, unavailable_body);
    }
    if (err == error.RateLimited) return populateRatelimitErrorResponse(allocator, null, "");
    return populateGeneralErrorResponse(allocator, 502, transport_body);
}

/// Parses a Retry-After-style seconds value. Fractional values round up so a
/// client never retries early; malformed or overflowing values return null.
pub fn parseRetryAfterSeconds(text: []const u8) ?u64 {
    const millis = limiter.parseSecondsToMs(text) orelse return null;
    return retryAfterSecondsFromMs(millis);
}

fn retryAfterSecondsFromMs(millis: ?u64) ?u64 {
    const value = millis orelse return null;
    const whole = value / 1000;
    return whole + @intFromBool(value % 1000 != 0);
}

test "version is a non-empty package version" {
    try std.testing.expect(version.len > 0);
}

test "targets preserve encoded segments and query bytes" {
    var buffer: [2048]u8 = undefined;
    const valid = [_]struct { target: []const u8, route: []const u8 }{
        .{ .target = "/api/v10", .route = "/" },
        .{ .target = "/api/v10/users/@me", .route = "/users/@me" },
        .{ .target = "/api/v10/users/%40me", .route = "/users/%40me" },
        .{ .target = "/api/v10/channels/2/messages?limit=10&before=99", .route = "/channels/2/messages?limit=10&before=99" },
        .{ .target = "/api/v10/guilds/1/audit-logs?reason=a%20b", .route = "/guilds/1/audit-logs?reason=a%20b" },
    };
    for (valid) |case| {
        try std.testing.expectEqualStrings(case.route, try normalizeTarget(case.target, buffer.len, &buffer));
    }
}

test "ambiguous and unsafe targets are rejected" {
    var buffer: [4096]u8 = undefined;
    const invalid = [_][]const u8{
        "",
        "https://evil.test/api/v10/users/@me",
        "//evil.test/api/v10/users/@me",
        "api/v10/users/@me",
        "/api/v9/users/@me",
        "/api/v10x/users/@me",
        "/apix/v10/users/@me",
        "/api/v10/../users/@me",
        "/api/v10/users/..",
        "/api/v10/users/.",
        "/api/v10/users/%2e%2e",
        "/api/v10/users/%2E%2E",
        "/api/v10/users/.%2e",
        "/api/v10/users/%252e%252e",
        "/api/v10/users/a%2fb",
        "/api/v10/users/a%5cb",
        "/api/v10/users/%00",
        "/api/v10/users/%zz",
        "/api/v10/users/%2",
        "/api/v10/users/%",
        "/api/v10/users/@me?query=%zz",
        "/api/v10/users/@me?query=%",
        "/api/v10/users/@me#fragment",
        "/api/v10/users\\@me",
        "/api/v10//users",
        "/api/v10/users/",
        "/api/v10/users/@me\r\nX-Injected: 1",
    };
    for (invalid) |target| {
        try std.testing.expectError(error.InvalidTarget, normalizeTarget(target, buffer.len, &buffer));
    }
}

test "target and buffer bounds are explicit" {
    var small: [8]u8 = undefined;
    try std.testing.expectError(
        error.TargetTooLong,
        normalizeTarget("/api/v10/users/@me", 8, &small),
    );
    try std.testing.expectError(
        error.TargetBufferTooSmall,
        normalizeTarget("/api/v10/users/@me", 64, small[0..4]),
    );
}

test "response helpers keep upstream semantics" {
    var ok = try populateSuccessfulResponse(std.testing.allocator, 204, "");
    defer ok.deinit();
    try std.testing.expectEqual(@as(u16, 204), ok.status);
    try std.testing.expectEqual(@as(usize, 0), ok.body.len);

    var failure = try populateGeneralErrorResponse(std.testing.allocator, 403, "{\"message\":\"no\"}");
    defer failure.deinit();
    try std.testing.expectEqual(@as(u16, 403), failure.status);
    try std.testing.expectEqualStrings("{\"message\":\"no\"}", failure.body);

    var limited = try populateRatelimitErrorResponse(std.testing.allocator, 3, "{\"retry_after\":3}");
    defer limited.deinit();
    try std.testing.expectEqual(@as(u16, 429), limited.status);
    try std.testing.expectEqual(@as(?u64, 3), limited.retry_after_seconds);

    var aborted = try populateAbortErrorResponse(std.testing.allocator);
    defer aborted.deinit();
    try std.testing.expectEqual(@as(u16, 504), aborted.status);
    try std.testing.expect(std.mem.indexOf(u8, aborted.body, "timed out") != null);

    var deadlined = try populateErrorResponse(std.testing.allocator, error.DeadlineExceeded);
    defer deadlined.deinit();
    try std.testing.expectEqual(@as(u16, 504), deadlined.status);

    var broken = try populateErrorResponse(std.testing.allocator, error.TransportReadFailed);
    defer broken.deinit();
    try std.testing.expectEqual(@as(u16, 502), broken.status);

    var busy = try populateErrorResponse(std.testing.allocator, error.RateLimitQueueFull);
    defer busy.deinit();
    try std.testing.expectEqual(@as(u16, 503), busy.status);
}

test "retry-after parsing is validated and rounds up" {
    try std.testing.expectEqual(@as(?u64, 3), parseRetryAfterSeconds("3"));
    try std.testing.expectEqual(@as(?u64, 3), parseRetryAfterSeconds("2.5"));
    try std.testing.expectEqual(@as(?u64, 0), parseRetryAfterSeconds("0"));
    try std.testing.expectEqual(@as(?u64, null), parseRetryAfterSeconds(""));
    try std.testing.expectEqual(@as(?u64, null), parseRetryAfterSeconds("soon"));
    try std.testing.expectEqual(@as(?u64, null), parseRetryAfterSeconds("-1"));
    try std.testing.expectEqual(@as(?u64, null), parseRetryAfterSeconds("18446744073709551616"));
}

test "handler requires v10, a bot token and a fixed origin" {
    var none = try client_mod.Client.init(std.testing.allocator, std.testing.io, .{});
    defer none.deinit();
    try std.testing.expectError(error.ServiceTokenRequired, Handler.init(&none, .{}));

    var bearer = try client_mod.Client.init(std.testing.allocator, std.testing.io, .{
        .base_url = "http://127.0.0.1:1",
        .auth = .{ .bearer = "abc" },
    });
    defer bearer.deinit();
    try std.testing.expectError(error.ServiceTokenRequired, Handler.init(&bearer, .{}));

    var v9 = try client_mod.Client.init(std.testing.allocator, std.testing.io, .{
        .api_version = .v9,
        .auth = .{ .bot = "abc" },
    });
    defer v9.deinit();
    try std.testing.expectError(error.UnsupportedApiVersion, Handler.init(&v9, .{}));

    var remote = try client_mod.Client.init(std.testing.allocator, std.testing.io, .{
        .base_url = "https://example.com",
        .auth = .{ .bot = "abc" },
    });
    defer remote.deinit();
    try std.testing.expectError(error.UnsupportedOrigin, Handler.init(&remote, .{}));

    var good = try client_mod.Client.init(std.testing.allocator, std.testing.io, .{
        .base_url = "http://127.0.0.1:1",
        .auth = .{ .bot = "abc" },
    });
    defer good.deinit();
    const handler = try Handler.init(&good, .{});
    try std.testing.expectEqual(@as(usize, 2048), handler.options.max_target_bytes);
    const alias = try proxyRequests(&good, .{});
    try std.testing.expectEqual(@as(usize, 2048), alias.options.max_target_bytes);
}

test "local negatives return 400 without touching the transport" {
    var client = try client_mod.Client.init(std.testing.allocator, std.testing.io, .{
        .base_url = "http://127.0.0.1:1",
        .auth = .{ .bot = "abc" },
    });
    defer client.deinit();
    var handler = try Handler.init(&client, .{});

    const content_type = [_]Header{.{ .name = "content-type", .value = "application/json" }};
    const duplicate_type = [_]Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "Content-Type", .value = "application/json" },
    };
    const inbound_auth = [_]Header{.{ .name = "Authorization", .value = "Bot attacker" }};
    const transfer = [_]Header{.{ .name = "Transfer-Encoding", .value = "chunked" }};
    const bad_length = [_]Header{.{ .name = "Content-Length", .value = "9" }};
    const bad_name = [_]Header{.{ .name = "X\r\nY", .value = "1" }};

    const cases = [_]struct { request: Request, status: u16 }{
        .{ .request = .{ .method = .GET, .target = "https://evil.test/api/v10/users/@me" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v10/../users/@me" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v10/%2e%2e/users/@me" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v9/users/@me" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v10/webhooks/1/tok" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v10/oauth2/token" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v10/interactions/1/tok/callback" }, .status = 400 },
        .{ .request = .{ .method = .GET, .target = "/api/v10/applications/10/activity-instances/abc" }, .status = 400 },
        .{ .request = .{ .method = .CONNECT, .target = "/api/v10/users/@me" }, .status = 400 },
        .{ .request = .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &inbound_auth }, .status = 400 },
        .{ .request = .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &transfer }, .status = 400 },
        .{ .request = .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &bad_length }, .status = 400 },
        .{ .request = .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &duplicate_type, .body = "{}" }, .status = 400 },
        .{ .request = .{ .method = .POST, .target = "/api/v10/channels/2/messages", .headers = &bad_name }, .status = 400 },
    };
    for (cases) |case| {
        var response = try handler.handle(case.request);
        defer response.deinit();
        try std.testing.expectEqual(case.status, response.status);
    }

    const oversized = try std.testing.allocator.alloc(u8, 1024 * 1024 + 1);
    defer std.testing.allocator.free(oversized);
    @memset(oversized, 'a');
    var too_big = try handler.handle(.{
        .method = .POST,
        .target = "/api/v10/channels/2/messages",
        .headers = &content_type,
        .body = oversized,
    });
    defer too_big.deinit();
    try std.testing.expectEqual(@as(u16, 400), too_big.status);
}
