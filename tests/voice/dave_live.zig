//! Live DAVE coordinator contracts with a deterministic fake backend.
//!
//! These tests never link libdave, open a socket or contact Discord. The fake
//! backend records call order and derives frame bytes from the epoch, so the
//! tests can prove ordering, fail-closed behaviour and rekeying without real
//! cryptography. Native adapter coverage lives in the optional voice-probe.

const std = @import("std");
const diszig = @import("diszig");
const live = diszig.voice.dave_live;

const Call = enum {
    set_external_sender,
    write_key_package,
    process_proposals,
    apply_commit,
    apply_welcome,
    apply_epoch,
    encrypt,
    decrypt,
    close,
};

const Fake = struct {
    calls: [32]Call = undefined,
    call_count: usize = 0,
    closed: bool = false,
    fail_commit: bool = false,
    fail_welcome: bool = false,
    fail_epoch: bool = false,
    key_package: []const u8 = "fake-key-package",
    commit_welcome: []const u8 = "fake-commit-welcome",

    fn backend(self: *Fake) live.Backend {
        return .{ .ctx = self, .vtable = &vtable };
    }

    fn record(self: *Fake, call: Call) void {
        std.debug.assert(self.call_count < self.calls.len);
        self.calls[self.call_count] = call;
        self.call_count += 1;
    }

    fn count(self: *const Fake, call: Call) usize {
        var total: usize = 0;
        for (self.calls[0..self.call_count]) |seen| {
            if (seen == call) total += 1;
        }
        return total;
    }

    fn onExternalSender(ctx: *anyopaque, _: []const u8) live.Error!void {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.set_external_sender);
    }

    fn writeKeyPackage(ctx: *anyopaque, out: []u8) live.Error![]const u8 {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.write_key_package);
        if (self.key_package.len > out.len) return error.BufferTooSmall;
        @memcpy(out[0..self.key_package.len], self.key_package);
        return out[0..self.key_package.len];
    }

    fn processProposals(ctx: *anyopaque, _: []const u8, out: []u8) live.Error![]const u8 {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.process_proposals);
        if (self.commit_welcome.len > out.len) return error.BufferTooSmall;
        @memcpy(out[0..self.commit_welcome.len], self.commit_welcome);
        return out[0..self.commit_welcome.len];
    }

    fn applyCommit(ctx: *anyopaque, _: []const u8) live.Error!void {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.apply_commit);
        if (self.fail_commit) return error.InvalidCommit;
    }

    fn applyWelcome(ctx: *anyopaque, _: []const u8) live.Error!void {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.apply_welcome);
        if (self.fail_welcome) return error.InvalidWelcome;
    }

    fn applyEpoch(ctx: *anyopaque, _: u64) live.Error!void {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.apply_epoch);
        if (self.fail_epoch) return error.MissingKeyRatchet;
    }

    fn encrypt(ctx: *anyopaque, epoch: u64, _: u32, frame: []const u8, out: []u8) live.Error![]const u8 {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.encrypt);
        if (frame.len == 0 or frame.len > out.len) return error.BufferTooSmall;
        const mask = @as(u8, @truncate(epoch)) ^ 0xA5;
        for (frame, 0..) |byte, index| out[index] = byte ^ mask;
        return out[0..frame.len];
    }

    fn decrypt(ctx: *anyopaque, epoch: u64, _: []const u8, frame: []const u8, out: []u8) live.Error![]const u8 {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.decrypt);
        if (frame.len == 0 or frame.len > out.len) return error.BufferTooSmall;
        const mask = @as(u8, @truncate(epoch)) ^ 0xA5;
        for (frame, 0..) |byte, index| out[index] = byte ^ mask;
        return out[0..frame.len];
    }

    fn close(ctx: *anyopaque) void {
        const self: *Fake = @ptrCast(@alignCast(ctx));
        self.record(.close);
        self.closed = true;
    }

    const vtable = live.Backend.VTable{
        .setExternalSender = onExternalSender,
        .writeKeyPackage = writeKeyPackage,
        .processProposals = processProposals,
        .applyCommit = applyCommit,
        .applyWelcome = applyWelcome,
        .applyEpoch = applyEpoch,
        .encrypt = encrypt,
        .decrypt = decrypt,
        .close = close,
    };
};

