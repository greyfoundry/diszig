//! Voice transport and control-driver contracts. No socket is opened here; the
//! endpoint builder and the Hello/Ready/session-description state transitions are
//! deterministic.

const std = @import("std");
const diszig = @import("diszig");
const voice = diszig.voice;

test "voice endpoint builds version 8 URL and rejects unsafe input" {
    var buffer: [640]u8 = undefined;
    try std.testing.expectEqualStrings(
        "wss://voice.example:443/?v=8",
        try voice.transport.buildUrl("voice.example:443", &buffer),
    );
    try std.testing.expectError(error.InvalidEndpoint, voice.transport.buildUrl("wss://voice.example", &buffer));
    try std.testing.expectError(error.InvalidEndpoint, voice.transport.buildUrl("voice.example/path", &buffer));
    try std.testing.expectError(error.InvalidEndpoint, voice.transport.buildUrl("voice.example\r\nX: y", &buffer));
    try std.testing.expectError(error.InvalidEndpoint, voice.transport.buildUrl("", &buffer));
}

fn nextEvent(driver: *voice.transport.Driver, arena: *std.heap.ArenaAllocator, text: []const u8) !voice.transport.Event {
    const event = try driver.onText(arena.allocator(), text);
    return event;
}

test "driver walks hello, ready, session description and heartbeat" {
    var driver = try voice.transport.Driver.init(1, 4096);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const hello = try nextEvent(&driver, &arena, "{\"op\":8,\"d\":{\"heartbeat_interval\":100,\"version\":8}}");
    switch (hello) {
        .action => |action| try std.testing.expect(action == .send_identify),
        else => return error.ExpectedAction,
    }

    const ready = try nextEvent(
        &driver,
        &arena,
        "{\"op\":2,\"d\":{\"ssrc\":1,\"ip\":\"127.0.0.1\",\"port\":50000,\"modes\":[\"aead_xchacha20_poly1305_rtpsize\"]}}",
    );
    switch (ready) {
        .action => |action| switch (action) {
            .ready => |value| {
                try std.testing.expectEqual(@as(u32, 1), value.ssrc);
                try std.testing.expectEqual(@as(u16, 50000), value.port);
            },
            else => return error.ExpectedReady,
        },
        else => return error.ExpectedAction,
    }

    const secret = "{\"op\":4,\"d\":{\"mode\":\"aead_xchacha20_poly1305_rtpsize\",\"secret_key\":[" ++
        "0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]}}";
    const established = try nextEvent(&driver, &arena, secret);
    switch (established) {
        .action => |action| try std.testing.expect(action == .established),
        else => return error.ExpectedAction,
    }

    const heartbeat = driver.heartbeat(0) orelse return error.ExpectedHeartbeat;
    try std.testing.expect(heartbeat == .send_heartbeat);
}

test "driver keeps binary DAVE frames and unknown control raw" {
    var driver = try voice.transport.Driver.init(1, 4096);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const binary = driver.onBinary("dave-frame");
    switch (binary) {
        .binary => |payload| try std.testing.expectEqualStrings("dave-frame", payload),
        else => return error.ExpectedBinary,
    }

    const unknown = try nextEvent(&driver, &arena, "{\"op\":15,\"d\":{\"any\":0}}");
    switch (unknown) {
        .raw_text => |raw| try std.testing.expectEqual(@as(u8, 15), raw.op),
        else => return error.ExpectedRaw,
    }
}

test "driver closes with voice close classification" {
    var driver = try voice.transport.Driver.init(1, 4096);
    const closed = driver.onClose(4015);
    switch (closed) {
        .action => |action| switch (action) {
            .closed => |value| try std.testing.expectEqual(voice.gateway.CloseAction.resume_session, value),
            else => return error.ExpectedClosed,
        },
        else => return error.ExpectedAction,
    }
    try std.testing.expectEqual(voice.recovery.Decision.stop, driver.recoveryDecision(4014));
}
