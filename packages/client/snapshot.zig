//! Bounded, versioned guild-metadata snapshot.
//!
//! The snapshot covers documented reconstructible metadata: role names,
//! positions, colours and permission bits, plus channel kind/name, overwrites
//! and forum tags. It deliberately excludes messages, assets and secrets.
//! Encoding is a versioned little-endian format with explicit bounds, and the
//! content hash lets a restore plan detect a changed file.
//!
//! `incomplete` records that the source cache was missing data; a restore must
//! not silently treat an incomplete snapshot as complete.

const std = @import("std");
const protocol = @import("protocol");
const managers = @import("managers.zig");

pub const schema_version: u16 = 1;

pub const limits = struct {
    pub const roles: usize = 250;
    pub const channels: usize = 1000;
    pub const overwrites: usize = 100;
    pub const tags: usize = 25;
    pub const name_bytes: usize = 100;
};

pub const Error = error{
    InvalidEncoding,
    TooManyItems,
    NameTooLong,
    BufferTooSmall,
    OutOfMemory,
    DestructiveNotAuthorized,
    Unmapped,
};

pub const Role = struct {
    name: []u8,
    position: i64,
    permissions: u64,
    color: i64,

    fn deinit(self: *Role, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        self.* = undefined;
    }
};

pub const Overwrite = struct {
    id: u64,
    kind: u8,
    allow: u64,
    deny: u64,
};

pub const Tag = struct {
    id: u64,
    name: []u8,
    moderated: bool,
    emoji_name: ?[]u8,

    fn deinit(self: *Tag, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        if (self.emoji_name) |name| allocator.free(name);
        self.* = undefined;
    }
};

pub const Channel = struct {
    id: u64,
    guild_id: u64,
    kind: ?u16,
    name: ?[]u8,
    overwrites: []Overwrite,
    tags: []Tag,

    fn deinit(self: *Channel, allocator: std.mem.Allocator) void {
        if (self.name) |name| allocator.free(name);
        allocator.free(self.overwrites);
        for (self.tags) |*tag| tag.deinit(allocator);
        allocator.free(self.tags);
        self.* = undefined;
    }
};

