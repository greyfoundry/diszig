//! Native libdave adapter probe. Only built and run by the optional step:
//!   zig build voice-probe -Dlibdave-dir=third_party/libdave/v1.3.0/windows-x64
//!
//! This is an executable, not a test artifact: libdave logs to stdout, which
//! would corrupt Zig's test-runner protocol. It creates a real DAVE session
//! through `dave_native.createBackend`, asks for a key package through the pure
//! coordinator, and proves media fails closed before a ratchet exists. A full
//! MLS group still needs voice-server external sender and proposal payloads, so
//! this is not a live interoperability test.

const std = @import("std");
const native = @import("voice_dave_native");
const live = native.live;

pub fn main() !void {
    var debug_allocator = std.heap.DebugAllocator(.{}){};
    defer {
        if (debug_allocator.deinit() == .leak) @panic("native probe leaked memory");
    }
    const allocator = debug_allocator.allocator();

    try sessionAndKeyPackage(allocator);
    try failClosedWithoutRatchet(allocator);
    try rejectUnsupportedVersion(allocator);

    std.debug.print("dave_native adapter ok: session, key package, fail-closed media\n", .{});
}

fn sessionAndKeyPackage(allocator: std.mem.Allocator) !void {
    const backend = try native.createBackend(allocator, .{
        .version = 1,
        .group_id = 1,
        .self_user_id = "1",
        .auth_session_id = "diszig-native-probe",
    });
    var coordinator = try live.Coordinator.init(backend, 1);
    defer coordinator.close();

    const action = try coordinator.onPrepareEpoch(1, 1);
    if (action.send_key_package.len == 0) return error.EmptyKeyPackage;

    // The epoch is pending, so media must not be encrypted yet.
    var out: [128]u8 = undefined;
    if (coordinator.encryptFrame(&out, 1, "frame")) |_| {
        return error.PlaintextFallback;
    } else |err| switch (err) {
        error.EpochChanging, error.PlaintextForbidden => {},
        else => return err,
    }
}

fn failClosedWithoutRatchet(allocator: std.mem.Allocator) !void {
    const backend = try native.createBackend(allocator, .{
        .version = 1,
        .group_id = 1,
        .self_user_id = "1",
    });
    defer backend.close();

    var ciphertext: [128]u8 = undefined;
    if (backend.encrypt(1, 1, "frame", &ciphertext)) |_| {
        return error.PlaintextFallback;
    } else |err| switch (err) {
        error.MissingKeyRatchet => {},
        else => return err,
    }

    var plaintext: [128]u8 = undefined;
    if (backend.decrypt(1, "2", "frame", &plaintext)) |_| {
        return error.PlaintextFallback;
    } else |err| switch (err) {
        error.MissingKeyRatchet => {},
        else => return err,
    }
}

fn rejectUnsupportedVersion(allocator: std.mem.Allocator) !void {
    if (native.createBackend(allocator, .{
        .version = 9,
        .group_id = 1,
        .self_user_id = "1",
    })) |_| {
        return error.UnexpectedSupportedVersion;
    } else |err| switch (err) {
        error.UnsupportedVersion => {},
        else => return err,
    }
}
