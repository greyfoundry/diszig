//! Normalization, diff and zero-write preview for application commands.
//!
//! Comparison is on the documented wire fields a redeploy can change. The
//! local `handler` field is intentionally ignored. Localizations and the
//! integration/context sets compare order-insensitively; option order is
//! preserved because Discord displays options in order.
//!
//! `diff` never writes to Discord. It reports removals only when the caller
//! asks to prune; existing commands missing from the desired list are otherwise
//! left untouched, so externally managed commands survive.

const std = @import("std");
const protocol = @import("protocol");
const commands = @import("commands.zig");

pub const Command = commands.Command;
pub const CommandType = commands.CommandType;
pub const Option = commands.Option;
pub const Localization = commands.Localization;
pub const Permissions = protocol.permissions.Permissions;

pub const ChangeKind = enum { create, update, unchanged, remove };

pub const Change = struct {
    kind: ChangeKind,
    name: []const u8,
    command_type: CommandType,
};

pub const DiffOptions = struct {
    /// Report existing commands that are absent from the desired list. Apply is
    /// a separate, explicit step; this only controls the report.
    prune: bool = false,
};

pub const Error = error{
    PreviewTooSmall,
    CommandTooLarge,
    TooManyLocalizations,
    OutOfMemory,
};

pub const SyncError = Error || std.Io.Writer.Error || commands.Error;

/// Compares desired commands against existing ones by (type, name) and writes
/// one `Change` per desired command plus optional removals. Returns the number
/// written. `allocator` backs the match bitmap for larger command sets.
pub fn diff(
    allocator: std.mem.Allocator,
    existing: []const Command,
    desired: []const Command,
    out: []Change,
    options: DiffOptions,
    scratch_a: []u8,
    scratch_b: []u8,
) SyncError!usize {
    if (out.len < desired.len) return error.PreviewTooSmall;

    const flags = try allocator.alloc(bool, existing.len);
    defer allocator.free(flags);
    @memset(flags, false);

    var written: usize = 0;
    for (desired) |wanted| {
        var kind: ChangeKind = .create;
        for (existing, 0..) |current, index| {
            if (current.type != wanted.type) continue;
            if (!std.mem.eql(u8, current.name, wanted.name)) continue;
            flags[index] = true;
            kind = if (try equivalent(current, wanted, scratch_a, scratch_b)) .unchanged else .update;
            break;
        }
        out[written] = .{ .kind = kind, .name = wanted.name, .command_type = wanted.type };
        written += 1;
    }

    if (options.prune) {
        for (existing, 0..) |current, index| {
            if (flags[index]) continue;
            if (written == out.len) return error.PreviewTooSmall;
            out[written] = .{ .kind = .remove, .name = current.name, .command_type = current.type };
            written += 1;
        }
    }
    return written;
}

/// True when the two commands would serialize to the same documented state.
/// `scratch_a`/`scratch_b` must be large enough for the serialized options.
pub fn equivalent(a: Command, b: Command, scratch_a: []u8, scratch_b: []u8) SyncError!bool {
    if (a.type != b.type) return false;
    if (!std.mem.eql(u8, a.name, b.name)) return false;
    if (!std.mem.eql(u8, a.description, b.description)) return false;
    if (!permissionsEqual(a.default_member_permissions, b.default_member_permissions)) return false;
    if (!optionalBoolEqual(a.dm_permission, b.dm_permission)) return false;
    if (!optionalBoolEqual(a.nsfw, b.nsfw)) return false;
    if (!enumSetEqual(commands.IntegrationType, a.integration_types, b.integration_types)) return false;
    if (!enumSetEqual(commands.ContextType, a.contexts, b.contexts)) return false;
    if (!localizationsEqual(a.name_localizations, b.name_localizations)) return false;
    if (!localizationsEqual(a.description_localizations, b.description_localizations)) return false;

    const options_a = try serializeOptions(a.options, scratch_a);
    const options_b = try serializeOptions(b.options, scratch_b);
    return std.mem.eql(u8, options_a, options_b);
}

fn permissionsEqual(a: ?Permissions, b: ?Permissions) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return a.?.bits == b.?.bits;
}

fn optionalBoolEqual(a: ?bool, b: ?bool) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return a.? == b.?;
}