pub const Snapshot = struct {
    schema: u16 = schema_version,
    guild_id: u64,
    created_ms: i64,
    incomplete: bool,
    roles: []Role,
    channels: []Channel,

    pub fn deinit(self: *Snapshot, allocator: std.mem.Allocator) void {
        for (self.roles) |*role| role.deinit(allocator);
        allocator.free(self.roles);
        for (self.channels) |*channel| channel.deinit(allocator);
        allocator.free(self.channels);
        self.* = undefined;
    }

    /// Copies cache rows into an owned snapshot. Strings longer than the limit
    /// are rejected instead of truncated.
    pub fn build(
        allocator: std.mem.Allocator,
        guild_id: u64,
        created_ms: i64,
        incomplete: bool,
        roles: []const managers.Role,
        channels: []const managers.Channel,
    ) !Snapshot {
        if (roles.len > limits.roles or channels.len > limits.channels) return error.TooManyItems;

        const role_slice = try allocator.alloc(Role, roles.len);
        var role_filled: usize = 0;
        errdefer {
            for (role_slice[0..role_filled]) |*role| role.deinit(allocator);
            allocator.free(role_slice);
        }
        for (roles, 0..) |role, index| {
            const name = role.name orelse "";
            if (name.len > limits.name_bytes) return error.NameTooLong;
            role_slice[index] = .{
                .name = try allocator.dupe(u8, name),
                .position = role.position orelse 0,
                .permissions = role.permissions,
                .color = role.color orelse 0,
            };
            role_filled += 1;
        }

        const channel_slice = try allocator.alloc(Channel, channels.len);
        var channel_filled: usize = 0;
        errdefer {
            for (channel_slice[0..channel_filled]) |*channel| channel.deinit(allocator);
            allocator.free(channel_slice);
        }
        for (channels, 0..) |channel, index| {
            channel_slice[index] = try copyChannel(allocator, channel);
            channel_filled += 1;
        }

        return .{
            .guild_id = guild_id,
            .created_ms = created_ms,
            .incomplete = incomplete,
            .roles = role_slice,
            .channels = channel_slice,
        };
    }

    /// Encodes into the caller's buffer and returns the used slice.
    pub fn encode(self: Snapshot, buffer: []u8) Error![]const u8 {
        if (self.roles.len > limits.roles or self.channels.len > limits.channels) return error.TooManyItems;
        var writer = std.Io.Writer.fixed(buffer);
        writeBytes(&writer, "DSZ1") catch return error.BufferTooSmall;
        try putU16(&writer, self.schema);
        putByte(&writer, if (self.incomplete) 1 else 0) catch return error.BufferTooSmall;
        putByte(&writer, 0) catch return error.BufferTooSmall;
        try putU64(&writer, self.guild_id);
        try putI64(&writer, self.created_ms);
        try putU16(&writer, @intCast(self.roles.len));
        try putU16(&writer, @intCast(self.channels.len));

        for (self.roles) |role| {
            try putI64(&writer, role.position);
            try putU64(&writer, role.permissions);
            try putI64(&writer, role.color);
            try putString(&writer, role.name);
        }

        for (self.channels) |channel| {
            if (channel.overwrites.len > limits.overwrites or channel.tags.len > limits.tags) return error.TooManyItems;
            try putU64(&writer, channel.id);
            try putU64(&writer, channel.guild_id);
            try putU16(&writer, channel.kind orelse 0xFFFF);
            if (channel.name) |name| {
                try putString(&writer, name);
            } else {
                try putU16(&writer, 0xFFFF);
            }
            try putU16(&writer, @intCast(channel.overwrites.len));
            for (channel.overwrites) |overwrite| {
                try putU64(&writer, overwrite.id);
                putByte(&writer, overwrite.kind) catch return error.BufferTooSmall;
                putByte(&writer, 0) catch return error.BufferTooSmall;
                try putU64(&writer, overwrite.allow);
                try putU64(&writer, overwrite.deny);
            }
            try putU16(&writer, @intCast(channel.tags.len));
            for (channel.tags) |tag| {
                try putU64(&writer, tag.id);
                try putString(&writer, tag.name);
                putByte(&writer, if (tag.moderated) 1 else 0) catch return error.BufferTooSmall;
                if (tag.emoji_name) |name| {
                    try putString(&writer, name);
                } else {
                    try putU16(&writer, 0xFFFF);
                }
            }
        }
        return writer.buffered();
    }

    /// Decodes a snapshot, enforcing every bound before allocating.
    pub fn decode(allocator: std.mem.Allocator, bytes: []const u8) Error!Snapshot {
        var cursor = Cursor{ .bytes = bytes };
        const magic = cursor.take(4) catch return error.InvalidEncoding;
        if (!std.mem.eql(u8, magic, "DSZ1")) return error.InvalidEncoding;
        const schema = cursor.readU16() catch return error.InvalidEncoding;
        if (schema != schema_version) return error.InvalidEncoding;
        const incomplete = cursor.readByte() catch return error.InvalidEncoding;
        _ = cursor.readByte() catch return error.InvalidEncoding;
        const guild_id = cursor.readU64() catch return error.InvalidEncoding;
        const created_ms = cursor.readI64() catch return error.InvalidEncoding;
        const role_count = cursor.readU16() catch return error.InvalidEncoding;
        const channel_count = cursor.readU16() catch return error.InvalidEncoding;
        if (role_count > limits.roles or channel_count > limits.channels) return error.TooManyItems;

        const roles = try allocator.alloc(Role, role_count);
        var role_filled: usize = 0;
        errdefer {
            for (roles[0..role_filled]) |*role| role.deinit(allocator);
            allocator.free(roles);
        }
        for (0..role_count) |index| {
            const position = cursor.readI64() catch return error.InvalidEncoding;
            const permissions = cursor.readU64() catch return error.InvalidEncoding;
            const color = cursor.readI64() catch return error.InvalidEncoding;
            const name = try cursor.string(allocator);
            roles[index] = .{
                .name = name,
                .position = position,
                .permissions = permissions,
                .color = color,
            };
            role_filled += 1;
        }

        const channels = try allocator.alloc(Channel, channel_count);
        var channel_filled: usize = 0;
        errdefer {
            for (channels[0..channel_filled]) |*channel| channel.deinit(allocator);
            allocator.free(channels);
        }
        for (0..channel_count) |index| {
            channels[index] = try decodeChannel(allocator, &cursor);
            channel_filled += 1;
        }
        if (cursor.pos != bytes.len) return error.InvalidEncoding;

        return .{
            .schema = schema,
            .guild_id = guild_id,
            .created_ms = created_ms,
            .incomplete = incomplete != 0,
            .roles = roles,
            .channels = channels,
        };
    }
};

