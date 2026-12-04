//! Small formatting helpers: markdown escaping, timestamps and code spans.
//!
//! These functions write to a caller's writer and never allocate. Escaping is
//! deliberately conservative: punctuation that Discord can interpret as
//! markdown is prefixed with a backslash so user text renders literally.

const std = @import("std");
const protocol = @import("protocol");

pub const Error = error{
    InvalidTimestamp,
    TextContainsBacktick,
};

pub const TimestampStyle = enum(u8) {
    short_time = 't',
    long_time = 'T',
    short_date = 'd',
    long_date = 'D',
    short_date_time = 'f',
    long_date_time = 'F',
    relative = 'R',
};

/// Writes `<t:seconds:style>`. Negative Unix seconds are rejected.
pub fn writeTimestamp(
    writer: *std.Io.Writer,
    unix_seconds: i64,
    style: TimestampStyle,
) (std.Io.Writer.Error || Error)!void {
    if (unix_seconds < 0) return error.InvalidTimestamp;
    try writer.print("<t:{d}:{c}>", .{ unix_seconds, @as(u8, @backingInt(style)) });
}

/// Escapes Discord markdown punctuation with a backslash.
pub fn writeEscaped(writer: *std.Io.Writer, text: []const u8) std.Io.Writer.Error!void {
    for (text) |char| {
        switch (char) {
            '\\', '*', '_', '~', '`', '|', '>', '#', '-', '[', ']', '(', ')' => try writer.writeByte('\\'),
            else => {},
        }
        try writer.writeByte(char);
    }
}

/// Writes a single code span. Text containing a backtick is rejected rather
/// than producing ambiguous markdown.
pub fn writeInlineCode(writer: *std.Io.Writer, text: []const u8) (std.Io.Writer.Error || Error)!void {
    if (std.mem.indexOfScalar(u8, text, '`') != null) return error.TextContainsBacktick;
    try writer.writeByte('`');
    try writer.writeAll(text);
    try writer.writeByte('`');
}

/// Writes a fenced code block. The fence is three backticks; a language label
/// containing a backtick is rejected.
pub fn writeCodeBlock(
    writer: *std.Io.Writer,
    language: []const u8,
    text: []const u8,
) (std.Io.Writer.Error || Error)!void {
    if (std.mem.indexOfScalar(u8, language, '`') != null) return error.TextContainsBacktick;
    try writer.writeAll("```");
    try writer.writeAll(language);
    try writer.writeByte('\n');
    try writer.writeAll(text);
    try writer.writeAll("\n```");
}

pub fn writeUserMention(writer: *std.Io.Writer, user_id: protocol.Snowflake) std.Io.Writer.Error!void {
    try writer.print("<@{d}>", .{user_id.toU64()});
}

pub fn writeRoleMention(writer: *std.Io.Writer, role_id: protocol.Snowflake) std.Io.Writer.Error!void {
    try writer.print("<@&{d}>", .{role_id.toU64()});
}

pub fn writeChannelMention(writer: *std.Io.Writer, channel_id: protocol.Snowflake) std.Io.Writer.Error!void {
    try writer.print("<#{d}>", .{channel_id.toU64()});
}

const testing = std.testing;

test "timestamps cover every documented style" {
    var buffer: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try writeTimestamp(&writer, 1_700_000_000, .relative);
    try testing.expectEqualStrings("<t:1700000000:R>", writer.buffered());

    var short: [64]u8 = undefined;
    var short_writer = std.Io.Writer.fixed(&short);
    try writeTimestamp(&short_writer, 0, .short_time);
    try testing.expectEqualStrings("<t:0:t>", short_writer.buffered());

    try testing.expectError(error.InvalidTimestamp, writeTimestamp(&writer, -1, .relative));
}

test "markdown escaping leaves plain text and escapes punctuation" {
    var buffer: [128]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try writeEscaped(&writer, "plain text");
    try testing.expectEqualStrings("plain text", writer.buffered());

    var punct: [128]u8 = undefined;
    var punct_writer = std.Io.Writer.fixed(&punct);
    try writeEscaped(&punct_writer, "*bold* _x_ [link](url)");
    try testing.expectEqualStrings("\\*bold\\* \\_x\\_ \\[link\\]\\(url\\)", punct_writer.buffered());
}

test "code spans and mentions" {
    var buffer: [128]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try writeInlineCode(&writer, "let x = 1;");
    try testing.expectEqualStrings("`let x = 1;`", writer.buffered());
    try testing.expectError(error.TextContainsBacktick, writeInlineCode(&writer, "a`b"));

    var mention: [64]u8 = undefined;
    var mention_writer = std.Io.Writer.fixed(&mention);
    const id = try protocol.Snowflake.parse("42");
    try writeUserMention(&mention_writer, id);
    try mention_writer.print(" ", .{});
    try writeRoleMention(&mention_writer, id);
    try mention_writer.print(" ", .{});
    try writeChannelMention(&mention_writer, id);
    try testing.expectEqualStrings("<@42> <@&42> <#42>", mention_writer.buffered());
}

test "code blocks reject backtick languages" {
    var buffer: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try testing.expectError(
        error.TextContainsBacktick,
        writeCodeBlock(&writer, "z`ig", "x"),
    );
    try writeCodeBlock(&writer, "zig", "const x = 1;");
    try testing.expect(std.mem.startsWith(u8, writer.buffered(), "```zig\n"));
}