fn enumSetEqual(comptime E: type, a: ?[]const E, b: ?[]const E) bool {
    const left = a orelse &.{};
    const right = b orelse &.{};
    if (left.len != right.len) return false;
    for (left) |value| {
        var found = false;
        for (right) |other| {
            if (other == value) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn localizationsEqual(a: []const Localization, b: []const Localization) bool {
    if (a.len != b.len) return false;
    for (a) |entry| {
        var found = false;
        for (b) |other| {
            if (other.locale == entry.locale and std.mem.eql(u8, other.value, entry.value)) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn serializeOptions(options: ?[]const Option, scratch: []u8) SyncError![]const u8 {
    var writer = std.Io.Writer.fixed(scratch);
    writer.writeByte('[') catch return error.CommandTooLarge;
    const list = options orelse &.{};
    for (list, 0..) |option, index| {
        if (index != 0) writer.writeByte(',') catch return error.CommandTooLarge;
        option.writeJson(&writer) catch |err| switch (err) {
            error.WriteFailed => return error.CommandTooLarge,
            else => return err,
        };
    }
    writer.writeByte(']') catch return error.CommandTooLarge;
    return writer.buffered();
}

const testing = std.testing;

fn command(name: []const u8, description: []const u8) Command {
    return .{ .name = name, .description = description };
}

test "diff reports create, update and unchanged against identity" {
    const existing = [_]Command{
        command("keep", "same"),
        command("change", "old"),
    };
    const desired = [_]Command{
        command("keep", "same"),
        command("change", "new"),
        command("new", "fresh"),
    };
    var out: [3]Change = undefined;
    var scratch_a: [4096]u8 = undefined;
    var scratch_b: [4096]u8 = undefined;
    const count = try diff(testing.allocator, &existing, &desired, &out, .{}, &scratch_a, &scratch_b);
    try testing.expectEqual(@as(usize, 3), count);
    try testing.expectEqual(ChangeKind.unchanged, out[0].kind);
    try testing.expectEqual(ChangeKind.update, out[1].kind);
    try testing.expectEqual(ChangeKind.create, out[2].kind);
}

test "prune is opt-in and off preserves external commands" {
    const existing = [_]Command{ command("external", "kept"), command("ours", "v1") };
    const desired = [_]Command{command("ours", "v2")};
    var out: [4]Change = undefined;
    var scratch_a: [4096]u8 = undefined;
    var scratch_b: [4096]u8 = undefined;

    const without_prune = try diff(testing.allocator, &existing, &desired, &out, .{ .prune = false }, &scratch_a, &scratch_b);
    try testing.expectEqual(@as(usize, 1), without_prune);
    try testing.expectEqual(ChangeKind.update, out[0].kind);

    const with_prune = try diff(testing.allocator, &existing, &desired, &out, .{ .prune = true }, &scratch_a, &scratch_b);
    try testing.expectEqual(@as(usize, 2), with_prune);
    try testing.expectEqualStrings("external", out[1].name);
    try testing.expectEqual(ChangeKind.remove, out[1].kind);
}

test "handler changes and localization order do not force updates" {
    var a = command("cmd", "desc");
    var b = command("cmd", "desc");
    a.name_localizations = &.{ .{ .locale = .fr, .value = "a" }, .{ .locale = .de, .value = "b" } };
    b.name_localizations = &.{ .{ .locale = .de, .value = "b" }, .{ .locale = .fr, .value = "a" } };
    a.handler = .discord_launch_activity;
    b.handler = null;

    var scratch_a: [4096]u8 = undefined;
    var scratch_b: [4096]u8 = undefined;
    try testing.expect(try equivalent(a, b, &scratch_a, &scratch_b));
}

test "option order and names are significant" {
    var a = command("cmd", "desc");
    var b = command("cmd", "desc");
    const option_a = [_]Option{.{ .type = .string, .name = "first", .description = "d" }};
    const option_b = [_]Option{.{ .type = .string, .name = "second", .description = "d" }};
    a.options = &option_a;
    b.options = &option_b;

    var scratch_a: [4096]u8 = undefined;
    var scratch_b: [4096]u8 = undefined;
    try testing.expect(!try equivalent(a, b, &scratch_a, &scratch_b));
}

test "small preview buffers are explicit" {
    const desired = [_]Command{ command("one", "d"), command("two", "d") };
    var out: [1]Change = undefined;
    var scratch_a: [4096]u8 = undefined;
    var scratch_b: [4096]u8 = undefined;
    try testing.expectError(
        error.PreviewTooSmall,
        diff(testing.allocator, &.{}, &desired, &out, .{}, &scratch_a, &scratch_b),
    );
}
