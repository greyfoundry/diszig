//! Live DAVE group coordinator (transport- and library-agnostic).
//!
//! This module wires the opcode 21-31 transition state machine in
//! `transitions.zig` to an MLS/DAVE backend and to the media encrypt/decrypt
//! boundary. It contains no native code and no MLS implementation: a caller
//! supplies a `Backend`, either a deterministic fake for tests or the native
//! libdave adapter in `dave_native.zig`, which is only compiled by the optional
//! `voice-probe` step.
//!
//! Rules encoded here:
//! - media is only encrypted after a group transition executes and an epoch is
//!   applied; before that every media call returns `error.PlaintextForbidden`;
//! - a pending epoch rejects frames with `error.EpochChanging` instead of using
//!   the old ratchet or falling back to plaintext;
//! - an epoch that does not advance closes the group and fails the call;
//! - an invalid commit/welcome resets the transition state and tells the caller
//!   to send opcode 31 and recreate the group; retrying media is refused;
//! - retained key packages, commit/welcome payloads and the group state are
//!   zeroed on close, and close is idempotent.
//!
//! Ownership: the coordinator owns its bounded buffers and borrows the backend
//! context. `Backend.close` is called exactly once by `Coordinator.close`.
//! Returned action slices borrow coordinator buffers until the next call or
//! close; callers must copy them if they outlive that window.

const std = @import("std");
const transitions = @import("transitions.zig");

pub const Error = error{
    UnsupportedVoice,
    Closed,
    OutOfMemory,
    InvalidState,
    UnsupportedVersion,
    UnknownTransition,
    MissingEpoch,
    NoTransition,
    EpochMismatch,
    EpochChanging,
    PlaintextForbidden,
    PassthroughForbidden,
    InvalidExternalSender,
    InvalidCommit,
    InvalidWelcome,
    MlsFailure,
    MissingKeyRatchet,
    EncryptionFailed,
    DecryptionFailed,
    InvalidCiphertext,
    InvalidPlaintext,
    InvalidSender,
    RosterFull,
    BufferTooSmall,
    FrameTooLarge,
};

/// Upper bounds for inbound/outbound group payloads. A marshalled key package
/// from libdave v1.3.0 measured under 400 bytes; the commit/welcome bound is
/// generous for a full roster but still finite.
pub const max_key_package = 8 * 1024;
pub const max_commit_welcome = 16 * 1024;
/// One Opus frame is far smaller; this bound also caps attacker-controlled
/// binary frames before they reach the backend.
pub const max_frame = 4096;
pub const max_ciphertext = max_frame + 64;
pub const max_sender_id = 128;

/// Backend operations required by the coordinator. Implementations must not
/// return plaintext for `encrypt` or accept unauthenticated input for
/// `decrypt`. `applyEpoch` installs the ratchet for `epoch`; the coordinator
/// never asks the backend to encrypt with an epoch it did not apply.
pub const Backend = struct {
    ctx: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        setExternalSender: *const fn (ctx: *anyopaque, bytes: []const u8) Error!void,
        writeKeyPackage: *const fn (ctx: *anyopaque, out: []u8) Error![]const u8,
        processProposals: *const fn (ctx: *anyopaque, proposals: []const u8, out: []u8) Error![]const u8,
        applyCommit: *const fn (ctx: *anyopaque, commit: []const u8) Error!void,
        applyWelcome: *const fn (ctx: *anyopaque, welcome: []const u8) Error!void,
        applyEpoch: *const fn (ctx: *anyopaque, epoch: u64) Error!void,
        encrypt: *const fn (ctx: *anyopaque, epoch: u64, ssrc: u32, frame: []const u8, out: []u8) Error![]const u8,
        decrypt: *const fn (ctx: *anyopaque, epoch: u64, sender: []const u8, frame: []const u8, out: []u8) Error![]const u8,
        close: *const fn (ctx: *anyopaque) void,
    };

    pub fn setExternalSender(self: Backend, bytes: []const u8) Error!void {
        return self.vtable.setExternalSender(self.ctx, bytes);
    }

    pub fn writeKeyPackage(self: Backend, out: []u8) Error![]const u8 {
        return self.vtable.writeKeyPackage(self.ctx, out);
    }

    pub fn processProposals(self: Backend, proposals: []const u8, out: []u8) Error![]const u8 {
        return self.vtable.processProposals(self.ctx, proposals, out);
    }

    pub fn applyCommit(self: Backend, commit: []const u8) Error!void {
        return self.vtable.applyCommit(self.ctx, commit);
    }

    pub fn applyWelcome(self: Backend, welcome: []const u8) Error!void {
        return self.vtable.applyWelcome(self.ctx, welcome);
    }

    pub fn applyEpoch(self: Backend, epoch: u64) Error!void {
        return self.vtable.applyEpoch(self.ctx, epoch);
    }

    pub fn encrypt(self: Backend, epoch: u64, ssrc: u32, frame: []const u8, out: []u8) Error![]const u8 {
        return self.vtable.encrypt(self.ctx, epoch, ssrc, frame, out);
    }

    pub fn decrypt(self: Backend, epoch: u64, sender: []const u8, frame: []const u8, out: []u8) Error![]const u8 {
        return self.vtable.decrypt(self.ctx, epoch, sender, frame, out);
    }

    pub fn close(self: Backend) void {
        self.vtable.close(self.ctx);
    }
};