fn copyChannel(allocator: std.mem.Allocator, channel: managers.Channel) !Channel {
    if (channel.overwrites != null and channel.overwrites.?.len > limits.overwrites) return error.TooManyItems;
    if (channel.tags != null and channel.tags.?.len > limits.tags) return error.TooManyItems;
    var name: ?[]u8 = null;
    errdefer if (name) |value| allocator.free(value);
    if (channel.name) |value| {
        if (value.len > limits.name_bytes) return error.NameTooLong;
        name = try allocator.dupe(u8, value);
    }

    const overwrite_count = if (channel.overwrites) |rows| rows.len else 0;
    const overwrites = try allocator.alloc(Overwrite, overwrite_count);
    var overwrite_filled: usize = 0;
    errdefer allocator.free(overwrites);
    if (channel.overwrites) |rows| {
        for (rows, 0..) |row, index| {
            overwrites[index] = .{
                .id = row.id.toU64(),
                .kind = row.kind,
                .allow = row.allow,
                .deny = row.deny,
            };
            overwrite_filled += 1;
        }
    }

    const tag_count = if (channel.tags) |rows| rows.len else 0;
    const tags = try allocator.alloc(Tag, tag_count);
    var tag_filled: usize = 0;
    errdefer {
        for (tags[0..tag_filled]) |*tag| tag.deinit(allocator);
        allocator.free(tags);
    }
    if (channel.tags) |rows| {
        for (rows, 0..) |row, index| {
            const tag_name = row.name orelse "";
            if (tag_name.len > limits.name_bytes) return error.NameTooLong;
            var tag = Tag{
                .id = row.id.toU64(),
                .name = try allocator.dupe(u8, tag_name),
                .moderated = row.moderated,
                .emoji_name = null,
            };
            errdefer tag.deinit(allocator);
            if (row.emoji_name) |emoji| {
                if (emoji.len > limits.name_bytes) return error.NameTooLong;
                tag.emoji_name = try allocator.dupe(u8, emoji);
            }
            tags[index] = tag;
            tag_filled += 1;
        }
    }

    return .{
        .id = channel.id.toU64(),
        .guild_id = if (channel.guild_id) |id| id.toU64() else 0,
        .kind = channel.type,
        .name = name,
        .overwrites = overwrites,
        .tags = tags,
    };
}

fn decodeChannel(allocator: std.mem.Allocator, cursor: *Cursor) Error!Channel {
    const id = cursor.readU64() catch return error.InvalidEncoding;
    const guild_id = cursor.readU64() catch return error.InvalidEncoding;
    const kind_raw = cursor.readU16() catch return error.InvalidEncoding;
    const name = try cursor.optionalString(allocator);
    errdefer if (name) |value| allocator.free(value);
    const overwrite_count = cursor.readU16() catch return error.InvalidEncoding;
    if (overwrite_count > limits.overwrites) return error.TooManyItems;
    const overwrites = try allocator.alloc(Overwrite, overwrite_count);
    errdefer allocator.free(overwrites);
    for (overwrites) |*overwrite| {
        const overwrite_id = cursor.readU64() catch return error.InvalidEncoding;
        const kind = cursor.readByte() catch return error.InvalidEncoding;
        _ = cursor.readByte() catch return error.InvalidEncoding;
        const allow = cursor.readU64() catch return error.InvalidEncoding;
        const deny = cursor.readU64() catch return error.InvalidEncoding;
        overwrite.* = .{
            .id = overwrite_id,
            .kind = kind,
            .allow = allow,
            .deny = deny,
        };
    }
    const tag_count = cursor.readU16() catch return error.InvalidEncoding;
    if (tag_count > limits.tags) return error.TooManyItems;
    const tags = try allocator.alloc(Tag, tag_count);
    var tag_filled: usize = 0;
    errdefer {
        for (tags[0..tag_filled]) |*tag| tag.deinit(allocator);
        allocator.free(tags);
    }
    for (tags) |*tag| {
        const tag_id = cursor.readU64() catch return error.InvalidEncoding;
        const tag_name = try cursor.string(allocator);
        errdefer allocator.free(tag_name);
        const moderated = cursor.readByte() catch return error.InvalidEncoding;
        const emoji = try cursor.optionalString(allocator);
        tag.* = .{
            .id = tag_id,
            .name = tag_name,
            .moderated = moderated != 0,
            .emoji_name = emoji,
        };
        tag_filled += 1;
    }

    return .{
        .id = id,
        .guild_id = guild_id,
        .kind = if (kind_raw == 0xFFFF) null else kind_raw,
        .name = name,
        .overwrites = overwrites,
        .tags = tags,
    };
}

const Cursor = struct {
    bytes: []const u8,
    pos: usize = 0,

    fn take(self: *Cursor, len: usize) Error![]const u8 {
        if (self.pos + len > self.bytes.len) return error.InvalidEncoding;
        const slice = self.bytes[self.pos .. self.pos + len];
        self.pos += len;
        return slice;
    }

    fn readByte(self: *Cursor) Error!u8 {
        const slice = try self.take(1);
        return slice[0];
    }

    fn readU16(self: *Cursor) Error!u16 {
        const bytes = try self.take(2);
        var buffer: [2]u8 = undefined;
        @memcpy(&buffer, bytes);
        return std.mem.readInt(u16, &buffer, .little);
    }

    fn readU64(self: *Cursor) Error!u64 {
        const bytes = try self.take(8);
        var buffer: [8]u8 = undefined;
        @memcpy(&buffer, bytes);
        return std.mem.readInt(u64, &buffer, .little);
    }

    fn readI64(self: *Cursor) Error!i64 {
        const bytes = try self.take(8);
        var buffer: [8]u8 = undefined;
        @memcpy(&buffer, bytes);
        return std.mem.readInt(i64, &buffer, .little);
    }

    fn string(self: *Cursor, allocator: std.mem.Allocator) Error![]u8 {
        const len = try self.readU16();
        if (len == 0xFFFF or len > limits.name_bytes) return error.InvalidEncoding;
        return allocator.dupe(u8, try self.take(len));
    }

    fn optionalString(self: *Cursor, allocator: std.mem.Allocator) Error!?[]u8 {
        const len = try self.readU16();
        if (len == 0xFFFF) return null;
        if (len > limits.name_bytes) return error.InvalidEncoding;
        return try allocator.dupe(u8, try self.take(len));
    }
};

