//! Bounded in-memory attachment facade for message creation.
//!
//! `writeBody` frames the caller's already-serialized `payload_json` and the
//! bytes of in-memory files as `multipart/form-data`. No path is opened,
//! stat'ed or retained: the caller reads the files and passes the bytes. Every
//! slice is borrowed for the duration of the call only; nothing is allocated
//! and nothing is copied out.
//!
//! All bounds are checked before the first byte reaches the writer, so a
//! rejected upload leaves the writer untouched and the caller can report a
//! validation error without a partial request.
//!
//! An entry with `id` set is a retained attachment from a message edit: it must
//! carry no bytes and produces no file part, because Discord reads retained
//! attachments from `payload_json.attachments` by id. `description` is payload
//! metadata as well and is not part of the framing. File parts are indexed over
//! the entries that are actually uploaded, so a retained entry never shifts
//! `files[n]`.

const std = @import("std");
const protocol = @import("protocol");
const rest = @import("rest");

const Snowflake = protocol.Snowflake;

/// Discord allows 10 files per message and caps attachment descriptions at
/// 1024 characters. The byte defaults leave headroom under the 25 MiB message
/// ceiling so a caller can keep the documented limits instead of guessing.
pub const Options = struct {
    max_files: usize = 10,
    max_file_bytes: usize = 8 * 1024 * 1024,
    max_total_bytes: usize = 24 * 1024 * 1024,
    max_filename_bytes: usize = 100,
};

pub const Upload = struct {
    /// Filename shown in Discord; empty is only valid for a retained
    /// attachment (`id != null`). Path separators and CR/LF are rejected.
    filename: []const u8,
    /// Content type of an uploaded file part; ignored for a retained entry.
    content_type: []const u8,
    /// File bytes. Empty for a retained attachment, which is never framed.
    bytes: []const u8,
    /// Payload metadata (`attachments[n].description`), not a part header.
    description: ?[]const u8 = null,
    /// Existing attachment id to retain on edit; null for a new upload.
    id: ?Snowflake = null,
};

pub const Error = error{
    InvalidBoundary,
    InvalidFilename,
    FilenameTooLong,
    InvalidContentType,
    InvalidAttachmentId,
    RetainedAttachmentHasBytes,
    DescriptionTooLong,
    TooManyFiles,
    FileTooLarge,
    TotalTooLarge,
    PayloadTooLarge,
    BoundaryCollision,
    BufferTooSmall,
    WriteFailed,
};

const content_type_prefix = "multipart/form-data; boundary=";
const content_type_buffer_bytes = content_type_prefix.len + max_boundary_bytes;

const max_boundary_bytes = 70;
const max_content_type_bytes = 128;
const max_description_bytes = 1024;

/// Writes `payload_json` as the first part and every uploaded file as
/// `files[0]`, `files[1]`, ... Retained attachments are skipped.
pub fn writeBody(
    writer: *std.Io.Writer,
    payload_json: []const u8,
    uploads: []const Upload,
    boundary: []const u8,
    options: Options,
) Error!void {
    try validate(payload_json, uploads, boundary, options);

    try writeAll(writer, "--");
    try writeAll(writer, boundary);
    try writeAll(writer, "\r\nContent-Disposition: form-data; name=\"payload_json\"\r\nContent-Type: application/json\r\n\r\n");
    try writeAll(writer, payload_json);
    try writeAll(writer, "\r\n");

    var file_index: usize = 0;
    for (uploads) |upload| {
        if (upload.id != null) continue;

        try writeAll(writer, "--");
        try writeAll(writer, boundary);
        try writeAll(writer, "\r\nContent-Disposition: form-data; name=\"files[");
        writer.print("{d}", .{file_index}) catch return error.WriteFailed;
        try writeAll(writer, "]\"; filename=");
        try writeQuoted(writer, upload.filename);
        try writeAll(writer, "\r\nContent-Type: ");
        try writeAll(writer, upload.content_type);
        try writeAll(writer, "\r\n\r\n");
        try writeAll(writer, upload.bytes);
        try writeAll(writer, "\r\n");
        file_index += 1;
    }

    try writeAll(writer, "--");
    try writeAll(writer, boundary);
    try writeAll(writer, "--\r\n");
}