pub const Action = union(enum) {
    none,
    /// Opcode 26: send this marshalled key package.
    send_key_package: []const u8,
    /// Opcode 28: send this commit/welcome produced from the proposals.
    send_commit_welcome: []const u8,
    /// Opcode 23: the local MLS state is ready for this transition.
    send_transition_ready: u16,
    /// The commit/welcome could not be applied. Send opcode 31 for this
    /// transition and recreate the group; no media may be sent in between.
    recreate_group_and_send_invalid_commit: u16,
    /// Opcode 22 applied a new epoch; the media ratchet is ready.
    applied_epoch: u64,
    /// Opcode 22 applied a transition without an epoch change, or a downgrade.
    /// Media is not encrypted while the protocol version is zero.
    applied_transition: u16,
};

pub const Coordinator = struct {
    transitions: transitions.Session,
    backend: ?Backend,
    applied_epoch: u64 = 0,
    failed: bool = false,
    closed: bool = false,
    key_package: [max_key_package]u8 = @splat(0),
    commit_welcome: [max_commit_welcome]u8 = @splat(0),

    /// `backend` is null when no native library is linked; that path returns
    /// `error.UnsupportedVoice` instead of starting a plaintext session.
    pub fn init(backend: ?Backend, max_version: u16) Error!Coordinator {
        const chosen = backend orelse return error.UnsupportedVoice;
        const session = transitions.Session.init(max_version) catch |err| return mapTransition(err);
        return .{ .transitions = session, .backend = chosen };
    }

    /// Opcode 25 plus the negotiated DAVE version from the session description.
    pub fn onExternalSender(self: *Coordinator, version: u16, bytes: []const u8) Error!Action {
        const backend = try self.usableBackend();
        self.transitions.onExternalSender(version) catch |err| return mapTransition(err);
        backend.setExternalSender(bytes) catch |err| {
            self.failed = true;
            return err;
        };
        return .none;
    }

    /// Opcode 24: validate the epoch/version and produce the key package.
    pub fn onPrepareEpoch(self: *Coordinator, epoch: u64, version: u16) Error!Action {
        const backend = try self.usableBackend();
        const action = self.transitions.onPrepareEpoch(epoch, version) catch |err| return mapTransition(err);
        if (action != .send_key_package) return error.InvalidState;
        const bytes = backend.writeKeyPackage(&self.key_package) catch |err| {
            self.failed = true;
            return err;
        };
        if (bytes.len == 0 or bytes.len > self.key_package.len) return error.BufferTooSmall;
        return .{ .send_key_package = bytes };
    }

    /// Opcode 27: run MLS proposals and return the commit/welcome to send.
    pub fn onProposals(self: *Coordinator, proposals: []const u8) Error!Action {
        const backend = try self.usableBackend();
        _ = self.transitions.onProposals() catch |err| return mapTransition(err);
        const bytes = backend.processProposals(proposals, &self.commit_welcome) catch |err| {
            self.failed = true;
            return err;
        };
        if (bytes.len > self.commit_welcome.len) return error.BufferTooSmall;
        return .{ .send_commit_welcome = bytes };
    }

    /// Opcode 29: apply an announced commit and announce readiness.
    pub fn onCommit(self: *Coordinator, transition_id: u16, commit: []const u8) Error!Action {
        const backend = try self.usableBackend();
        backend.applyCommit(commit) catch return self.invalidGroupPayload(transition_id);
        const action = self.transitions.onAnnounceCommit(transition_id) catch |err| {
            _ = self.transitions.onMlsFailure();
            self.failed = true;
            return mapTransition(err);
        };
        return switch (action) {
            .send_transition_ready => |id| .{ .send_transition_ready = id },
            else => error.InvalidState,
        };
    }

    /// Opcode 30: apply a welcome and announce readiness.
    pub fn onWelcome(self: *Coordinator, transition_id: u16, welcome: []const u8) Error!Action {
        const backend = try self.usableBackend();
        backend.applyWelcome(welcome) catch return self.invalidGroupPayload(transition_id);
        const action = self.transitions.onWelcome(transition_id) catch |err| {
            _ = self.transitions.onMlsFailure();
            self.failed = true;
            return mapTransition(err);
        };
        return switch (action) {
            .send_transition_ready => |id| .{ .send_transition_ready = id },
            else => error.InvalidState,
        };
    }

    /// Opcode 21: prepare a transition or a downgrade. A version-zero prepare
    /// discards the pending encrypted epoch, so media stops until a commit or
    /// execute re-establishes it.
    pub fn onPrepareTransition(self: *Coordinator, transition_id: u16, version: u16) Error!Action {
        _ = try self.usableBackend();
        const action = self.transitions.onPrepareTransition(transition_id, version) catch |err| return mapTransition(err);
        return switch (action) {
            .send_transition_ready => |id| .{ .send_transition_ready = id },
            .apply_transition => |id| .{ .applied_transition = id },
            else => error.InvalidState,
        };
    }

    /// Opcode 22: execute the prepared transition. An epoch must advance; a
    /// non-advancing epoch is a protocol violation and closes the group.
    pub fn onExecuteTransition(self: *Coordinator, transition_id: u16) Error!Action {
        const backend = try self.usableBackend();
        const action = self.transitions.onExecuteTransition(transition_id) catch |err| return mapTransition(err);
        return switch (action) {
            .apply_epoch => |epoch| {
                if (epoch <= self.applied_epoch or epoch == 0) {
                    self.close();
                    self.failed = true;
                    return error.EpochMismatch;
                }
                backend.applyEpoch(epoch) catch |err| {
                    self.close();
                    self.failed = true;
                    return err;
                };
                self.applied_epoch = epoch;
                return .{ .applied_epoch = epoch };
            },
            .apply_transition => |id| .{ .applied_transition = id },
            else => error.InvalidState,
        };
    }

    /// Encrypts one encoded audio frame for `ssrc`. Never returns the input
    /// frame unchanged and never falls back to plaintext.
    pub fn encryptFrame(self: *Coordinator, out: []u8, ssrc: u32, frame: []const u8) Error![]const u8 {
        try self.requireMedia();
        if (frame.len == 0 or frame.len > max_frame) return error.FrameTooLarge;
        if (out.len < frame.len + 1) return error.BufferTooSmall;
        const bounded = out[0..@min(out.len, max_ciphertext)];
        const backend = self.backend orelse return error.Closed;
        const bytes = try backend.encrypt(self.applied_epoch, ssrc, frame, bounded);
        if (bytes.len == 0 or bytes.len > bounded.len) return error.InvalidCiphertext;
        return bytes;
    }

    /// Decrypts one frame from `sender`. Authentication and ratchet failures
    /// return a typed error and expose no plaintext.
    pub fn decryptFrame(self: *Coordinator, out: []u8, sender: []const u8, frame: []const u8) Error![]const u8 {
        try self.requireMedia();
        if (sender.len == 0 or sender.len > max_sender_id) return error.InvalidSender;
        if (frame.len == 0 or frame.len > max_ciphertext) return error.FrameTooLarge;
        if (out.len < 1) return error.BufferTooSmall;
        const bounded = out[0..@min(out.len, max_frame)];
        const backend = self.backend orelse return error.Closed;
        const bytes = try backend.decrypt(self.applied_epoch, sender, frame, bounded);
        if (bytes.len == 0 or bytes.len > bounded.len) return error.InvalidPlaintext;
        return bytes;
    }

    /// True when no non-zero byte remains in the retained key-package or
    /// commit/welcome buffers. Used by teardown assertions and tests; it is a
    /// diagnostic predicate, not a substitute for closing the backend.
    pub fn groupBuffersCleared(self: *const Coordinator) bool {
        for (&self.key_package) |byte| {
            if (byte != 0) return false;
        }
        for (&self.commit_welcome) |byte| {
            if (byte != 0) return false;
        }
        return true;
    }

    /// True once an epoch is applied and the group may encrypt media.
    pub fn mediaReady(self: *const Coordinator) bool {
        return !self.closed and
            !self.failed and
            self.transitions.phase == .active and
            self.transitions.version != 0 and
            self.applied_epoch != 0;
    }

    /// Closes the group, destroys backend state and zeroes retained group
    /// payloads. Idempotent; later media calls return `error.Closed`.
    pub fn close(self: *Coordinator) void {
        if (self.closed) return;
        self.transitions.onClose();
        if (self.backend) |backend| backend.close();
        self.backend = null;
        @memset(&self.key_package, 0);
        @memset(&self.commit_welcome, 0);
        self.applied_epoch = 0;
        self.closed = true;
    }

    fn invalidGroupPayload(self: *Coordinator, transition_id: u16) Action {
        _ = self.transitions.onMlsFailure();
        return .{ .recreate_group_and_send_invalid_commit = transition_id };
    }

    fn usableBackend(self: *Coordinator) Error!Backend {
        if (self.closed) return error.Closed;
        if (self.failed) return error.InvalidState;
        return self.backend orelse error.Closed;
    }

    fn requireMedia(self: *Coordinator) Error!void {
        if (self.closed) return error.Closed;
        if (self.failed) return error.InvalidState;
        if (self.transitions.pending_epoch != null) return error.EpochChanging;
        if (!self.mediaReady()) return error.PlaintextForbidden;
    }
};