fn putByte(writer: *std.Io.Writer, value: u8) std.Io.Writer.Error!void {
    try writer.writeByte(value);
}

fn writeBytes(writer: *std.Io.Writer, bytes: []const u8) std.Io.Writer.Error!void {
    try writer.writeAll(bytes);
}

fn putU16(writer: *std.Io.Writer, value: u16) Error!void {
    var buffer: [2]u8 = undefined;
    std.mem.writeInt(u16, &buffer, value, .little);
    writer.writeAll(&buffer) catch return error.BufferTooSmall;
}

fn putU64(writer: *std.Io.Writer, value: u64) Error!void {
    var buffer: [8]u8 = undefined;
    std.mem.writeInt(u64, &buffer, value, .little);
    writer.writeAll(&buffer) catch return error.BufferTooSmall;
}

fn putI64(writer: *std.Io.Writer, value: i64) Error!void {
    var buffer: [8]u8 = undefined;
    std.mem.writeInt(i64, &buffer, value, .little);
    writer.writeAll(&buffer) catch return error.BufferTooSmall;
}

fn putString(writer: *std.Io.Writer, value: []const u8) Error!void {
    if (value.len > limits.name_bytes) return error.NameTooLong;
    try putU16(writer, @intCast(value.len));
    writer.writeAll(value) catch return error.BufferTooSmall;
}

/// SHA-256 of the encoded bytes as lowercase hex, for restore plans.
pub fn contentHash(bytes: []const u8, out: *[64]u8) void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const hex = "0123456789abcdef";
    for (digest, 0..) |byte, index| {
        out[index * 2] = hex[byte >> 4];
        out[index * 2 + 1] = hex[byte & 0x0F];
    }
}

pub const RoleAction = enum { create, update, unchanged };
pub const ChannelAction = enum { create, update, unchanged };

pub const RolePlan = struct {
    action: RoleAction,
    snapshot_index: usize,
    current_index: ?usize,
    name: []const u8,
};

pub const ChannelPlan = struct {
    action: ChannelAction,
    snapshot_index: usize,
    current_index: ?usize,
    name: ?[]const u8,
};

/// Zero-write role merge plan. Matching is by role name; current roles absent
/// from the snapshot are preserved and never reported for deletion.
pub fn planRoles(
    snapshot: Snapshot,
    current: []const managers.Role,
    out: []RolePlan,
) Error!usize {
    if (out.len < snapshot.roles.len) return error.BufferTooSmall;
    var written: usize = 0;
    for (snapshot.roles, 0..) |role, index| {
        var match: ?usize = null;
        for (current, 0..) |existing, current_index| {
            const name = existing.name orelse "";
            if (std.mem.eql(u8, name, role.name)) {
                match = current_index;
                break;
            }
        }
        const action: RoleAction = if (match) |current_index| blk: {
            const existing = current[current_index];
            break :blk if (roleEqual(role, existing)) .unchanged else .update;
        } else .create;
        out[written] = .{
            .action = action,
            .snapshot_index = index,
            .current_index = match,
            .name = role.name,
        };
        written += 1;
    }
    return written;
}

/// Zero-write channel merge plan. Matching is by name and kind; channels that
/// only exist live are preserved.
pub fn planChannels(
    snapshot: Snapshot,
    current: []const managers.Channel,
    out: []ChannelPlan,
) Error!usize {
    if (out.len < snapshot.channels.len) return error.BufferTooSmall;
    var written: usize = 0;
    for (snapshot.channels, 0..) |channel, index| {
        var match: ?usize = null;
        for (current, 0..) |existing, current_index| {
            if (channel.kind != existing.type) continue;
            if (!optionalNameEqual(channel.name, existing.name)) continue;
            match = current_index;
            break;
        }
        const action: ChannelAction = if (match) |current_index| blk: {
            break :blk if (channelEqual(channel, current[current_index])) .unchanged else .update;
        } else .create;
        out[written] = .{
            .action = action,
            .snapshot_index = index,
            .current_index = match,
            .name = channel.name,
        };
        written += 1;
    }
    return written;
}

fn roleEqual(snapshot: Role, current: managers.Role) bool {
    return snapshot.position == (current.position orelse 0) and
        snapshot.permissions == current.permissions and
        snapshot.color == (current.color orelse 0);
}

