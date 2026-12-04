//! Unbiased, distinct giveaway winner selection.
//!
//! Production callers pass `std.crypto.random`; tests inject a seeded
//! `std.Random.DefaultPrng`. Selection uses rejection sampling over the u64
//! weight range (`uintLessThan`), not modulo, so the distribution is not
//! biased. Entrants with zero weight are rejected instead of silently ignored.
//!
//! The caller owns eligibility: build the entrant list from the roles, account
//! age or other rules the giveaway documents, and persist the returned winners
//! before announcing them. This module performs no I/O and keeps no state.
//! Reaction entries are validated against an explicit emoji allowlist; button
//! entries are validated by custom-id shape.

const std = @import("std");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const EntryKind = enum {
    button,
    reaction,
};

pub const Error = error{
    NoEntrants,
    ZeroWeight,
    WeightOverflow,
    InvalidEntryId,
    BufferTooSmall,
};

/// Encodes a button-entry custom id as `<prefix>:enter:<token-hex>`. The token
/// ties the button to the giveaway generation; reaction entries use the message
/// id directly and are validated by the caller.
pub fn encodeButtonEntry(buffer: []u8, prefix: []const u8, token: u64) Error![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    writer.print("{s}:enter:{x}", .{ prefix, token }) catch return error.BufferTooSmall;
    return writer.buffered();
}

pub const ButtonEntry = struct {
    token: u64,
};

/// Parses a button-entry id, rejecting foreign prefixes and malformed tokens.
pub fn parseButtonEntry(custom_id: []const u8, prefix: []const u8) Error!ButtonEntry {
    if (custom_id.len > 100) return error.InvalidEntryId;
    if (!std.mem.startsWith(u8, custom_id, prefix)) return error.InvalidEntryId;
    if (custom_id.len <= prefix.len or custom_id[prefix.len] != ':') return error.InvalidEntryId;
    const rest = custom_id[prefix.len + 1 ..];
    const marker = "enter:";
    if (!std.mem.startsWith(u8, rest, marker)) return error.InvalidEntryId;
    const token = std.fmt.parseInt(u64, rest[marker.len..], 16) catch return error.InvalidEntryId;
    return .{ .token = token };
}

pub const Entrant = struct {
    user_id: Snowflake,
    /// Relative weight. Every entrant must be at least 1.
    weight: u64 = 1,
};

/// Maximum number of allowed reaction emoji names. Discord caps distinct
/// reactions per message at 20; this leaves headroom for aliases while keeping
/// the linear scan bounded. A longer allowlist is a caller bug and is rejected
/// rather than silently truncated.
pub const max_reaction_allowlist: usize = 32;

/// True when `emoji_name` exactly matches one entry of `allowed`. A null or
/// empty emoji name never matches, and an allowlist longer than
/// `max_reaction_allowlist` is treated as invalid (returns false).
pub fn reactionAllowed(emoji_name: ?[]const u8, allowed: []const []const u8) bool {
    const name = emoji_name orelse return false;
    if (name.len == 0) return false;
    if (allowed.len > max_reaction_allowlist) return false;
    for (allowed) |candidate| {
        if (std.mem.eql(u8, candidate, name)) return true;
    }
    return false;
}

/// Validates a reaction entry and returns the giveaway message id. The message
/// id must be non-zero and the reaction must pass `reactionAllowed`; anything
/// else returns `error.InvalidEntryId`.
pub fn parseReactionEntry(message_id: u64, emoji_name: ?[]const u8, allowed: []const []const u8) Error!u64 {
    if (message_id == 0) return error.InvalidEntryId;
    if (!reactionAllowed(emoji_name, allowed)) return error.InvalidEntryId;
    return message_id;
}