/// Exact framed length, so a caller can size the `body_buffer` handed to
/// `send`. Validation runs here too; the writer is only counted, not retained.
pub fn bodyLen(
    payload_json: []const u8,
    uploads: []const Upload,
    boundary: []const u8,
    options: Options,
) Error!usize {
    var buffer: [256]u8 = undefined;
    var discarding = std.Io.Writer.Discarding.init(&buffer);
    try writeBody(&discarding.writer, payload_json, uploads, boundary, options);
    return @intCast(discarding.fullCount());
}

/// Formats the request header value for `boundary`. The returned slice points
/// into `buffer`.
pub fn contentType(buffer: []u8, boundary: []const u8) Error![]const u8 {
    if (!validBoundary(boundary)) return error.InvalidBoundary;
    if (buffer.len < content_type_prefix.len + boundary.len) return error.BufferTooSmall;
    @memcpy(buffer[0..content_type_prefix.len], content_type_prefix);
    @memcpy(buffer[content_type_prefix.len .. content_type_prefix.len + boundary.len], boundary);
    return buffer[0 .. content_type_prefix.len + boundary.len];
}

/// Frames the body into `body_buffer` and sends it through the REST
/// create-message endpoint. Both buffers stay caller-owned and must remain
/// valid for the whole request; use `bodyLen` to size `body_buffer`. The
/// endpoint owns retry/idempotency policy: an upload is a non-idempotent write
/// and is never replayed blindly after an ambiguous transport error.
pub fn send(
    client: *rest.Client,
    path_buffer: []u8,
    body_buffer: []u8,
    channel_id: Snowflake,
    payload_json: []const u8,
    uploads: []const Upload,
    boundary: []const u8,
    options: Options,
) !rest.Response {
    return sendWith(
        rest.endpoints.messages.createMessage,
        client,
        path_buffer,
        body_buffer,
        channel_id,
        payload_json,
        uploads,
        boundary,
        options,
    );
}

/// Framing glue shared by `send`. `create_message` is the REST endpoint; tests
/// inject a fake to assert the body and header without a socket.
fn sendWith(
    comptime create_message: anytype,
    client: anytype,
    path_buffer: []u8,
    body_buffer: []u8,
    channel_id: anytype,
    payload_json: []const u8,
    uploads: []const Upload,
    boundary: []const u8,
    options: Options,
) !rest.Response {
    var content_type_buffer: [content_type_buffer_bytes]u8 = undefined;
    const header = try contentType(&content_type_buffer, boundary);

    var writer = std.Io.Writer.fixed(body_buffer);
    try writeBody(&writer, payload_json, uploads, boundary, options);

    return create_message(client, path_buffer, channel_id, writer.buffered(), header);
}

fn validate(
    payload_json: []const u8,
    uploads: []const Upload,
    boundary: []const u8,
    options: Options,
) Error!void {
    if (!validBoundary(boundary)) return error.InvalidBoundary;
    if (payload_json.len > options.max_total_bytes) return error.PayloadTooLarge;

    var total: usize = 0;
    var files: usize = 0;
    for (uploads) |upload| {
        if (upload.description) |description| {
            if (description.len > max_description_bytes) return error.DescriptionTooLong;
        }

        if (upload.filename.len > 0) {
            try checkFilename(upload.filename, options.max_filename_bytes);
        }

        if (upload.id) |id| {
            if (id.toU64() == 0) return error.InvalidAttachmentId;
            if (upload.bytes.len != 0) return error.RetainedAttachmentHasBytes;
            continue;
        }

        if (upload.filename.len == 0) return error.InvalidFilename;
        if (!validContentType(upload.content_type)) return error.InvalidContentType;
        if (upload.bytes.len > options.max_file_bytes) return error.FileTooLarge;

        total = std.math.add(usize, total, upload.bytes.len) catch return error.TotalTooLarge;
        if (total > options.max_total_bytes) return error.TotalTooLarge;

        files += 1;
        if (files > options.max_files) return error.TooManyFiles;
    }

    if (containsDelimiter(boundary, payload_json)) return error.BoundaryCollision;
    for (uploads) |upload| {
        if (upload.id != null) continue;
        if (containsDelimiter(boundary, upload.bytes)) return error.BoundaryCollision;
    }
}