fn optionalNameEqual(a: ?[]const u8, b: ?[]u8) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return std.mem.eql(u8, a.?, b.?);
}

fn channelEqual(snapshot: Channel, current: managers.Channel) bool {
    if (snapshot.kind != current.type) return false;
    if (!optionalNameEqual(snapshot.name, current.name)) return false;

    const current_overwrites = current.overwrites orelse &.{};
    if (snapshot.overwrites.len != current_overwrites.len) return false;
    for (snapshot.overwrites, 0..) |overwrite, index| {
        const other = current_overwrites[index];
        if (overwrite.id != other.id.toU64() or
            overwrite.kind != other.kind or
            overwrite.allow != other.allow or
            overwrite.deny != other.deny) return false;
    }

    const current_tags = current.tags orelse &.{};
    if (snapshot.tags.len != current_tags.len) return false;
    for (snapshot.tags, 0..) |tag, index| {
        const other = current_tags[index];
        if (tag.id != other.id.toU64() or tag.moderated != other.moderated) return false;
        const other_name = other.name orelse "";
        if (!std.mem.eql(u8, tag.name, other_name)) return false;
        if (!optionalNameEqual(tag.emoji_name, other.emoji_name)) return false;
    }
    return true;
}

pub const Removal = struct {
    current_index: usize,
    name: ?[]const u8,
    kind: ?u16,
};

/// Destructive role removals are gated: without `allow_destructive` this
/// returns `error.DestructiveNotAuthorized` and writes nothing.
pub fn planRoleRemovals(
    snapshot: Snapshot,
    current: []const managers.Role,
    out: []Removal,
    allow_destructive: bool,
) Error!usize {
    if (!allow_destructive) return error.DestructiveNotAuthorized;
    if (out.len < current.len) return error.BufferTooSmall;
    var written: usize = 0;
    for (current, 0..) |existing, index| {
        const name = existing.name orelse "";
        var found = false;
        for (snapshot.roles) |role| {
            if (std.mem.eql(u8, role.name, name)) {
                found = true;
                break;
            }
        }
        if (found) continue;
        out[written] = .{ .current_index = index, .name = existing.name, .kind = null };
        written += 1;
    }
    return written;
}

/// Destructive channel removals follow the same explicit authorization gate.
pub fn planChannelRemovals(
    snapshot: Snapshot,
    current: []const managers.Channel,
    out: []Removal,
    allow_destructive: bool,
) Error!usize {
    if (!allow_destructive) return error.DestructiveNotAuthorized;
    if (out.len < current.len) return error.BufferTooSmall;
    var written: usize = 0;
    for (current, 0..) |existing, index| {
        var found = false;
        for (snapshot.channels) |channel| {
            if (channel.kind == existing.type and optionalNameEqual(channel.name, existing.name)) {
                found = true;
                break;
            }
        }
        if (found) continue;
        out[written] = .{ .current_index = index, .name = existing.name, .kind = existing.type };
        written += 1;
    }
    return written;
}

/// Snapshot index to created-id mapping produced by a restore.
///
/// A role or channel that the restore did not create (an unchanged row, a
/// skipped or failed creation) is stored as null and resolves to
/// `error.Unmapped`. The mapping borrows the caller's buffer: role slots are
/// `ids[0..roles.len]`, channel slots follow, and nothing is allocated or
/// copied. The buffer must stay alive as long as the remap is used.
pub const Remap = struct {
    role_ids: []const ?u64,
    channel_ids: []const ?u64,

    /// Wraps a caller buffer sized for `snapshot.roles.len +
    /// snapshot.channels.len` ids. Rejects a short buffer before reading it.
    pub fn buildRemap(snapshot: Snapshot, ids: []const ?u64) Error!Remap {
        const role_count = snapshot.roles.len;
        if (ids.len < role_count + snapshot.channels.len) return error.BufferTooSmall;
        return .{
            .role_ids = ids[0..role_count],
            .channel_ids = ids[role_count..][0..snapshot.channels.len],
        };
    }

    /// Resolves a snapshot role index. Absent mappings and indices outside the
    /// snapshot are `error.Unmapped`, never zero.
    pub fn resolveRole(self: Remap, index: usize) Error!u64 {
        if (index >= self.role_ids.len) return error.Unmapped;
        return self.role_ids[index] orelse error.Unmapped;
    }

    /// Resolves a snapshot channel index under the same rules.
    pub fn resolveChannel(self: Remap, index: usize) Error!u64 {
        if (index >= self.channel_ids.len) return error.Unmapped;
        return self.channel_ids[index] orelse error.Unmapped;
    }
};

const testing = std.testing;

fn sampleRoles(allocator: std.mem.Allocator) ![]managers.Role {
    const rows = try allocator.alloc(managers.Role, 1);
    rows[0] = .{
        .id = try protocol.Snowflake.parse("3"),
        .guild_id = try protocol.Snowflake.parse("1"),
        .name = try allocator.dupe(u8, "moderator"),
        .position = 2,
        .permissions = 2048,
        .color = 1,
    };
    return rows;
}

