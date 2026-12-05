//! Minimal ticket/transcript workflow. Everything is local: the caller supplies
//! messages and has already authorized the read, the paginator control id is
//! derived from local state, and the publish result is a fake summary. Only the
//! final stdout buffer is written; no Discord request is made.
//!
//! A real bot would replace the fake publish result with a message create call
//! after checking `transcript.Scope.can_read` and the channel permissions.

const std = @import("std");
const diszig = @import("diszig");

const TicketMessage = struct {
    id: []const u8,
    author: []const u8,
    content: []const u8,
};

const PublishResult = struct {
    channel_id: u64,
    message_id: u64,
    pages: usize,
    transcript_bytes: usize,
    html_bytes: usize,
};

pub fn main(init: std.process.Init) !void {
    const rows = [_]TicketMessage{
        .{ .id = "101", .author = "7", .content = "I cannot open the download." },
        .{ .id = "102", .author = "9", .content = "Thanks, checking <b>now</b>." },
    };

    var messages: [rows.len]diszig.client.transcript.Message = undefined;
    for (rows, 0..) |row, index| {
        messages[index] = .{
            .id = try diszig.Snowflake.parse(row.id),
            .author_id = try diszig.Snowflake.parse(row.author),
            .content = .{ .value = @constCast(row.content) },
        };
    }

    const scope = diszig.client.transcript.Scope{ .can_read = true };
    var text_buffer: [1024]u8 = undefined;
    const text = try diszig.client.transcript.writeText(&text_buffer, &messages, scope, .{});
    var html_buffer: [4096]u8 = undefined;
    const html = try diszig.client.transcript.writeHtml(
        &html_buffer,
        &messages,
        scope,
        .{ .allow_media_urls = false },
        "Ticket 101",
    );

    const owner = try diszig.Snowflake.parse("7");
    var paginator = try diszig.client.pagination.Paginator.init(owner, 0x71C, 2, 0);
    var control_buffer: [100]u8 = undefined;
    const next_control = try paginator.encodeId(&control_buffer, "ticket", .next);
    _ = try paginator.handle("ticket", next_control, owner, 0);

    const publish = PublishResult{
        .channel_id = 55,
        .message_id = 9001,
        .pages = paginator.page_count,
        .transcript_bytes = text.len,
        .html_bytes = html.len,
    };

    var stdout_buffer: [512]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const out = &stdout.interface;
    try out.print(
        "transcript-text={d} html={d} control={s} page={d}/{d} publish={d}/{d}\n",
        .{
            publish.transcript_bytes,
            publish.html_bytes,
            next_control,
            paginator.page + 1,
            publish.pages,
            publish.channel_id,
            publish.message_id,
        },
    );
    try out.flush();
}
