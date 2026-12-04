//! Permission-scoped transcript export.
//!
//! The caller verifies channel permissions (VIEW_CHANNEL and
//! READ_MESSAGE_HISTORY, plus any application rules) and passes `Scope`. This
//! module refuses to emit anything when `can_read` is false; it never fetches
//! messages or bypasses permissions. Output is bounded by both the caller's
//! buffer and `Options.max_bytes`, and message count by `Options.max_messages`.
//!
//! This is message data, not HTML. Callers that render HTML must escape it.
//! `writeHtml` is the exception: it emits a self-contained document that
//! escapes message text and never auto-links. By default it also defangs
//! `http://` and `https://` in message content so the export cannot hand out
//! clickable or embeddable URLs; set `Options.allow_media_urls` to keep them as
//! escaped text (still without `<a>` tags).

const std = @import("std");
const protocol = @import("protocol");
const managers = @import("managers.zig");

pub const Message = managers.Message;

pub const Options = struct {
    max_messages: usize = 1000,
    max_bytes: usize = 1024 * 1024,
    include_deleted: bool = false,
    /// Per-message content cap, applied on a UTF-8 boundary.
    max_message_chars: usize = 2000,
    /// When false (the default), `http://` and `https://` in message content
    /// are defanged in text and HTML output so exports cannot emit clickable or
    /// embeddable links. JSON deliberately keeps the literal text; consumers
    /// that render it must apply their own URL policy.
    allow_media_urls: bool = false,
};

pub const Scope = struct {
    /// True only when the caller has already authorized the read.
    can_read: bool,
};

pub const Error = error{
    Forbidden,
    TooManyMessages,
    OutputTooSmall,
};

/// Writes a newline-separated text transcript and returns the used slice.
/// Unless `options.allow_media_urls` is set, URL schemes are defanged.
pub fn writeText(
    buffer: []u8,
    messages: []const Message,
    scope: Scope,
    options: Options,
) (std.Io.Writer.Error || Error)![]const u8 {
    if (!scope.can_read) return error.Forbidden;
    if (messages.len > options.max_messages) return error.TooManyMessages;

    const limit = @min(buffer.len, options.max_bytes);
    var writer = std.Io.Writer.fixed(buffer[0..limit]);
    var first = true;
    for (messages) |entry| {
        if (!options.include_deleted and entry.content.get() == null) continue;
        if (!first) writer.writeByte('\n') catch return error.OutputTooSmall;
        first = false;
        writer.print("[{d}] {d}: ", .{ entry.id.toU64(), if (entry.author_id) |id| id.toU64() else 0 }) catch return error.OutputTooSmall;
        if (entry.content.get()) |content| {
            writeContent(&writer, truncateUtf8(content, options.max_message_chars), options.allow_media_urls, false) catch return error.OutputTooSmall;
        } else {
            writer.writeAll("(content unavailable)") catch return error.OutputTooSmall;
        }
    }
    return writer.buffered();
}

/// Writes a streaming JSON transcript and returns the used slice. Message
/// content is JSON-escaped but otherwise verbatim, including any URLs; apply
/// your own URL policy when rendering it.
pub fn writeJson(
    buffer: []u8,
    messages: []const Message,
    scope: Scope,
    options: Options,
) (std.Io.Writer.Error || Error)![]const u8 {
    if (!scope.can_read) return error.Forbidden;
    if (messages.len > options.max_messages) return error.TooManyMessages;

    const limit = @min(buffer.len, options.max_bytes);
    var writer = std.Io.Writer.fixed(buffer[0..limit]);
    writer.writeAll("{\"messages\":[") catch return error.OutputTooSmall;
    var first = true;
    for (messages) |entry| {
        if (!options.include_deleted and entry.content.get() == null) continue;
        if (!first) writer.writeByte(',') catch return error.OutputTooSmall;
        first = false;
        writer.writeAll("{\"id\":\"") catch return error.OutputTooSmall;
        writer.print("{d}", .{entry.id.toU64()}) catch return error.OutputTooSmall;
        writer.writeAll("\",\"author_id\":\"") catch return error.OutputTooSmall;
        if (entry.author_id) |id| {
            writer.print("{d}", .{id.toU64()}) catch return error.OutputTooSmall;
        }
        writer.writeAll("\",\"content\":") catch return error.OutputTooSmall;
        if (entry.content.get()) |content| {
            std.json.Stringify.value(truncateUtf8(content, options.max_message_chars), .{}, &writer) catch |err| switch (err) {
                error.WriteFailed => return error.OutputTooSmall,
            };
        } else {
            writer.writeAll("null") catch return error.OutputTooSmall;
        }
        writer.writeByte('}') catch return error.OutputTooSmall;
    }
    writer.writeAll("]}") catch return error.OutputTooSmall;
    return writer.buffered();
}

