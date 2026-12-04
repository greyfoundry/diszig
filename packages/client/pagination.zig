//! Scoped pagination state for message controls.
//!
//! A paginator owns one message: a stable token ties every button to the state
//! that created it, and the owner id rejects clicks from other users. Buttons
//! carry `<prefix>:<owner>:<token>:<action>` so a stale message from a previous
//! process cannot move the current paginator. No I/O, no implicit ACK: the
//! caller acknowledges exactly once after `handle` returns.

const std = @import("std");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const Error = error{
    InvalidPageCount,
    OutOfRange,
    NotOwner,
    StaleToken,
    InvalidCustomId,
    BufferTooSmall,
    ExpiredToken,
    OutOfMemory,
};

pub const Action = enum {
    first,
    previous,
    next,
    last,
};

pub const Paginator = struct {
    page: usize,
    page_count: usize,
    owner_id: Snowflake,
    token: u64,
    /// Optional wall-clock expiry for the interaction-edit window.
    expires_at_ms: ?i64 = null,

    pub fn init(owner_id: Snowflake, token: u64, page_count: usize, page: usize) Error!Paginator {
        if (page_count == 0) return error.InvalidPageCount;
        if (page >= page_count) return error.OutOfRange;
        return .{ .page = page, .page_count = page_count, .owner_id = owner_id, .token = token };
    }

    pub fn withExpiry(self: Paginator, expires_at_ms: ?i64) Paginator {
        var copy = self;
        copy.expires_at_ms = expires_at_ms;
        return copy;
    }

    /// True once the interaction edit window has closed.
    pub fn isExpired(self: Paginator, now_ms: i64) bool {
        const expiry = self.expires_at_ms orelse return false;
        return now_ms >= expiry;
    }

    pub fn isFirst(self: Paginator) bool {
        return self.page == 0;
    }

    pub fn isLast(self: Paginator) bool {
        return self.page + 1 == self.page_count;
    }

    /// Moves one page forward. Returns false at the last page without wrapping.
    pub fn next(self: *Paginator) bool {
        if (self.isLast()) return false;
        self.page += 1;
        return true;
    }

    /// Moves one page back. Returns false at the first page without wrapping.
    pub fn previous(self: *Paginator) bool {
        if (self.isFirst()) return false;
        self.page -= 1;
        return true;
    }

    pub fn goto(self: *Paginator, page: usize) Error!void {
        if (page >= self.page_count) return error.OutOfRange;
        self.page = page;
    }

    /// Invalidates outstanding controls: rotates the token and closes the
    /// window immediately, so stale buttons fail instead of editing a message
    /// the application no longer owns.
    pub fn invalidate(self: *Paginator) void {
        self.token +%= 1;
        if (self.token == 0) self.token = 1;
        self.expires_at_ms = 0;
    }

    /// Serializes a control id. The caller supplies the prefix and buffer; the
    /// result is stable for a given owner, token and action.
    pub fn encodeId(self: Paginator, buffer: []u8, prefix: []const u8, action: Action) Error![]const u8 {
        var writer = std.Io.Writer.fixed(buffer);
        writer.print("{s}:{d}:{x}:{s}", .{
            prefix,
            self.owner_id.toU64(),
            self.token,
            @tagName(action),
        }) catch return error.BufferTooSmall;
        return writer.buffered();
    }

    /// Validates a control click and applies its action. The caller must check
    /// the returned action and acknowledge the interaction once. Wrong owners,
    /// stale tokens, foreign prefixes and malformed ids are explicit errors;
    /// nothing moves.
    pub fn handle(self: *Paginator, prefix: []const u8, custom_id: []const u8, actor_id: Snowflake, now_ms: i64) Error!Action {
        if (actor_id.toU64() != self.owner_id.toU64()) return error.NotOwner;
        if (self.isExpired(now_ms)) return error.ExpiredToken;
        if (!std.mem.startsWith(u8, custom_id, prefix) or
            custom_id.len <= prefix.len or
            custom_id[prefix.len] != ':')
        {
            return error.InvalidCustomId;
        }
        const parsed = try parseId(custom_id);
        if (parsed.owner_id.toU64() != self.owner_id.toU64()) return error.NotOwner;
        if (parsed.token != self.token) return error.StaleToken;
        switch (parsed.action) {
            .first => try self.goto(0),
            .previous => _ = self.previous(),
            .next => _ = self.next(),
            .last => try self.goto(self.page_count - 1),
        }
        return parsed.action;
    }
};

