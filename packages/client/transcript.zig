//! Permission-scoped transcript export.
//!
//! The caller verifies channel permissions (VIEW_CHANNEL and
//! READ_MESSAGE_HISTORY, plus any application rules) and passes `Scope`. This
//! module refuses to emit anything when `can_read` is false; it never fetches
//! messages or bypasses permissions. Output is bounded by both the caller's
//! buffer and `Options.max_bytes`, and message count by `Options.max_messages`.
//!
//! This is message data, not HTML. Callers that render HTML must escape it.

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
            writer.writeAll(truncateUtf8(content, options.max_message_chars)) catch return error.OutputTooSmall;
        } else {
            writer.writeAll("(content unavailable)") catch return error.OutputTooSmall;
        }
    }
    return writer.buffered();
}

/// Writes a streaming JSON transcript and returns the used slice.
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
            writeHtmlEscaped(&writer, truncateUtf8(content, options.max_message_chars)) catch return error.OutputTooSmall;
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
    for (text) |char| {
        switch (char) {
            '&' => try writer.writeAll("&amp;"),
            '<' => try writer.writeAll("&lt;"),
            '>' => try writer.writeAll("&gt;"),
            '"' => try writer.writeAll("&quot;"),
            '\'' => try writer.writeAll("&#39;"),
            else => try writer.writeByte(char),
        }
    }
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