fn mapTransition(err: transitions.Error) Error {
    return switch (err) {
        error.UnsupportedVersion => error.UnsupportedVersion,
        error.UnknownTransition => error.UnknownTransition,
        error.MissingEpoch => error.MissingEpoch,
        error.InvalidState => error.InvalidState,
        error.NoTransition => error.NoTransition,
        error.BufferTooSmall => error.BufferTooSmall,
    };
}

const noop_backend = struct {
    fn setExternalSender(_: *anyopaque, _: []const u8) Error!void {
        return error.InvalidState;
    }
    fn writeKeyPackage(_: *anyopaque, _: []u8) Error![]const u8 {
        return error.InvalidState;
    }
    fn processProposals(_: *anyopaque, _: []const u8, _: []u8) Error![]const u8 {
        return error.InvalidState;
    }
    fn applyCommit(_: *anyopaque, _: []const u8) Error!void {
        return error.InvalidState;
    }
    fn applyWelcome(_: *anyopaque, _: []const u8) Error!void {
        return error.InvalidState;
    }
    fn applyEpoch(_: *anyopaque, _: u64) Error!void {
        return error.InvalidState;
    }
    fn encrypt(_: *anyopaque, _: u64, _: u32, _: []const u8, _: []u8) Error![]const u8 {
        return error.InvalidState;
    }
    fn decrypt(_: *anyopaque, _: u64, _: []const u8, _: []const u8, _: []u8) Error![]const u8 {
        return error.InvalidState;
    }
    fn close(_: *anyopaque) void {}
};

