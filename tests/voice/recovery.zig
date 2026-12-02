//! Voice recovery and packaging-boundary contracts. These tests are local and
//! never open a voice socket, load a native library or contact Discord.

const std = @import("std");
const diszig = @import("diszig");
const voice = diszig.voice;

test "main-gateway close outcomes map to finite voice recovery" {
    var recovery = voice.recovery.Recovery.init(.{ .max_resume_attempts = 2, .max_reconnects = 2 });

    const resume_decision = recovery.onClose(4015);
    try std.testing.expect(resume_decision == .resume_session);
    switch (resume_decision) {
        .resume_session => |delay| try std.testing.expectEqual(@as(u32, 500), delay),
        else => return error.ExpectedResume,
    }

    const fresh = recovery.onClose(4006);
    try std.testing.expect(fresh == .reconnect);
    switch (fresh) {
        .reconnect => |delay| try std.testing.expectEqual(@as(u32, 500), delay),
        else => return error.ExpectedReconnect,
    }

    try std.testing.expectEqual(voice.recovery.Decision.stop, recovery.onClose(4014));
    try std.testing.expectEqual(voice.recovery.Decision.stop, recovery.onClose(4006));
}

test "kick or fatal close stops without a reconnect storm" {
    var recovery = voice.recovery.Recovery.init(.{ .max_reconnects = 3 });
    try std.testing.expectEqual(voice.recovery.Decision.stop, recovery.onClose(4004));
    try std.testing.expectEqual(voice.recovery.Decision.stop, recovery.onClose(4015));
    try std.testing.expectEqual(voice.recovery.Decision.stop, recovery.onClose(4006));
}

test "reconnect budget is finite under repeated failures" {
    var recovery = voice.recovery.Recovery.init(.{ .max_reconnects = 3, .base_delay_ms = 10, .max_delay_ms = 20 });
    var attempts: usize = 0;
    while (attempts < 3) : (attempts += 1) {
        const decision = recovery.onClose(4006);
        try std.testing.expect(decision == .reconnect);
        switch (decision) {
            .reconnect => |delay| try std.testing.expect(delay <= 20),
            else => return error.ExpectedReconnect,
        }
    }
    try std.testing.expectEqual(voice.recovery.Decision.stop, recovery.onClose(4006));
}

test "voice session clears secrets and stops after close" {
    var session = try voice.session.Session.init(1);
    const fatal = session.onClose(4014);
    switch (fatal) {
        .closed => |action| try std.testing.expectEqual(voice.gateway.CloseAction.stop, action),
        else => return error.ExpectedClosed,
    }
    try std.testing.expectEqual(@as(?[]const u8, null), session.secretKey());

    const resumable = session.onClose(4015);
    switch (resumable) {
        .closed => |action| try std.testing.expectEqual(voice.gateway.CloseAction.resume_session, action),
        else => return error.ExpectedClosed,
    }
}

test "DAVE transition session closes idempotently and never raises" {
    var session = try voice.transitions.Session.init(1);
    session.onClose();
    session.onClose();
}

test "unavailable native voice fails with a descriptive error" {
    try std.testing.expect(!voice.isAvailable());
    try std.testing.expectEqual(voice.Status.unavailable, voice.status);
    try std.testing.expectError(error.UnsupportedVoice, voice.require());
    try std.testing.expectEqual(@as(u8, 8), voice.documented_gateway_version);
}