fn establish(fake: *Fake) !live.Coordinator {
    var coordinator = try live.Coordinator.init(fake.backend(), 1);
    _ = try coordinator.onExternalSender(1, "external-sender");

    const prepared = try coordinator.onPrepareEpoch(1, 1);
    try std.testing.expectEqualStrings("fake-key-package", prepared.send_key_package);

    const proposed = try coordinator.onProposals("synthetic-proposals");
    try std.testing.expectEqualStrings("fake-commit-welcome", proposed.send_commit_welcome);

    const committed = try coordinator.onCommit(7, "synthetic-commit");
    try std.testing.expectEqual(live.Action{ .send_transition_ready = 7 }, committed);

    const executed = try coordinator.onExecuteTransition(7);
    try std.testing.expectEqual(live.Action{ .applied_epoch = 1 }, executed);
    try std.testing.expect(coordinator.mediaReady());
    return coordinator;
}

test "missing backend returns the descriptive unsupported error" {
    try std.testing.expectError(error.UnsupportedVoice, live.Coordinator.init(null, 1));
}

test "group formation runs backend operations in protocol order" {
    var fake = Fake{};
    var coordinator = try establish(&fake);
    defer coordinator.close();

    const expected = [_]Call{
        .set_external_sender,
        .write_key_package,
        .process_proposals,
        .apply_commit,
        .apply_epoch,
    };
    try std.testing.expectEqualSlices(Call, &expected, fake.calls[0..expected.len]);
    try std.testing.expectEqual(expected.len, fake.call_count);

    var ciphertext: [64]u8 = undefined;
    const encrypted = try coordinator.encryptFrame(&ciphertext, 1234, "opus-frame");
    try std.testing.expect(!std.mem.eql(u8, "opus-frame", encrypted));

    var plaintext: [64]u8 = undefined;
    const decrypted = try coordinator.decryptFrame(&plaintext, "42", encrypted);
    try std.testing.expectEqualStrings("opus-frame", decrypted);
    try std.testing.expectEqual(Call.encrypt, fake.calls[fake.call_count - 2]);
    try std.testing.expectEqual(Call.decrypt, fake.calls[fake.call_count - 1]);
}

test "invalid commit resets the group and refuses plaintext media" {
    var fake = Fake{};
    var coordinator = try live.Coordinator.init(fake.backend(), 1);
    defer coordinator.close();

    _ = try coordinator.onExternalSender(1, "external-sender");
    _ = try coordinator.onPrepareEpoch(1, 1);
    _ = try coordinator.onProposals("synthetic-proposals");

    fake.fail_commit = true;
    const action = try coordinator.onCommit(3, "tampered-commit");
    try std.testing.expectEqual(
        live.Action{ .recreate_group_and_send_invalid_commit = 3 },
        action,
    );
    try std.testing.expect(!coordinator.mediaReady());
    try std.testing.expectError(error.NoTransition, coordinator.onExecuteTransition(3));

    var out: [32]u8 = @splat(0xAA);
    try std.testing.expectError(error.PlaintextForbidden, coordinator.encryptFrame(&out, 1, "opus-frame"));
    const untouched: [32]u8 = @splat(0xAA);
    try std.testing.expectEqualSlices(u8, &untouched, &out);
}

test "invalid welcome resets the group and refuses plaintext media" {
    var fake = Fake{};
    var coordinator = try live.Coordinator.init(fake.backend(), 1);
    defer coordinator.close();

    _ = try coordinator.onExternalSender(1, "external-sender");
    _ = try coordinator.onPrepareEpoch(1, 1);
    _ = try coordinator.onProposals("synthetic-proposals");

    fake.fail_welcome = true;
    const action = try coordinator.onWelcome(4, "tampered-welcome");
    try std.testing.expectEqual(
        live.Action{ .recreate_group_and_send_invalid_commit = 4 },
        action,
    );

    var out: [32]u8 = undefined;
    try std.testing.expectError(error.PlaintextForbidden, coordinator.encryptFrame(&out, 1, "opus-frame"));
}