/// Writes a self-contained HTML transcript with a restrictive CSP, no external
/// assets and escaped message text. The caller supplies the document title.
/// Message content is never auto-linked; URL schemes are additionally defanged
/// unless `options.allow_media_urls` is set.
pub fn writeHtml(
    buffer: []u8,
    messages: []const Message,
    scope: Scope,
    options: Options,
    title: []const u8,
) (std.Io.Writer.Error || Error)![]const u8 {
    if (!scope.can_read) return error.Forbidden;
    if (messages.len > options.max_messages) return error.TooManyMessages;

    const limit = @min(buffer.len, options.max_bytes);
    var writer = std.Io.Writer.fixed(buffer[0..limit]);
    writer.writeAll("<!DOCTYPE html><html><head><meta charset=\"utf-8\">") catch return error.OutputTooSmall;
    writer.writeAll("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">") catch return error.OutputTooSmall;
    writer.writeAll("<title>") catch return error.OutputTooSmall;
    writeHtmlEscaped(&writer, title) catch return error.OutputTooSmall;
    writer.writeAll("</title></head><body><ul>") catch return error.OutputTooSmall;
    for (messages) |entry| {
        if (!options.include_deleted and entry.content.get() == null) continue;
        writer.writeAll("<li><span class=\"author\">") catch return error.OutputTooSmall;
        if (entry.author_id) |id| {
            writer.print("{d}", .{id.toU64()}) catch return error.OutputTooSmall;
        }
        writer.writeAll("</span> ") catch return error.OutputTooSmall;
        if (entry.content.get()) |content| {
            writeContent(&writer, truncateUtf8(content, options.max_message_chars), options.allow_media_urls, true) catch return error.OutputTooSmall;
        } else {
            writer.writeAll("(content unavailable)") catch return error.OutputTooSmall;
        }
        writer.writeAll("</li>") catch return error.OutputTooSmall;
    }
    writer.writeAll("</ul></body></html>") catch return error.OutputTooSmall;
    return writer.buffered();
}

fn truncateUtf8(text: []const u8, max: usize) []const u8 {
    if (text.len <= max) return text;
    var end = @min(max, text.len);
    while (end > 0 and (text[end] & 0xC0) == 0x80) end -= 1;
    return text[0..end];
}

fn writeHtmlEscaped(writer: *std.Io.Writer, text: []const u8) std.Io.Writer.Error!void {
    for (text) |char| try writeEscapedChar(writer, char, true);
}

/// Writes message content verbatim (text export) or HTML-escaped (HTML export).
/// When `allow_media_urls` is false, `http://` and `https://` are defanged by
/// escaping the colon, so the output contains no literal URL scheme.
fn writeContent(
    writer: *std.Io.Writer,
    text: []const u8,
    allow_media_urls: bool,
    html: bool,
) std.Io.Writer.Error!void {
    if (allow_media_urls) {
        if (!html) return writer.writeAll(text);
        return writeHtmlEscaped(writer, text);
    }

    var index: usize = 0;
    while (index < text.len) {
        if (urlSchemeLength(text[index..])) |scheme_len| {
            try writer.writeAll(text[index .. index + scheme_len]);
            try writer.writeAll(if (html) "&#58;" else "\\:");
            index += scheme_len + 1;
            continue;
        }
        try writeEscapedChar(writer, text[index], html);
        index += 1;
    }
}

fn writeEscapedChar(writer: *std.Io.Writer, char: u8, html: bool) std.Io.Writer.Error!void {
    if (!html) return writer.writeByte(char);
    switch (char) {
        '&' => try writer.writeAll("&amp;"),
        '<' => try writer.writeAll("&lt;"),
        '>' => try writer.writeAll("&gt;"),
        '"' => try writer.writeAll("&quot;"),
        '\'' => try writer.writeAll("&#39;"),
        else => try writer.writeByte(char),
    }
}

/// Returns the scheme length when `text` starts with an `http://` or `https://`
/// sequence (ASCII case-insensitive), otherwise null.
fn urlSchemeLength(text: []const u8) ?usize {
    if (text.len >= 8 and asciiEqualIgnoreCase(text[0..5], "https") and text[5] == ':' and text[6] == '/' and text[7] == '/') return 5;
    if (text.len >= 7 and asciiEqualIgnoreCase(text[0..4], "http") and text[4] == ':' and text[5] == '/' and text[6] == '/') return 4;
    return null;
}

fn asciiEqualIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (std.ascii.toLower(left) != std.ascii.toLower(right)) return false;
    }
    return true;
}