/// Selects up to `out.len` distinct winners. Returns the number written;
/// asking for more winners than entrants returns all entrants in random order.
/// The random source must be cryptographically secure in production.
pub fn selectWinners(
    allocator: std.mem.Allocator,
    entrants: []const Entrant,
    out: []Snowflake,
    random: std.Random,
) !usize {
    if (entrants.len == 0) return error.NoEntrants;

    var total: u64 = 0;
    for (entrants) |entrant| {
        if (entrant.weight == 0) return error.ZeroWeight;
        total = std.math.add(u64, total, entrant.weight) catch return error.WeightOverflow;
    }

    const count = @min(out.len, entrants.len);
    if (count == 0) return 0;

    const indices = try allocator.alloc(usize, entrants.len);
    defer allocator.free(indices);
    for (indices, 0..) |*index, position| index.* = position;

    var remaining_weight = total;
    var remaining_count = entrants.len;
    for (0..count) |slot| {
        const target = random.uintLessThan(u64, remaining_weight);
        var cumulative: u64 = 0;
        var chosen: usize = 0;
        for (indices[0..remaining_count], 0..) |entrant_index, position| {
            cumulative += entrants[entrant_index].weight;
            if (target < cumulative) {
                chosen = position;
                break;
            }
        }

        out[slot] = entrants[indices[chosen]].user_id;
        remaining_weight -= entrants[indices[chosen]].weight;
        std.mem.swap(usize, &indices[chosen], &indices[remaining_count - 1]);
        remaining_count -= 1;
    }
    return count;
}

/// Selects winners while excluding users who already won (rerolls). Returns
/// `error.NoEntrants` when every entrant is excluded.
pub fn selectWinnersExcluding(
    allocator: std.mem.Allocator,
    entrants: []const Entrant,
    excluded: []const u64,
    out: []Snowflake,
    random: std.Random,
) !usize {
    const filtered = try allocator.alloc(Entrant, entrants.len);
    defer allocator.free(filtered);
    var count: usize = 0;
    for (entrants) |entrant| {
        var skip = false;
        for (excluded) |user_id| {
            if (entrant.user_id.toU64() == user_id) {
                skip = true;
                break;
            }
        }
        if (skip) continue;
        filtered[count] = entrant;
        count += 1;
    }
    if (count == 0) return error.NoEntrants;
    return selectWinners(allocator, filtered[0..count], out, random);
}

const testing = std.testing;

test "a single entrant always wins" {
    var prng = std.Random.DefaultPrng.init(1);
    const one = try Snowflake.parse("1");
    var out: [1]Snowflake = undefined;
    const count = try selectWinners(testing.allocator, &.{.{ .user_id = one }}, &out, prng.random());
    try testing.expectEqual(@as(usize, 1), count);
    try testing.expectEqual(one.toU64(), out[0].toU64());
}

test "seeded selection is deterministic and distinct" {
    var prng = std.Random.DefaultPrng.init(0xC0FFEE);
    const random = prng.random();

    const entrants = [_]Entrant{
        .{ .user_id = try Snowflake.parse("1"), .weight = 1 },
        .{ .user_id = try Snowflake.parse("2"), .weight = 1 },
        .{ .user_id = try Snowflake.parse("3"), .weight = 1 },
        .{ .user_id = try Snowflake.parse("4"), .weight = 1 },
    };
    var first: [3]Snowflake = undefined;
    var second: [3]Snowflake = undefined;
    const first_count = try selectWinners(testing.allocator, &entrants, &first, random);
    try testing.expectEqual(@as(usize, 3), first_count);

    var replay = std.Random.DefaultPrng.init(0xC0FFEE);
    const replay_count = try selectWinners(testing.allocator, &entrants, &second, replay.random());
    try testing.expectEqual(first_count, replay_count);
    for (first, second) |a, b| try testing.expectEqual(a.toU64(), b.toU64());

    try testing.expect(first[0].toU64() != first[1].toU64());
    try testing.expect(first[0].toU64() != first[2].toU64());
    try testing.expect(first[1].toU64() != first[2].toU64());
}

test "winner count clamps and every winner is an entrant" {
    var prng = std.Random.DefaultPrng.init(7);
    const entrants = [_]Entrant{
        .{ .user_id = try Snowflake.parse("10"), .weight = 5 },
        .{ .user_id = try Snowflake.parse("20"), .weight = 1 },
    };
    var out: [4]Snowflake = undefined;
    const count = try selectWinners(testing.allocator, &entrants, &out, prng.random());
    try testing.expectEqual(@as(usize, 2), count);
    for (out[0..count]) |winner| {
        try testing.expect(winner.toU64() == 10 or winner.toU64() == 20);
    }
    try testing.expect(out[0].toU64() != out[1].toU64());
}