fn sampleChannels(allocator: std.mem.Allocator) ![]managers.Channel {
    const rows = try allocator.alloc(managers.Channel, 1);
    rows[0] = .{
        .id = try protocol.Snowflake.parse("4"),
        .guild_id = try protocol.Snowflake.parse("1"),
        .type = 15,
        .name = try allocator.dupe(u8, "forum"),
        .overwrites = try allocator.dupe(managers.Overwrite, &.{.{ .id = try protocol.Snowflake.parse("3"), .kind = 0, .allow = 2048, .deny = 0 }}),
        .tags = try allocator.dupe(managers.ForumTag, &.{.{ .id = try protocol.Snowflake.parse("5"), .name = try allocator.dupe(u8, "bug"), .moderated = true }}),
    };
    return rows;
}

test "snapshot round-trips roles, channels, overwrites and tags" {
    const allocator = testing.allocator;
    const roles = try sampleRoles(allocator);
    defer {
        for (roles) |*role| role.deinit(allocator);
        allocator.free(roles);
    }
    const channels = try sampleChannels(allocator);
    defer {
        for (channels) |*channel| channel.deinit(allocator);
        allocator.free(channels);
    }

    var snapshot = try Snapshot.build(allocator, 1, 1000, false, roles, channels);
    defer snapshot.deinit(allocator);

    var buffer: [4096]u8 = undefined;
    const bytes = try snapshot.encode(&buffer);
    var decoded = try Snapshot.decode(allocator, bytes);
    defer decoded.deinit(allocator);

    try testing.expectEqual(@as(usize, 1), decoded.roles.len);
    try testing.expectEqualStrings("moderator", decoded.roles[0].name);
    try testing.expectEqual(@as(usize, 1), decoded.channels.len);
    try testing.expectEqual(@as(u16, 15), decoded.channels[0].kind.?);
    try testing.expectEqual(@as(usize, 1), decoded.channels[0].overwrites.len);
    try testing.expectEqual(@as(usize, 1), decoded.channels[0].tags.len);
    try testing.expectEqualStrings("bug", decoded.channels[0].tags[0].name);
}

test "snapshot rejects corruption, wrong versions and bounds" {
    const allocator = testing.allocator;
    const roles = try sampleRoles(allocator);
    defer {
        for (roles) |*role| role.deinit(allocator);
        allocator.free(roles);
    }
    var snapshot = try Snapshot.build(allocator, 1, 0, true, roles, &.{});
    defer snapshot.deinit(allocator);
    var buffer: [4096]u8 = undefined;
    const bytes = try snapshot.encode(&buffer);

    try testing.expectError(error.InvalidEncoding, Snapshot.decode(allocator, "XXXX"));

    var corrupt: [4096]u8 = undefined;
    @memcpy(corrupt[0..bytes.len], bytes);
    corrupt[4] = 9;
    try testing.expectError(error.InvalidEncoding, Snapshot.decode(allocator, corrupt[0..bytes.len]));

    try testing.expectError(error.InvalidEncoding, Snapshot.decode(allocator, bytes[0 .. bytes.len - 1]));

    var hash: [64]u8 = undefined;
    contentHash(bytes, &hash);
    var hash2: [64]u8 = undefined;
    contentHash(bytes, &hash2);
    try testing.expectEqualStrings(&hash, &hash2);
    try testing.expectEqual(@as(usize, 64), hash.len);
}

test "snapshot build rejects oversized counts" {
    const allocator = testing.allocator;
    var too_many: [limits.roles + 1]managers.Role = undefined;
    for (&too_many) |*role| role.* = .{
        .id = try protocol.Snowflake.parse("1"),
        .guild_id = try protocol.Snowflake.parse("1"),
    };
    try testing.expectError(error.TooManyItems, Snapshot.build(allocator, 1, 0, false, &too_many, &.{}));
}