pub const ParsedId = struct {
    owner_id: Snowflake,
    token: u64,
    action: Action,
};

/// Parses the last three colon-separated components; the prefix may itself
/// contain colons.
pub fn parseId(custom_id: []const u8) Error!ParsedId {
    if (custom_id.len > 100) return error.InvalidCustomId;
    var index = custom_id.len;
    var action_text: ?[]const u8 = null;
    var token_text: ?[]const u8 = null;
    var owner_text: ?[]const u8 = null;

    var parts_found: usize = 0;
    while (parts_found < 3) {
        const colon = std.mem.lastIndexOfScalar(u8, custom_id[0..index], ':') orelse return error.InvalidCustomId;
        const part = custom_id[colon + 1 .. index];
        switch (parts_found) {
            0 => action_text = part,
            1 => token_text = part,
            2 => owner_text = part,
            else => unreachable,
        }
        index = colon;
        parts_found += 1;
    }
    if (index == 0) return error.InvalidCustomId;

    const action = std.meta.stringToEnum(Action, action_text.?) orelse return error.InvalidCustomId;
    const token = std.fmt.parseInt(u64, token_text.?, 16) catch return error.InvalidCustomId;
    const owner_id = Snowflake.parse(owner_text.?) catch return error.InvalidCustomId;
    return .{ .owner_id = owner_id, .token = token, .action = action };
}

pub const PageLoader = *const fn (context: *anyopaque, page: usize) anyerror![]u8;

