//! Native libdave backend for `dave_live.zig`.
//!
//! This file is only compiled by the optional `voice-probe` step when
//! `-Dlibdave-dir=...` is supplied; the default voice module never imports it
//! and links no native library. It adapts the bound C ABI in `dave.zig`:
//!
//! - the session driver forms the MLS group from external sender, proposals and
//!   commit/welcome payloads supplied by the voice server;
//! - `applyEpoch` installs the local key ratchet into the encryptor and drops
//!   obsolete remote ratchets, so a transition can never reuse an old epoch;
//! - one bounded decryptor/ratchet pair is kept per remote sender because
//!   libdave ratchets are per user;
//! - passthrough mode is never enabled, so a missing ratchet is
//!   `error.MissingKeyRatchet` rather than unencrypted media.
//!
//! Not verified live: a real MLS group needs Discord voice-server payloads and
//! an authorized two-participant call. The probe only proves the adapter
//! compiles, creates a real session, produces a key package and fails closed.

const std = @import("std");
const voice = @import("voice");
pub const live = voice.dave_live;
const dave = @import("voice_dave");

/// Bounded remote roster for inbound media ratchets. A voice channel larger
/// than this rejects new senders with `error.RosterFull` instead of dropping or
/// decrypting them with the wrong ratchet.
pub const max_remote_decryptors = 16;
const max_user_id = 64;
const max_auth_id = 128;

pub const Config = struct {
    version: u16,
    group_id: u64,
    self_user_id: []const u8,
    auth_session_id: ?[]const u8 = null,
};

const Remote = struct {
    user: [max_user_id]u8 = @splat(0),
    user_len: usize = 0,
    decryptor: dave.Decryptor,
    ratchet: dave.KeyRatchet,
};

const Native = struct {
    allocator: std.mem.Allocator,
    driver: dave.Driver,
    encryptor: dave.Encryptor,
    self_user: [max_user_id]u8 = @splat(0),
    self_user_len: usize = 0,
    auth_session: [max_auth_id]u8 = @splat(0),
    auth_session_len: ?usize = null,
    self_ratchet: ?dave.KeyRatchet = null,
    remotes: [max_remote_decryptors]?Remote = @splat(null),

    fn selfUserId(self: *const Native) [:0]const u8 {
        return self.self_user[0..self.self_user_len :0];
    }

    fn clearRemotes(self: *Native) void {
        for (&self.remotes) |*slot| {
            if (slot.*) |*remote| {
                remote.decryptor.destroy();
                remote.ratchet.deinit();
                slot.* = null;
            }
        }
    }

    fn remoteDecryptor(self: *Native, sender: []const u8) live.Error!*Remote {
        if (!validId(sender, max_user_id)) return error.InvalidSender;
        for (&self.remotes) |*slot| {
            if (slot.*) |*remote| {
                if (std.mem.eql(u8, remote.user[0..remote.user_len], sender)) return remote;
            }
        }

        var free_index: ?usize = null;
        for (&self.remotes, 0..) |*slot, index| {
            if (slot.* == null) {
                free_index = index;
                break;
            }
        }
        const index = free_index orelse return error.RosterFull;

        var user_buffer: [max_user_id]u8 = @splat(0);
        @memcpy(user_buffer[0..sender.len], sender);
        var ratchet = self.driver.keyRatchet(user_buffer[0..sender.len :0].ptr) catch |err| return mapDave(err);
        errdefer ratchet.deinit();
        var decryptor = dave.Decryptor.create() catch |err| return mapDave(err);
        errdefer decryptor.destroy();
        decryptor.transitionToKeyRatchet(ratchet);

        var remote = Remote{ .decryptor = decryptor, .ratchet = ratchet };
        @memcpy(remote.user[0..sender.len], sender);
        remote.user_len = sender.len;
        self.remotes[index] = remote;
        if (self.remotes[index]) |*stored| return stored;
        unreachable;
    }
};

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

/// Creates the libdave-backed group context. Returns `error.UnsupportedVoice`
/// when the linked library does not expose a supported DAVE protocol version,
/// or when the session/encryptor cannot be created.
pub fn createBackend(allocator: std.mem.Allocator, config: Config) live.Error!live.Backend {
    const native = try create(allocator, config);
    return .{ .ctx = native, .vtable = &vtable };
}

fn create(allocator: std.mem.Allocator, config: Config) live.Error!*Native {
    const max_version = dave.abiVersion() catch return error.UnsupportedVoice;
    if (config.version == 0 or config.version > max_version) return error.UnsupportedVersion;
    if (!validId(config.self_user_id, max_user_id)) return error.InvalidSender;
    if (config.auth_session_id) |id| {
        if (!validId(id, max_auth_id)) return error.InvalidSender;
    }

    const native = allocator.create(Native) catch return error.OutOfMemory;
    errdefer allocator.destroy(native);
    native.* = .{
        .allocator = allocator,
        .driver = undefined,
        .encryptor = undefined,
    };

    @memcpy(native.self_user[0..config.self_user_id.len], config.self_user_id);
    native.self_user_len = config.self_user_id.len;

    var auth_pointer: ?[*:0]const u8 = null;
    if (config.auth_session_id) |id| {
        @memcpy(native.auth_session[0..id.len], id);
        native.auth_session_len = id.len;
        auth_pointer = native.auth_session[0..id.len :0].ptr;
    }

    native.encryptor = dave.Encryptor.create() catch return error.UnsupportedVoice;
    errdefer native.encryptor.destroy();
    native.encryptor.setPassthrough(false);

    native.driver = dave.Driver.init(
        allocator,
        auth_pointer,
        config.version,
        config.group_id,
        native.selfUserId().ptr,
    ) catch return error.UnsupportedVoice;
    errdefer native.driver.deinit();

    return native;
}