test "merge plans are zero-write and never delete live rows" {
    const allocator = testing.allocator;
    const snapshot_roles = try allocator.alloc(managers.Role, 2);
    snapshot_roles[0] = .{ .id = try protocol.Snowflake.parse("3"), .guild_id = try protocol.Snowflake.parse("1"), .name = try allocator.dupe(u8, "moderator"), .position = 2, .permissions = 2048 };
    snapshot_roles[1] = .{ .id = try protocol.Snowflake.parse("4"), .guild_id = try protocol.Snowflake.parse("1"), .name = try allocator.dupe(u8, "new"), .position = 1 };
    defer {
        for (snapshot_roles) |*role| role.deinit(allocator);
        allocator.free(snapshot_roles);
    }

    var snapshot = try Snapshot.build(allocator, 1, 0, false, snapshot_roles, &.{});
    defer snapshot.deinit(allocator);

    var current = [_]managers.Role{
        .{ .id = try protocol.Snowflake.parse("3"), .guild_id = try protocol.Snowflake.parse("1"), .name = try allocator.dupe(u8, "moderator"), .position = 2, .permissions = 4096 },
        .{ .id = try protocol.Snowflake.parse("9"), .guild_id = try protocol.Snowflake.parse("1"), .name = try allocator.dupe(u8, "external") },
    };
    defer for (&current) |*role| role.deinit(allocator);

    var out: [2]RolePlan = undefined;
    const count = try planRoles(snapshot, &current, &out);
    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqual(RoleAction.update, out[0].action);
    try testing.expectEqual(@as(usize, 0), out[0].current_index.?);
    try testing.expectEqual(RoleAction.create, out[1].action);
    try testing.expect(out[1].current_index == null);

    var small: [1]RolePlan = undefined;
    try testing.expectError(error.BufferTooSmall, planRoles(snapshot, &current, &small));

    var channels: [1]ChannelPlan = undefined;
    try testing.expectEqual(@as(usize, 0), try planChannels(snapshot, &.{}, &channels));
}

test "remap resolves created ids and rejects unmapped indices" {
    const allocator = testing.allocator;
    const roles = try allocator.alloc(managers.Role, 2);
    roles[0] = .{
        .id = try protocol.Snowflake.parse("3"),
        .guild_id = try protocol.Snowflake.parse("1"),
        .name = try allocator.dupe(u8, "alpha"),
    };
    roles[1] = .{
        .id = try protocol.Snowflake.parse("4"),
        .guild_id = try protocol.Snowflake.parse("1"),
        .name = try allocator.dupe(u8, "beta"),
    };
    defer {
        for (roles) |*role| role.deinit(allocator);
        allocator.free(roles);
    }
    const channels = try sampleChannels(allocator);
    defer {
        for (channels) |*channel| channel.deinit(allocator);
        allocator.free(channels);
    }

    var snapshot = try Snapshot.build(allocator, 1, 0, false, roles, channels);
    defer snapshot.deinit(allocator);

    var ids: [3]?u64 = .{ 900, null, 901 };
    const remap = try Remap.buildRemap(snapshot, &ids);
    try testing.expectEqual(@as(u64, 900), try remap.resolveRole(0));
    try testing.expectError(error.Unmapped, remap.resolveRole(1));
    try testing.expectEqual(@as(u64, 901), try remap.resolveChannel(0));
    try testing.expectError(error.Unmapped, remap.resolveRole(2));
    try testing.expectError(error.Unmapped, remap.resolveChannel(1));

    var small: [2]?u64 = .{ 1, 2 };
    try testing.expectError(error.BufferTooSmall, Remap.buildRemap(snapshot, &small));

    var wider: [5]?u64 = .{ 0, 0, 700, 701, 702 };
    const shifted = try Remap.buildRemap(snapshot, wider[2..]);
    try testing.expectEqual(@as(u64, 700), try shifted.resolveRole(0));
    try testing.expectEqual(@as(u64, 701), try shifted.resolveRole(1));
    try testing.expectEqual(@as(u64, 702), try shifted.resolveChannel(0));
}

fn putLeInt(comptime T: type, dest: []u8, value: T) void {
    var buffer: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buffer, value, .little);
    @memcpy(dest[0..@sizeOf(T)], &buffer);
}

/// Writes the fixed 28-byte snapshot header used by hostile decode fixtures.
fn writeHeader(out: []u8, role_count: u16, channel_count: u16) void {
    @memcpy(out[0..4], "DSZ1");
    putLeInt(u16, out[4..6], schema_version);
    out[6] = 0;
    out[7] = 0;
    putLeInt(u64, out[8..16], 1);
    putLeInt(i64, out[16..24], 0);
    putLeInt(u16, out[24..26], role_count);
    putLeInt(u16, out[26..28], channel_count);
}

test "decode rejects header counts above the limits" {
    const allocator = testing.allocator;
    var header: [28]u8 = undefined;

    writeHeader(&header, @intCast(limits.roles + 1), 0);
    try testing.expectError(error.TooManyItems, Snapshot.decode(allocator, &header));

    writeHeader(&header, 0, @intCast(limits.channels + 1));
    try testing.expectError(error.TooManyItems, Snapshot.decode(allocator, &header));
}

test "decode rejects names above the length limit" {
    const allocator = testing.allocator;
    var bytes: [28 + 8 + 8 + 8 + 2 + limits.name_bytes + 1]u8 = undefined;
    writeHeader(bytes[0..28], 1, 0);
    var offset: usize = 28;
    putLeInt(i64, bytes[offset..], 0);
    offset += 8;
    putLeInt(u64, bytes[offset..], 0);
    offset += 8;
    putLeInt(i64, bytes[offset..], 0);
    offset += 8;
    putLeInt(u16, bytes[offset..], @intCast(limits.name_bytes + 1));
    offset += 2;
    @memset(bytes[offset..][0 .. limits.name_bytes + 1], 'a');
    offset += limits.name_bytes + 1;

    try testing.expectError(error.InvalidEncoding, Snapshot.decode(allocator, bytes[0..offset]));
}

