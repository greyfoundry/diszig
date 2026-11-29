//! Control IPC framing contracts.

const std = @import("std");
const diszig = @import("diszig");
const ipc = diszig.sharding.ipc;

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
