//! Deterministic fuzzing for the versioned sharding IPC frame parser.
//!
//! Control frames carry opaque bounded payloads; arbitrary bytes must produce a
//! typed error, never a panic or an out-of-bounds read.

const std = @import("std");
const diszig = @import("diszig");
const ipc = diszig.sharding.ipc;

const iterations = 2000;
const max_input = 96;

fn randomBytes(random: std.Random, buffer: []u8) []u8 {
    const len = random.uintLessThan(usize, buffer.len + 1);
    random.bytes(buffer[0..len]);
    return buffer[0..len];
}

test "arbitrary bytes produce typed decode errors" {
    var prng = std.Random.DefaultPrng.init(0x1bc0_de01);
    const random = prng.random();
    var buffer: [max_input]u8 = undefined;

    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        const input = randomBytes(random, &buffer);
        if (ipc.decode(input, 4096)) |frame| {
            try std.testing.expectEqual(ipc.header_size + frame.payload.len, input.len);
        } else |_| {}
    }
}

test "incremental assembler rejects arbitrary chunks without panicking" {
    var prng = std.Random.DefaultPrng.init(0x1bc0_de02);
    const random = prng.random();
    var buffer: [max_input]u8 = undefined;
    var assembler_buffer: [128]u8 = undefined;

    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        var assembler = try ipc.Assembler.init(&assembler_buffer, 4096);
        const chunk = randomBytes(random, &buffer);
        _ = assembler.feed(chunk) catch {};
    }
}

test "valid frame round-trips and rejects trailing bytes" {
    var buffer: [64]u8 = undefined;
    const frame = try ipc.encode(&buffer, .{
        .kind = .command,
        .generation = 7,
        .correlation = 42,
    }, "payload");
    const decoded = try ipc.decode(frame, 4096);
    try std.testing.expectEqual(ipc.Kind.command, decoded.header.kind);
    try std.testing.expectEqual(@as(u64, 42), decoded.header.correlation);
    try std.testing.expectEqualStrings("payload", decoded.payload);
    try std.testing.expectError(error.InvalidFrame, ipc.decode(frame[0 .. frame.len - 1], 4096));
}