test "decode rejects overwrite counts above the limit" {
    const allocator = testing.allocator;
    var bytes: [28 + 8 + 8 + 2 + 2 + 2]u8 = undefined;
    writeHeader(bytes[0..28], 0, 1);
    var offset: usize = 28;
    putLeInt(u64, bytes[offset..], 4);
    offset += 8;
    putLeInt(u64, bytes[offset..], 1);
    offset += 8;
    putLeInt(u16, bytes[offset..], 0);
    offset += 2;
    putLeInt(u16, bytes[offset..], 0xFFFF); // no channel name
    offset += 2;
    putLeInt(u16, bytes[offset..], @intCast(limits.overwrites + 1));
    offset += 2;

    try testing.expectError(error.TooManyItems, Snapshot.decode(allocator, bytes[0..offset]));
}

test "decode rejects tag counts above the limit" {
    const allocator = testing.allocator;
    var bytes: [28 + 8 + 8 + 2 + 2 + 2 + 2]u8 = undefined;
    writeHeader(bytes[0..28], 0, 1);
    var offset: usize = 28;
    putLeInt(u64, bytes[offset..], 4);
    offset += 8;
    putLeInt(u64, bytes[offset..], 1);
    offset += 8;
    putLeInt(u16, bytes[offset..], 0);
    offset += 2;
    putLeInt(u16, bytes[offset..], 0xFFFF); // no channel name
    offset += 2;
    putLeInt(u16, bytes[offset..], 0); // no overwrites
    offset += 2;
    putLeInt(u16, bytes[offset..], @intCast(limits.tags + 1));
    offset += 2;

    try testing.expectError(error.TooManyItems, Snapshot.decode(allocator, bytes[0..offset]));
}

test "decode rejects every truncated prefix and large trailing data" {
    const allocator = testing.allocator;
    const roles = try sampleRoles(allocator);
    defer {
        for (roles) |*role| role.deinit(allocator);
        allocator.free(roles);
    }
    const channels = try sampleChannels(allocator);
    defer {
        for (channels) |*channel| channel.deinit(allocator);
        allocator.free(channels);
    }

    var snapshot = try Snapshot.build(allocator, 1, 1000, false, roles, channels);
    defer snapshot.deinit(allocator);

    var buffer: [4096]u8 = undefined;
    const bytes = try snapshot.encode(&buffer);

    var length: usize = 0;
    while (length < bytes.len) : (length += 1) {
        try testing.expectError(error.InvalidEncoding, Snapshot.decode(allocator, bytes[0..length]));
    }

    var trailing: [8192]u8 = undefined;
    @memcpy(trailing[0..bytes.len], bytes);
    const extra: usize = 512;
    std.debug.assert(bytes.len + extra <= trailing.len);
    @memset(trailing[bytes.len..][0..extra], 0xA5);
    try testing.expectError(error.InvalidEncoding, Snapshot.decode(allocator, trailing[0 .. bytes.len + extra]));
}
test "destructive removals require explicit authorization" {
    const allocator = testing.allocator;
    const snapshot_roles = try allocator.alloc(managers.Role, 1);
    snapshot_roles[0] = .{
        .id = try protocol.Snowflake.parse("3"),
        .guild_id = try protocol.Snowflake.parse("1"),
        .name = try allocator.dupe(u8, "keep"),
    };
    defer {
        for (snapshot_roles) |*role| role.deinit(allocator);
        allocator.free(snapshot_roles);
    }
    var snapshot = try Snapshot.build(allocator, 1, 0, false, snapshot_roles, &.{});
    defer snapshot.deinit(allocator);

    var current = [_]managers.Role{
        .{ .id = try protocol.Snowflake.parse("3"), .guild_id = try protocol.Snowflake.parse("1"), .name = try allocator.dupe(u8, "keep") },
        .{ .id = try protocol.Snowflake.parse("4"), .guild_id = try protocol.Snowflake.parse("1"), .name = try allocator.dupe(u8, "extra") },
    };
    defer for (&current) |*role| role.deinit(allocator);

    var out: [2]Removal = undefined;
    try testing.expectError(
        error.DestructiveNotAuthorized,
        planRoleRemovals(snapshot, &current, &out, false),
    );
    const count = try planRoleRemovals(snapshot, &current, &out, true);
    try testing.expectEqual(@as(usize, 1), count);
    try testing.expectEqual(@as(usize, 1), out[0].current_index);
    try testing.expectEqualStrings("extra", out[0].name.?);

    var channel_out: [1]Removal = undefined;
    try testing.expectError(
        error.DestructiveNotAuthorized,
        planChannelRemovals(snapshot, &.{}, &channel_out, false),
    );
}