test "a pending epoch rejects frames and an executed epoch rekeys" {
    var fake = Fake{};
    var coordinator = try establish(&fake);
    defer coordinator.close();

    var first: [64]u8 = undefined;
    const first_frame = try coordinator.encryptFrame(&first, 7, "opus-frame");

    _ = try coordinator.onPrepareEpoch(2, 1);
    try std.testing.expectError(error.EpochChanging, coordinator.encryptFrame(&first, 7, "opus-frame"));

    _ = try coordinator.onProposals("synthetic-proposals-2");
    _ = try coordinator.onCommit(9, "synthetic-commit-2");
    const executed = try coordinator.onExecuteTransition(9);
    try std.testing.expectEqual(live.Action{ .applied_epoch = 2 }, executed);

    var second: [64]u8 = undefined;
    const second_frame = try coordinator.encryptFrame(&second, 7, "opus-frame");
    try std.testing.expect(!std.mem.eql(u8, first_frame, second_frame));

    var plaintext: [64]u8 = undefined;
    const decrypted = try coordinator.decryptFrame(&plaintext, "42", second_frame);
    try std.testing.expectEqualStrings("opus-frame", decrypted);
}

test "a version-zero downgrade stops encrypted media" {
    var fake = Fake{};
    var coordinator = try establish(&fake);
    defer coordinator.close();

    _ = try coordinator.onPrepareEpoch(2, 1);
    _ = try coordinator.onPrepareTransition(11, 0);
    const executed = try coordinator.onExecuteTransition(11);
    try std.testing.expectEqual(live.Action{ .applied_transition = 11 }, executed);

    var out: [32]u8 = undefined;
    try std.testing.expectError(error.PlaintextForbidden, coordinator.encryptFrame(&out, 1, "opus-frame"));
}

test "a non-advancing epoch closes the group" {
    var fake = Fake{};
    var coordinator = try establish(&fake);

    _ = try coordinator.onPrepareEpoch(1, 1);
    _ = try coordinator.onProposals("synthetic-proposals");
    _ = try coordinator.onCommit(12, "synthetic-commit");
    try std.testing.expectError(error.EpochMismatch, coordinator.onExecuteTransition(12));
    try std.testing.expect(fake.closed);

    var out: [32]u8 = undefined;
    try std.testing.expectError(error.Closed, coordinator.encryptFrame(&out, 1, "opus-frame"));
}

test "a ratchet failure on execute closes the group" {
    var fake = Fake{};
    var coordinator = try establish(&fake);

    _ = try coordinator.onPrepareEpoch(2, 1);
    _ = try coordinator.onProposals("synthetic-proposals");
    _ = try coordinator.onCommit(13, "synthetic-commit");
    fake.fail_epoch = true;
    try std.testing.expectError(error.MissingKeyRatchet, coordinator.onExecuteTransition(13));
    try std.testing.expect(fake.closed);

    var out: [32]u8 = undefined;
    try std.testing.expectError(error.Closed, coordinator.encryptFrame(&out, 1, "opus-frame"));
}

test "close destroys the backend once, zeroes buffers and rejects media" {
    var fake = Fake{};
    var coordinator = try establish(&fake);
    try std.testing.expect(!coordinator.groupBuffersCleared());

    coordinator.close();
    try std.testing.expect(fake.closed);
    try std.testing.expectEqual(@as(usize, 1), fake.count(.close));
    try std.testing.expect(coordinator.groupBuffersCleared());
    try std.testing.expect(!coordinator.mediaReady());

    coordinator.close();
    try std.testing.expectEqual(@as(usize, 1), fake.count(.close));

    var out: [16]u8 = @splat(0x5A);
    try std.testing.expectError(error.Closed, coordinator.encryptFrame(&out, 1, "opus-frame"));
    const untouched: [16]u8 = @splat(0x5A);
    try std.testing.expectEqualSlices(u8, &untouched, &out);
}

test "media bounds reject oversized frames before the backend" {
    var fake = Fake{};
    var coordinator = try establish(&fake);
    defer coordinator.close();

    const oversized: [live.max_frame + 1]u8 = @splat(7);
    var out: [live.max_ciphertext]u8 = undefined;
    try std.testing.expectError(error.FrameTooLarge, coordinator.encryptFrame(&out, 1, &oversized));

    var small: [8]u8 = undefined;
    try std.testing.expectError(error.BufferTooSmall, coordinator.encryptFrame(&small, 1, "opus-frame"));
}
