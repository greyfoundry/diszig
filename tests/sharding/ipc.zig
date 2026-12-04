//! Control IPC framing contracts.

const std = @import("std");
const diszig = @import("diszig");
const ipc = diszig.sharding.ipc;
const rest_sync = diszig.sharding.rest_sync;

test "encoded frames carry bounded control metadata" {
    var buffer: [128]u8 = undefined;
    const encoded = try ipc.encode(&buffer, .{
        .kind = .drain,
        .generation = 7,
        .correlation = 9,
        .deadline_ms = 500,
    }, "now");
    const frame = try ipc.decode(encoded, 128);
    try std.testing.expectEqual(ipc.Kind.drain, frame.header.kind);
    try std.testing.expectEqual(@as(u32, 7), frame.header.generation);
    try std.testing.expectEqual(@as(u64, 500), frame.header.deadline_ms);
}

test "partial frames assemble and bad versions close" {
    var source: [128]u8 = undefined;
    const encoded = try ipc.encode(&source, .{ .kind = .hello }, "x");
    var storage: [128]u8 = undefined;
    var assembler = try ipc.Assembler.init(&storage, 128);
    for (encoded[0 .. encoded.len / 2]) |byte| {
        try std.testing.expect((try assembler.feed(&.{byte})) == null);
    }
    const frame = try assembler.feed(encoded[encoded.len / 2 ..]);
    try std.testing.expectEqualStrings("x", frame.?.payload);

    try std.testing.expectError(error.ShortBuffer, ipc.Assembler.init(&.{}, 0));
}

test "bounded mailbox and pending correlation" {
    var mailbox = try ipc.Mailbox.init(std.testing.allocator, 2, 32);
    defer mailbox.deinit();
    try mailbox.push(.{ .kind = .event }, "a");
    try mailbox.push(.{ .kind = .event }, "b");
    try std.testing.expectError(error.QueueFull, mailbox.push(.{ .kind = .event }, "c"));

    var backing: [2]ipc.Pending.Entry = undefined;
    var pending = try ipc.Pending.init(&backing);
    try pending.register(1, 2, 0);
    try std.testing.expectError(error.StaleGeneration, pending.resolve(1, 1, 0));
}

test "new REST control kinds are control messages and unknown frames fail closed" {
    var buffer: [128]u8 = undefined;
    const encoded = try ipc.encode(&buffer, .{
        .kind = .rest_report,
        .generation = 1,
    }, "x");
    const frame = try ipc.decode(encoded, 128);
    try std.testing.expectEqual(ipc.Kind.rest_report, frame.header.kind);
    try std.testing.expect(frame.header.kind.isControl());

    // An older reader sees an unknown kind and rejects it rather than guessing.
    var header: [ipc.header_size]u8 = @splat(0);
    header[0] = ipc.version;
    header[1] = 0xFE;
    try std.testing.expectError(error.InvalidKind, ipc.decode(&header, 64));

    // Unknown outer frame versions are still rejected cleanly.
    header[0] = ipc.version + 1;
    header[1] = @backingInt(ipc.Kind.rest_report);
    try std.testing.expectError(error.InvalidVersion, ipc.decode(&header, 64));
}

test "oversized and unknown REST payloads fail closed" {
    var payload: [rest_sync.max_payload_len]u8 = @splat(0);
    payload[0] = rest_sync.version + 1;
    try std.testing.expectError(error.InvalidVersion, rest_sync.decode(&payload));

    payload[0] = rest_sync.version;
    payload[1] = 0xFF;
    try std.testing.expectError(error.InvalidOp, rest_sync.decode(payload[0..4]));

    // A valid op with the wrong exact length is not coerced into a message.
    payload[1] = @backingInt(rest_sync.Op.report_global_429);
    try std.testing.expectError(error.InvalidLength, rest_sync.decode(&payload));

    // A control frame may not exceed the consumer's frame bound.
    var oversized_header: [ipc.header_size]u8 = @splat(0);
    oversized_header[0] = ipc.version;
    oversized_header[1] = @backingInt(ipc.Kind.rest_report);
    std.mem.writeInt(u32, oversized_header[24..28], 4_096, .little);
    try std.testing.expectError(error.FrameTooLarge, ipc.decode(&oversized_header, 64));
}