const noop_vtable = Backend.VTable{
    .setExternalSender = noop_backend.setExternalSender,
    .writeKeyPackage = noop_backend.writeKeyPackage,
    .processProposals = noop_backend.processProposals,
    .applyCommit = noop_backend.applyCommit,
    .applyWelcome = noop_backend.applyWelcome,
    .applyEpoch = noop_backend.applyEpoch,
    .encrypt = noop_backend.encrypt,
    .decrypt = noop_backend.decrypt,
    .close = noop_backend.close,
};

test "close zeroes retained group payloads" {
    var context: u8 = 0;
    var coordinator = try Coordinator.init(
        .{ .ctx = @ptrCast(&context), .vtable = &noop_vtable },
        1,
    );
    const key_material = "synthetic-key-material";
    const group_payload = "synthetic-group-payload";
    @memcpy(coordinator.key_package[0..key_material.len], key_material);
    @memcpy(coordinator.commit_welcome[0..group_payload.len], group_payload);

    coordinator.close();
    const zero_key_package: [max_key_package]u8 = @splat(0);
    const zero_commit_welcome: [max_commit_welcome]u8 = @splat(0);
    try std.testing.expectEqualSlices(u8, &zero_key_package, &coordinator.key_package);
    try std.testing.expectEqualSlices(u8, &zero_commit_welcome, &coordinator.commit_welcome);
    try std.testing.expectEqual(@as(?Backend, null), coordinator.backend);
    try std.testing.expect(!coordinator.mediaReady());
}