/// Bounded lazy-page cache over a paginator. The loader returns owned bytes;
/// the cache owns them until eviction or deinit. Callers serialize rapid
/// clicks themselves (one load per page at a time).
pub const Lazy = struct {
    allocator: std.mem.Allocator,
    paginator: Paginator,
    slots: []?CachedPage,
    cursor: usize = 0,
    loader: PageLoader,
    context: *anyopaque,

    pub const CachedPage = struct {
        page: usize,
        data: []u8,
    };

    pub fn init(
        allocator: std.mem.Allocator,
        paginator: Paginator,
        cache_pages: usize,
        loader: PageLoader,
        context: *anyopaque,
    ) Error!Lazy {
        if (cache_pages == 0) return error.InvalidPageCount;
        const slots = try allocator.alloc(?CachedPage, cache_pages);
        @memset(slots, null);
        return .{
            .allocator = allocator,
            .paginator = paginator,
            .slots = slots,
            .loader = loader,
            .context = context,
        };
    }

    pub fn deinit(self: *Lazy) void {
        for (self.slots) |*slot| {
            if (slot.*) |*cached| self.allocator.free(cached.data);
            slot.* = null;
        }
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    /// Returns cached page bytes or loads and caches them. The returned slice
    /// is borrowed until eviction or deinit.
    pub fn get(self: *Lazy, page: usize) ![]const u8 {
        if (page >= self.paginator.page_count) return error.OutOfRange;
        for (self.slots) |slot| {
            if (slot) |cached| {
                if (cached.page == page) return cached.data;
            }
        }

        const data = try self.loader(self.context, page);
        errdefer self.allocator.free(data);

        const index = self.cursor % self.slots.len;
        if (self.slots[index]) |*cached| self.allocator.free(cached.data);
        self.slots[index] = .{ .page = page, .data = data };
        self.cursor +%= 1;
        return data;
    }
};

const testing = std.testing;

fn owner() !Snowflake {
    return Snowflake.parse("42");
}

test "navigation clamps without wrapping" {
    var paginator = try Paginator.init(try owner(), 7, 3, 0);
    try testing.expect(paginator.isFirst());
    try testing.expect(!paginator.previous());
    try testing.expect(paginator.next());
    try testing.expectEqual(@as(usize, 1), paginator.page);
    try testing.expect(paginator.next());
    try testing.expect(paginator.isLast());
    try testing.expect(!paginator.next());
    try paginator.goto(0);
    try testing.expect(paginator.isFirst());
    try testing.expectError(error.OutOfRange, paginator.goto(3));
}

test "control ids round-trip and reject stale or foreign clicks" {
    var paginator = try Paginator.init(try owner(), 0xABCD, 5, 2);
    var buffer: [100]u8 = undefined;
    const id = try paginator.encodeId(&buffer, "pages", .next);

    try testing.expectEqual(.next, try paginator.handle("pages", id, try owner(), 0));
    try testing.expectEqual(@as(usize, 3), paginator.page);
    try testing.expectError(error.NotOwner, paginator.handle("pages", id, try Snowflake.parse("43"), 0));
    try testing.expectError(error.InvalidCustomId, paginator.handle("other", id, try owner(), 0));

    var stale = try Paginator.init(try owner(), 0x1234, 5, 2);
    try testing.expectError(error.StaleToken, stale.handle("pages", id, try owner(), 0));
}

test "malformed ids and invalid page counts are explicit" {
    try testing.expectError(error.InvalidPageCount, Paginator.init(try owner(), 1, 0, 0));
    try testing.expectError(error.OutOfRange, Paginator.init(try owner(), 1, 2, 2));
    try testing.expectError(error.InvalidCustomId, parseId("pages:42:zz:next"));
    try testing.expectError(error.InvalidCustomId, parseId("pages:42:1:jump"));
    try testing.expectError(error.InvalidCustomId, parseId("pages:42:1"));
}

test "expired controls cannot move the paginator" {
    var paginator = try Paginator.init(try owner(), 5, 3, 1);
    paginator = paginator.withExpiry(2_000);
    var buffer: [100]u8 = undefined;
    const id = try paginator.encodeId(&buffer, "pages", .next);

    try testing.expect(!paginator.isExpired(1_999));
    try testing.expect(paginator.isExpired(2_000));
    try testing.expectError(error.ExpiredToken, paginator.handle("pages", id, try owner(), 2_000));
    try testing.expectEqual(@as(usize, 1), paginator.page);
}
const LoaderState = struct { calls: usize = 0 };

fn testLoader(context: *anyopaque, page: usize) anyerror![]u8 {
    const state: *LoaderState = @ptrCast(@alignCast(context));
    state.calls += 1;
    return std.fmt.allocPrint(testing.allocator, "page-{d}", .{page});
}

test "lazy pages cache and evict within bounds" {
    var state = LoaderState{};
    var lazy = try Lazy.init(testing.allocator, try Paginator.init(try owner(), 1, 3, 0), 2, testLoader, &state);
    defer lazy.deinit();

    try testing.expectEqualStrings("page-0", try lazy.get(0));
    try testing.expectEqual(@as(usize, 1), state.calls);
    try testing.expectEqualStrings("page-0", try lazy.get(0));
    try testing.expectEqual(@as(usize, 1), state.calls);

    _ = try lazy.get(1);
    _ = try lazy.get(2);
    try testing.expectEqual(@as(usize, 3), state.calls);
    _ = try lazy.get(0);
    try testing.expectEqual(@as(usize, 4), state.calls);
    try testing.expectError(error.OutOfRange, lazy.get(3));
}
test "invalidate rotates the token and closes the window" {
    var paginator = try Paginator.init(try owner(), 9, 3, 0);
    var buffer: [100]u8 = undefined;
    const id = try paginator.encodeId(&buffer, "pages", .next);
    paginator.invalidate();
    try testing.expect(paginator.isExpired(0));
    try testing.expectError(error.ExpiredToken, paginator.handle("pages", id, try owner(), 0));
}