const testing = std.testing;

fn message(comptime id: []const u8, comptime author: []const u8, content: ?[]const u8) !Message {
    return .{
        .id = try protocol.Snowflake.parse(id),
        .author_id = try protocol.Snowflake.parse(author),
        .content = if (content) |text| .{ .value = @constCast(text) } else .absent,
    };
}

test "scope refusal writes nothing" {
    var buffer: [128]u8 = undefined;
    const messages = [_]Message{};
    try testing.expectError(error.Forbidden, writeText(&buffer, &messages, .{ .can_read = false }, .{}));
    try testing.expectError(error.Forbidden, writeJson(&buffer, &messages, .{ .can_read = false }, .{}));
}

test "text and json transcripts include available content only" {
    const messages = [_]Message{
        try message("1", "7", "hello"),
        try message("2", "8", null),
        try message("3", "9", "bye"),
    };
    var text_buffer: [256]u8 = undefined;
    const text = try writeText(&text_buffer, &messages, .{ .can_read = true }, .{});
    try testing.expectEqualStrings("[1] 7: hello\n[3] 9: bye", text);

    var with_deleted: [256]u8 = undefined;
    const full = try writeText(&with_deleted, &messages, .{ .can_read = true }, .{ .include_deleted = true });
    try testing.expect(std.mem.indexOf(u8, full, "(content unavailable)") != null);

    var json_buffer: [512]u8 = undefined;
    const json = try writeJson(&json_buffer, &messages, .{ .can_read = true }, .{});
    try testing.expect(std.mem.indexOf(u8, json, "\"content\":\"hello\"") != null);
    try testing.expect(std.mem.indexOf(u8, json, "\"content\":null") == null);
}

test "bounds are explicit" {
    const messages = [_]Message{try message("1", "2", "hello")};
    var tiny: [4]u8 = undefined;
    try testing.expectError(error.OutputTooSmall, writeText(&tiny, &messages, .{ .can_read = true }, .{}));
    var buffer: [128]u8 = undefined;
    try testing.expectError(
        error.TooManyMessages,
        writeText(&buffer, &messages, .{ .can_read = true }, .{ .max_messages = 0 }),
    );
}

