//! Deterministic mutation fuzzing for JSON and Gateway compression parsing.
//!
//! The corpus is generated locally from a fixed seed, so failures are
//! reproducible without a live connection or external fuzzer. A parser may
//! reject any input; the contract under test is that it never panics, reads out
//! of bounds or accepts an input beyond the configured bound.

const std = @import("std");
const diszig = @import("diszig");

const iterations = 2000;
const max_input = 256;

fn randomBytes(random: std.Random, buffer: []u8) []u8 {
    const len = random.uintLessThan(usize, buffer.len + 1);
    random.bytes(buffer[0..len]);
    return buffer[0..len];
}

test "malformed JSON never panics and stays bounded" {
    var prng = std.Random.DefaultPrng.init(0x5eed_1234);
    const random = prng.random();
    var buffer: [max_input]u8 = undefined;

    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        const input = randomBytes(random, &buffer);
        _ = diszig.protocol.json.checkDepth(input, 128) catch {};
        var parsed = diszig.protocol.json.parseBounded(
            std.json.Value,
            std.testing.allocator,
            input,
            max_input,
            .{},
        ) catch continue;
        parsed.deinit();
    }
}

test "deep nesting is rejected before the parser allocates" {
    var buffer: [260]u8 = undefined;
    @memset(buffer[0..129], '[');
    @memset(buffer[129..258], ']');
    try std.testing.expectError(
        error.NestingTooDeep,
        diszig.protocol.json.parseBounded(std.json.Value, std.testing.allocator, buffer[0..258], 260, .{}),
    );
}

test "prefix-truncated JSON is rejected" {
    const fixtures = [_][]const u8{
        "{\"a\":",
        "{\"a\": [1, 2",
        "[{\"a\": null}",
        "{\"content\":\"hello\"",
    };
    for (fixtures) |fixture| {
        var parsed = diszig.protocol.json.parseBounded(
            std.json.Value,
            std.testing.allocator,
            fixture,
            1024,
            .{},
        ) catch continue;
        parsed.deinit();
        try std.testing.expect(false);
    }
}

test "valid fixture parses with bounded depth" {
    var parsed = try diszig.protocol.json.parseBounded(
        std.json.Value,
        std.testing.allocator,
        "{\"op\":0,\"t\":\"READY\",\"s\":1,\"d\":{\"v\":10}}",
        1024,
        .{},
    );
    defer parsed.deinit();
    try std.testing.expectEqual(@as(i64, 0), parsed.value.object.get("op").?.integer);
}

test "random compressed bytes are rejected without panicking" {
    var prng = std.Random.DefaultPrng.init(0xc0ff_ee01);
    const random = prng.random();
    var buffer: [max_input]u8 = undefined;

    var index: usize = 0;
    while (index < iterations) : (index += 1) {
        const input = randomBytes(random, &buffer);
        var inflater: diszig.gateway.compression.Inflater = undefined;
        try inflater.init(std.testing.allocator, 4096);
        defer inflater.deinit();
        _ = inflater.feed(input) catch {};
        try std.testing.expect(inflater.message().len <= 4096);
    }
}