fn discardLog(_: c_uint, _: [*c]const u8, _: c_int, _: [*c]const u8) callconv(.c) void {}

/// Suppresses libdave's verbose default logger, which prints marshalled key
/// packages on every key-package generation. The probe reports its own
/// sanitized result instead.
pub fn silenceLogs() void {
    dave.c.daveSetLogSinkCallback(discardLog);
}

/// Marks a user announced by voice opcode 11 as recognized before proposals
/// arrive. libdave only accepts add proposals for users the signaling layer
/// has announced.
pub fn addRecognizedUser(backend: live.Backend, user_id: []const u8) live.Error!void {
    if (!validId(user_id, max_user_id)) return error.InvalidSender;
    const native = cast(backend.ctx);
    var buffer: [max_user_id]u8 = @splat(0);
    @memcpy(buffer[0..user_id.len], user_id);
    native.driver.addRecognizedUser(buffer[0..user_id.len :0].ptr);
}

fn cast(ctx: *anyopaque) *Native {
    return @ptrCast(@alignCast(ctx));
}

fn onExternalSender(ctx: *anyopaque, bytes: []const u8) live.Error!void {
    const native = cast(ctx);
    native.driver.setExternalSender(bytes);
}

fn writeKeyPackage(ctx: *anyopaque, out: []u8) live.Error![]const u8 {
    const native = cast(ctx);
    return native.driver.writeKeyPackage(out) catch |err| return mapDave(err);
}

fn processProposals(ctx: *anyopaque, proposals: []const u8, out: []u8) live.Error![]const u8 {
    const native = cast(ctx);
    return native.driver.writeCommitWelcome(proposals, out) catch |err| return mapDave(err);
}

fn applyCommit(ctx: *anyopaque, commit: []const u8) live.Error!void {
    const native = cast(ctx);
    native.driver.applyCommit(commit) catch |err| return mapDave(err);
}

fn applyWelcome(ctx: *anyopaque, welcome: []const u8) live.Error!void {
    const native = cast(ctx);
    native.driver.applyWelcome(welcome) catch |err| return mapDave(err);
}

fn applyEpoch(ctx: *anyopaque, _: u64) live.Error!void {
    const native = cast(ctx);
    var ratchet = native.driver.keyRatchet(native.selfUserId().ptr) catch |err| return mapDave(err);
    errdefer ratchet.deinit();

    // The previous epoch's ratchets are obsolete for every sender, including
    // the local user. Install the new one before destroying the old handle the
    // encryptor borrows.
    native.encryptor.setKeyRatchet(ratchet);
    if (native.self_ratchet) |*old| old.deinit();
    native.self_ratchet = ratchet;
    native.clearRemotes();
}

fn encrypt(ctx: *anyopaque, _: u64, ssrc: u32, frame: []const u8, out: []u8) live.Error![]const u8 {
    const native = cast(ctx);
    if (native.encryptor.isPassthrough()) return error.PassthroughForbidden;
    if (!native.encryptor.hasKeyRatchet()) return error.MissingKeyRatchet;
    native.encryptor.assignOpusSsrc(ssrc);
    if (native.encryptor.maxCiphertextSize(frame.len) > out.len) return error.BufferTooSmall;
    return native.encryptor.encrypt(out, ssrc, frame) catch |err| return mapDave(err);
}

fn decrypt(ctx: *anyopaque, _: u64, sender: []const u8, frame: []const u8, out: []u8) live.Error![]const u8 {
    const native = cast(ctx);
    const remote = try native.remoteDecryptor(sender);
    return remote.decryptor.decrypt(out, frame) catch |err| return mapDave(err);
}

fn close(ctx: *anyopaque) void {
    const native = cast(ctx);
    // Decryptors borrow their ratchets, so destroy the decryptor first.
    native.clearRemotes();
    native.encryptor.destroy();
    if (native.self_ratchet) |*ratchet| ratchet.deinit();
    native.self_ratchet = null;
    native.driver.deinit();
    @memset(&native.self_user, 0);
    @memset(&native.auth_session, 0);
    native.allocator.destroy(native);
}

fn mapDave(err: anyerror) live.Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.BufferTooSmall => error.BufferTooSmall,
        error.MissingKeyRatchet => error.MissingKeyRatchet,
        error.EncryptionFailed => error.EncryptionFailed,
        error.DecryptionFailed => error.DecryptionFailed,
        error.CommitRejected => error.InvalidCommit,
        else => error.MlsFailure,
    };
}

fn validId(value: []const u8, max: usize) bool {
    if (value.len == 0 or value.len >= max) return false;
    for (value) |byte| {
        if (byte == 0) return false;
    }
    return true;
}