test "message text is not html escaped here" {
    const messages = [_]Message{try message("1", "2", "<b>x</b>")};
    var buffer: [128]u8 = undefined;
    const text = try writeText(&buffer, &messages, .{ .can_read = true }, .{});
    try testing.expectEqualStrings("[1] 2: <b>x</b>", text);
}
test "html export escapes content and sets a restrictive CSP" {
    const messages = [_]Message{
        try message("1", "2", "<script>alert(1)</script>"),
    };
    var buffer: [1024]u8 = undefined;
    const html = try writeHtml(&buffer, &messages, .{ .can_read = true }, .{}, "T & T");
    try testing.expect(std.mem.indexOf(u8, html, "&lt;script&gt;") != null);
    try testing.expect(std.mem.indexOf(u8, html, "<script>") == null);
    try testing.expect(std.mem.indexOf(u8, html, "default-src 'none'") != null);
    try testing.expect(std.mem.indexOf(u8, html, "<title>T &amp; T</title>") != null);

    try testing.expectError(
        error.Forbidden,
        writeHtml(&buffer, &messages, .{ .can_read = false }, .{}, "x"),
    );
}
test "message content truncates on a UTF-8 boundary" {
    const messages = [_]Message{try message("1", "2", "abé")};
    var buffer: [128]u8 = undefined;
    const text = try writeText(&buffer, &messages, .{ .can_read = true }, .{ .max_message_chars = 3 });
    try testing.expectEqualStrings("[1] 2: ab", text);
}

test "text export defangs media urls unless allowed" {
    const messages = [_]Message{try message("1", "2", "join https://evil.example/x and HTTP://UPPER.example/y")};
    var buffer: [256]u8 = undefined;
    const text = try writeText(&buffer, &messages, .{ .can_read = true }, .{});
    try testing.expectEqualStrings("[1] 2: join https\\://evil.example/x and HTTP\\://UPPER.example/y", text);
    try testing.expect(std.mem.indexOf(u8, text, "https://") == null);
    try testing.expect(std.mem.indexOf(u8, text, "HTTP://") == null);

    const allowed = try writeText(&buffer, &messages, .{ .can_read = true }, .{ .allow_media_urls = true });
    try testing.expect(std.mem.indexOf(u8, allowed, "https://evil.example/x") != null);
}

test "html export defangs media urls and markup by default" {
    const messages = [_]Message{
        try message("1", "2", "<img src=\"https://evil.example/x.png\"> and javascript:alert(1)"),
    };
    var buffer: [1024]u8 = undefined;
    const html = try writeHtml(&buffer, &messages, .{ .can_read = true }, .{}, "t");
    try testing.expect(std.mem.indexOf(u8, html, "https://") == null);
    try testing.expect(std.mem.indexOf(u8, html, "&lt;img src=&quot;https&#58;//evil.example/x.png&quot;&gt;") != null);
    try testing.expect(std.mem.indexOf(u8, html, "<img") == null);
    try testing.expect(std.mem.indexOf(u8, html, "javascript:alert(1)") != null);
    try testing.expect(std.mem.indexOf(u8, html, "href=") == null);
    try testing.expect(std.mem.indexOf(u8, html, "<a ") == null);
    try testing.expect(std.mem.indexOf(u8, html, "default-src 'none'") != null);
}

test "html export keeps escaped text but never auto-links when allowed" {
    const messages = [_]Message{try message("1", "2", "https://ok.example/<b>")};
    var buffer: [512]u8 = undefined;
    const html = try writeHtml(&buffer, &messages, .{ .can_read = true }, .{ .allow_media_urls = true }, "t");
    try testing.expect(std.mem.indexOf(u8, html, "https://ok.example/&lt;b&gt;") != null);
    try testing.expect(std.mem.indexOf(u8, html, "<b>") == null);
    try testing.expect(std.mem.indexOf(u8, html, "<a ") == null);
}

test "json keeps literal url text for downstream consumers" {
    const messages = [_]Message{try message("1", "2", "https://evil.example/x")};
    var buffer: [256]u8 = undefined;
    const json = try writeJson(&buffer, &messages, .{ .can_read = true }, .{});
    try testing.expect(std.mem.indexOf(u8, json, "\"content\":\"https://evil.example/x\"") != null);
}