fn checkFilename(filename: []const u8, max_filename_bytes: usize) Error!void {
    if (filename.len > max_filename_bytes) return error.FilenameTooLong;
    for (filename) |c| {
        // CR/LF would forge a part header and a path separator would leak the
        // caller's local directory into the attachment name.
        if (c == '\r' or c == '\n' or c == 0 or c == '/' or c == '\\') {
            return error.InvalidFilename;
        }
    }
}

fn validContentType(value: []const u8) bool {
    if (value.len == 0 or value.len > max_content_type_bytes) return false;
    for (value) |c| {
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

fn validBoundary(boundary: []const u8) bool {
    if (boundary.len == 0 or boundary.len > max_boundary_bytes) return false;
    for (boundary) |c| {
        if (c == '\r' or c == '\n' or c == 0) return false;
    }
    return true;
}

/// True when `data` contains the actual delimiter line prefix `--boundary`.
fn containsDelimiter(boundary: []const u8, data: []const u8) bool {
    var index: usize = 0;
    while (std.mem.indexOfPos(u8, data, index, "--")) |position| {
        const start = position + 2;
        if (start + boundary.len <= data.len and
            std.mem.eql(u8, data[start .. start + boundary.len], boundary))
        {
            return true;
        }
        index = position + 1;
    }
    return false;
}

fn writeQuoted(writer: *std.Io.Writer, value: []const u8) Error!void {
    try writeAll(writer, "\"");
    for (value) |c| {
        if (c == '"' or c == '\\') try writeAll(writer, "\\");
        writer.writeByte(c) catch return error.WriteFailed;
    }
    try writeAll(writer, "\"");
}

fn writeAll(writer: *std.Io.Writer, bytes: []const u8) Error!void {
    writer.writeAll(bytes) catch return error.WriteFailed;
}

test "writeBody frames payload first and files in order" {
    var buffer: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const uploads = [_]Upload{
        .{
            .filename = "a b.txt",
            .content_type = "text/plain",
            .bytes = "one",
            .description = "first file",
        },
        .{
            .filename = "quote\".txt",
            .content_type = "text/plain",
            .bytes = "two",
        },
    };

    try writeBody(&writer, "{\"content\":\"hi\"}", &uploads, "BOUND", .{});

    try std.testing.expectEqualStrings(
        "--BOUND\r\n" ++
            "Content-Disposition: form-data; name=\"payload_json\"\r\n" ++
            "Content-Type: application/json\r\n" ++
            "\r\n" ++
            "{\"content\":\"hi\"}\r\n" ++
            "--BOUND\r\n" ++
            "Content-Disposition: form-data; name=\"files[0]\"; filename=\"a b.txt\"\r\n" ++
            "Content-Type: text/plain\r\n" ++
            "\r\n" ++
            "one\r\n" ++
            "--BOUND\r\n" ++
            "Content-Disposition: form-data; name=\"files[1]\"; filename=\"quote\\\".txt\"\r\n" ++
            "Content-Type: text/plain\r\n" ++
            "\r\n" ++
            "two\r\n" ++
            "--BOUND--\r\n",
        writer.buffered(),
    );
    try std.testing.expectEqual(writer.buffered().len, try bodyLen("{\"content\":\"hi\"}", &uploads, "BOUND", .{}));
}

test "retained attachments are not framed and do not shift file indices" {
    var buffer: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const uploads = [_]Upload{
        .{ .filename = "", .content_type = "", .bytes = "", .id = Snowflake.fromU64(7) },
        .{ .filename = "new.txt", .content_type = "text/plain", .bytes = "x" },
    };

    try writeBody(&writer, "{}", &uploads, "B", .{});

    const body = writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, body, "name=\"files[0]\"; filename=\"new.txt\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, body, "files[1]") == null);
    try std.testing.expect(std.mem.endsWith(u8, body, "--B--\r\n"));
}

test "count, byte and filename bounds are enforced before writing" {
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const two = [_]Upload{
        .{ .filename = "a", .content_type = "text/plain", .bytes = "" },
        .{ .filename = "b", .content_type = "text/plain", .bytes = "" },
    };
    try std.testing.expectError(
        error.TooManyFiles,
        writeBody(&writer, "{}", &two, "B", .{ .max_files = 1 }),
    );

    writer = std.Io.Writer.fixed(&buffer);
    const big = [_]Upload{.{ .filename = "a", .content_type = "text/plain", .bytes = "abcd" }};
    try std.testing.expectError(
        error.FileTooLarge,
        writeBody(&writer, "{}", &big, "B", .{ .max_file_bytes = 3 }),
    );
    try std.testing.expectError(
        error.TotalTooLarge,
        writeBody(&writer, "{}", &big, "B", .{ .max_total_bytes = 3 }),
    );

    writer = std.Io.Writer.fixed(&buffer);
    const long_name = [_]Upload{.{ .filename = "abcdef", .content_type = "text/plain", .bytes = "x" }};
    try std.testing.expectError(
        error.FilenameTooLong,
        writeBody(&writer, "{}", &long_name, "B", .{ .max_filename_bytes = 5 }),
    );
    try std.testing.expectError(
        error.PayloadTooLarge,
        writeBody(&writer, "{\"content\":\"too long\"}", &.{}, "B", .{ .max_total_bytes = 4 }),
    );

    // A rejected body never reaches the writer.
    try std.testing.expectEqual(@as(usize, 0), writer.buffered().len);
}

test "filenames and content types cannot inject part headers" {
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const newline_name = [_]Upload{.{ .filename = "a\r\nb", .content_type = "text/plain", .bytes = "x" }};
    try std.testing.expectError(error.InvalidFilename, writeBody(&writer, "{}", &newline_name, "B", .{}));

    writer = std.Io.Writer.fixed(&buffer);
    const path_name = [_]Upload{.{ .filename = "C:\\secret.txt", .content_type = "text/plain", .bytes = "x" }};
    try std.testing.expectError(error.InvalidFilename, writeBody(&writer, "{}", &path_name, "B", .{}));

    writer = std.Io.Writer.fixed(&buffer);
    const bad_type = [_]Upload{.{ .filename = "a", .content_type = "text/plain\r\nX: y", .bytes = "x" }};
    try std.testing.expectError(error.InvalidContentType, writeBody(&writer, "{}", &bad_type, "B", .{}));

    writer = std.Io.Writer.fixed(&buffer);
    try std.testing.expectError(error.InvalidBoundary, writeBody(&writer, "{}", &.{}, "bad\r\n", .{}));
}

test "boundary collisions in payload or file bytes are rejected" {
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    try std.testing.expectError(
        error.BoundaryCollision,
        writeBody(&writer, "{\"content\":\"--BOUND\"}", &.{}, "BOUND", .{}),
    );
    try std.testing.expectEqual(@as(usize, 0), writer.buffered().len);

    writer = std.Io.Writer.fixed(&buffer);
    const colliding = [_]Upload{.{ .filename = "a", .content_type = "text/plain", .bytes = "x--BOUNDy" }};
    try std.testing.expectError(
        error.BoundaryCollision,
        writeBody(&writer, "{}", &colliding, "BOUND", .{}),
    );

    // A bare boundary without the delimiter is not a collision.
    writer = std.Io.Writer.fixed(&buffer);
    const harmless = [_]Upload{.{ .filename = "a", .content_type = "text/plain", .bytes = "BOUND" }};
    try writeBody(&writer, "{}", &harmless, "BOUND", .{});
}

test "retained entries reject bytes and zero ids" {
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const with_bytes = [_]Upload{.{ .filename = "", .content_type = "", .bytes = "x", .id = Snowflake.fromU64(1) }};
    try std.testing.expectError(
        error.RetainedAttachmentHasBytes,
        writeBody(&writer, "{}", &with_bytes, "B", .{}),
    );

    writer = std.Io.Writer.fixed(&buffer);
    const zero_id = [_]Upload{.{ .filename = "", .content_type = "", .bytes = "", .id = Snowflake.fromU64(0) }};
    try std.testing.expectError(error.InvalidAttachmentId, writeBody(&writer, "{}", &zero_id, "B", .{}));
}

test "contentType formats the multipart header and rejects bad buffers" {
    var buffer: [content_type_buffer_bytes]u8 = undefined;
    try std.testing.expectEqualStrings(
        "multipart/form-data; boundary=abc",
        try contentType(&buffer, "abc"),
    );

    var small: [8]u8 = undefined;
    try std.testing.expectError(error.BufferTooSmall, contentType(&small, "abc"));
    try std.testing.expectError(error.InvalidBoundary, contentType(&buffer, ""));
}

const FakeEndpoint = struct {
    body: []const u8 = "",
    content_type: []const u8 = "",
    channel_id: Snowflake = Snowflake.fromU64(0),
};

fn fakeCreateMessage(
    capture: *FakeEndpoint,
    path_buffer: []u8,
    channel_id: Snowflake,
    body: []const u8,
    content_type: []const u8,
) !rest.Response {
    _ = path_buffer;
    capture.body = body;
    capture.content_type = content_type;
    capture.channel_id = channel_id;
    return .{
        .status = 200,
        .body = try std.testing.allocator.dupe(u8, "{}"),
        .allocator = std.testing.allocator,
    };
}

test "sendWith frames the body and forwards the multipart content type" {
    var capture = FakeEndpoint{};
    var path_buffer: [64]u8 = undefined;
    var body_buffer: [512]u8 = undefined;
    const uploads = [_]Upload{.{ .filename = "a.txt", .content_type = "text/plain", .bytes = "abc" }};

    var response = try sendWith(
        fakeCreateMessage,
        &capture,
        &path_buffer,
        &body_buffer,
        Snowflake.fromU64(42),
        "{\"content\":\"hi\"}",
        &uploads,
        "XYZ",
        .{},
    );
    defer response.deinit();

    try std.testing.expectEqual(@as(u16, 200), response.status);
    try std.testing.expectEqual(@as(u64, 42), capture.channel_id.toU64());
    try std.testing.expectEqualStrings("multipart/form-data; boundary=XYZ", capture.content_type);
    try std.testing.expect(std.mem.startsWith(u8, capture.body, "--XYZ\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, capture.body, "files[0]") != null);
    try std.testing.expect(std.mem.endsWith(u8, capture.body, "--XYZ--\r\n"));
}

test "send binds the REST create-message endpoint" {
    // Compile-time only: referencing the facade forces its signature and body
    // analysis against the real endpoint, without opening a socket.
    _ = &send;
}

test "sendWith reports framing errors and never calls the endpoint" {
    var capture = FakeEndpoint{};
    var path_buffer: [64]u8 = undefined;
    var body_buffer: [64]u8 = undefined;
    const uploads = [_]Upload{.{ .filename = "a\r\nb", .content_type = "text/plain", .bytes = "x" }};

    try std.testing.expectError(
        error.InvalidFilename,
        sendWith(
            fakeCreateMessage,
            &capture,
            &path_buffer,
            &body_buffer,
            Snowflake.fromU64(1),
            "{}",
            &uploads,
            "B",
            .{},
        ),
    );
    try std.testing.expectEqual(@as(usize, 0), capture.content_type.len);
}