test "zero weight and overflow are explicit" {
    var prng = std.Random.DefaultPrng.init(3);
    var out: [1]Snowflake = undefined;
    try testing.expectError(
        error.ZeroWeight,
        selectWinners(testing.allocator, &.{.{ .user_id = try Snowflake.parse("1"), .weight = 0 }}, &out, prng.random()),
    );
    try testing.expectError(
        error.NoEntrants,
        selectWinners(testing.allocator, &.{}, &out, prng.random()),
    );

    const heavy = [_]Entrant{
        .{ .user_id = try Snowflake.parse("1"), .weight = std.math.maxInt(u64) },
        .{ .user_id = try Snowflake.parse("2"), .weight = 2 },
    };
    try testing.expectError(error.WeightOverflow, selectWinners(testing.allocator, &heavy, &out, prng.random()));
}
test "rerolls exclude previous winners and fail when everyone won" {
    var prng = std.Random.DefaultPrng.init(99);
    const entrants = [_]Entrant{
        .{ .user_id = try Snowflake.parse("1") },
        .{ .user_id = try Snowflake.parse("2") },
        .{ .user_id = try Snowflake.parse("3") },
    };
    var out: [2]Snowflake = undefined;
    const count = try selectWinnersExcluding(
        testing.allocator,
        &entrants,
        &.{ 1, 2 },
        &out,
        prng.random(),
    );
    try testing.expectEqual(@as(usize, 1), count);
    try testing.expectEqual(@as(u64, 3), out[0].toU64());

    try testing.expectError(
        error.NoEntrants,
        selectWinnersExcluding(testing.allocator, &entrants, &.{ 1, 2, 3 }, &out, prng.random()),
    );
}
test "button entry ids round-trip and reject foreign prefixes" {
    var buffer: [100]u8 = undefined;
    const id = try encodeButtonEntry(&buffer, "give", 42);
    try testing.expectEqualStrings("give:enter:2a", id);
    const parsed = try parseButtonEntry(id, "give");
    try testing.expectEqual(@as(u64, 42), parsed.token);
    try testing.expectError(error.InvalidEntryId, parseButtonEntry(id, "other"));
    try testing.expectError(error.InvalidEntryId, parseButtonEntry("give:enter:zz", "give"));
    try testing.expectError(error.InvalidEntryId, parseButtonEntry("give:wrong:2a", "give"));
}

test "reaction entry requires an exact allowlisted emoji" {
    const allowed = [_][]const u8{ "🎉", "ok" };
    try testing.expect(reactionAllowed("🎉", &allowed));
    try testing.expect(reactionAllowed("ok", &allowed));
    try testing.expect(!reactionAllowed("okay", &allowed));
    try testing.expect(!reactionAllowed("OK", &allowed));
    try testing.expect(!reactionAllowed("", &allowed));
    try testing.expect(!reactionAllowed(null, &allowed));
    try testing.expect(!reactionAllowed("ok", &.{}));

    try testing.expectEqual(@as(u64, 500), try parseReactionEntry(500, "ok", &allowed));
    try testing.expectError(error.InvalidEntryId, parseReactionEntry(500, "nope", &allowed));
    try testing.expectError(error.InvalidEntryId, parseReactionEntry(500, null, &allowed));
    try testing.expectError(error.InvalidEntryId, parseReactionEntry(500, "", &allowed));
    try testing.expectError(error.InvalidEntryId, parseReactionEntry(0, "ok", &allowed));
}

test "oversized reaction allowlists are rejected" {
    var oversized: [max_reaction_allowlist + 1][]const u8 = undefined;
    for (&oversized) |*entry| entry.* = "ok";
    try testing.expect(!reactionAllowed("ok", &oversized));
    try testing.expectError(error.InvalidEntryId, parseReactionEntry(7, "ok", &oversized));
}
