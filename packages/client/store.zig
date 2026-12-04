//! Backend-agnostic compare-and-swap storage contract.
//!
//! Callers supply the backend (database, KV store, file) and keep one shared
//! instance across workers. Records carry a monotonically increasing revision;
//! `compareAndSwap` succeeds only when the expected revision matches, so two
//! workers cannot both apply a lifecycle transition. A null expectation means
//! create-only.
//!
//! The bundled `MemoryStore` is bounded and single-process. It is a test and
//! single-worker convenience, not distributed locking: a file or memory backend
//! never provides cross-process transactions on its own.
//!
//! `FileStore` is the durable single-worker variant: an append-only journal on
//! a caller-provided path, replayed on open. It gives the same CAS contract as
//! `MemoryStore` across restarts, but it holds no advisory lock and must not be
//! opened by two workers at once. See its documentation for the framing,
//! fsync policy and crash behaviour.

const std = @import("std");

pub const Revision = u64;

pub const Error = error{
    Conflict,
    NotFound,
    OutOfSpace,
    KeyTooLong,
    ValueTooLarge,
    CorruptRecord,
    JournalTooLarge,
};

pub const Record = struct {
    revision: Revision,
    value: []u8,

    pub fn deinit(self: *Record, allocator: std.mem.Allocator) void {
        allocator.free(self.value);
        self.* = undefined;
    }
};

/// Loads a record by key. Returns null when the key is absent. The backend
/// returns an owned value the caller frees with `Record.deinit`.
pub const LoadFn = *const fn (
    context: *anyopaque,
    allocator: std.mem.Allocator,
    key: []const u8,
) anyerror!?Record;

/// Writes a value when the stored revision equals `expected` (null means the
/// key must be absent). Returns the new revision.
pub const CompareAndSwapFn = *const fn (
    context: *anyopaque,
    key: []const u8,
    expected: ?Revision,
    value: []const u8,
) anyerror!Revision;

pub const EraseFn = *const fn (
    context: *anyopaque,
    key: []const u8,
    expected: ?Revision,
) anyerror!void;

pub const Backend = struct {
    context: *anyopaque,
    loadFn: LoadFn,
    compareAndSwapFn: CompareAndSwapFn,
    eraseFn: EraseFn,

    pub fn load(self: Backend, allocator: std.mem.Allocator, key: []const u8) !?Record {
        return self.loadFn(self.context, allocator, key);
    }

    pub fn compareAndSwap(self: Backend, key: []const u8, expected: ?Revision, value: []const u8) !Revision {
        return self.compareAndSwapFn(self.context, key, expected, value);
    }

    pub fn erase(self: Backend, key: []const u8, expected: ?Revision) !void {
        return self.eraseFn(self.context, key, expected);
    }
};

const Slot = struct {
    used: bool = false,
    key: []u8 = &.{},
    value: []u8 = &.{},
    revision: Revision = 0,
};

/// Bounded in-memory backend. Usable only from one process; the contract does
/// not make it safe for multiple workers.
pub const MemoryStore = struct {
    allocator: std.mem.Allocator,
    slots: []Slot,
    max_key_bytes: usize,
    max_value_bytes: usize,

    pub fn init(
        allocator: std.mem.Allocator,
        capacity: usize,
        max_key_bytes: usize,
        max_value_bytes: usize,
    ) !MemoryStore {
        if (capacity == 0 or max_key_bytes == 0 or max_value_bytes == 0) return error.OutOfSpace;
        const slots = try allocator.alloc(Slot, capacity);
        for (slots) |*slot| slot.* = .{};
        return .{
            .allocator = allocator,
            .slots = slots,
            .max_key_bytes = max_key_bytes,
            .max_value_bytes = max_value_bytes,
        };
    }

    pub fn deinit(self: *MemoryStore) void {
        for (self.slots) |*slot| {
            if (!slot.used) continue;
            self.allocator.free(slot.key);
            self.allocator.free(slot.value);
            slot.* = .{};
        }
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn backend(self: *MemoryStore) Backend {
        return .{
            .context = self,
            .loadFn = loadImpl,
            .compareAndSwapFn = casImpl,
            .eraseFn = eraseImpl,
        };
    }

    fn find(self: *MemoryStore, key: []const u8) ?usize {
        for (self.slots, 0..) |slot, index| {
            if (slot.used and std.mem.eql(u8, slot.key, key)) return index;
        }
        return null;
    }

    fn freeIndex(self: *MemoryStore) ?usize {
        for (self.slots, 0..) |slot, index| {
            if (!slot.used) return index;
        }
        return null;
    }

    fn loadImpl(context: *anyopaque, allocator: std.mem.Allocator, key: []const u8) !?Record {
        const self: *MemoryStore = @ptrCast(@alignCast(context));
        const index = self.find(key) orelse return null;
        const slot = &self.slots[index];
        return .{
            .revision = slot.revision,
            .value = try allocator.dupe(u8, slot.value),
        };
    }

    fn casImpl(context: *anyopaque, key: []const u8, expected: ?Revision, value: []const u8) !Revision {
        const self: *MemoryStore = @ptrCast(@alignCast(context));
        if (key.len > self.max_key_bytes) return error.KeyTooLong;
        if (value.len > self.max_value_bytes) return error.ValueTooLarge;

        if (self.find(key)) |index| {
            const slot = &self.slots[index];
            if (expected == null or expected.? != slot.revision) return error.Conflict;
            const copy = try self.allocator.dupe(u8, value);
            self.allocator.free(slot.value);
            slot.value = copy;
            slot.revision +%= 1;
            if (slot.revision == 0) slot.revision = 1;
            return slot.revision;
        }

        if (expected != null) return error.NotFound;
        const index = self.freeIndex() orelse return error.OutOfSpace;
        const key_copy = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(key_copy);
        const value_copy = try self.allocator.dupe(u8, value);
        self.slots[index] = .{
            .used = true,
            .key = key_copy,
            .value = value_copy,
            .revision = 1,
        };
        return 1;
    }

    fn eraseImpl(context: *anyopaque, key: []const u8, expected: ?Revision) !void {
        const self: *MemoryStore = @ptrCast(@alignCast(context));
        const index = self.find(key) orelse return error.NotFound;
        const slot = &self.slots[index];
        if (expected) |revision| {
            if (revision != slot.revision) return error.Conflict;
        }
        self.allocator.free(slot.key);
        self.allocator.free(slot.value);
        slot.* = .{};
    }
};

/// Durability policy for `FileStore` appends.
pub const FsyncPolicy = enum {
    /// Rely on the OS to flush on close. Faster; a power loss may lose the
    /// newest records and leave a torn tail (repaired on the next open).
    never,
    /// `fsync` after every record. A returned revision is then durable before
    /// `compareAndSwap` returns.
    always,
};

/// Append-only journal backend for a single worker.
///
/// Each record is framed as
/// `"DSZJ" | kind u8 | 0 u8 | key_len u32 | value_len u32 | revision u64 |
/// key | value | crc32 u32`, all little-endian. `crc32` covers the header from
/// `kind` through the value, so a torn or bit-flipped record is detectable.
/// Replay applies records in file order; `put` replaces a key, `erase` removes
/// it. Opening truncates an incomplete tail at the last intact record; a bad
/// CRC or framing error before the tail is `error.CorruptRecord` rather than a
/// guess. The journal is never compacted here: it grows by one record per
/// committed write, bounded per open by `Options.max_journal_bytes`.
///
/// This is not a distributed lock. There is no file lock, no cross-process
/// CAS and no exactly-once guarantee: two processes (or two open handles) can
/// both think they own the file and interleave writes. Use one worker per
/// path, and keep the `MemoryStore` contract that a `compareAndSwap` serializes
/// only concurrent callers of this instance.
///
/// Ownership: the store owns its entries and the open file handle; `deinit`
/// frees and closes both. The caller owns `path` only for the duration of
/// `init`. Values returned by `load` are copies owned by the caller.
pub const FileStore = struct {
    pub const Options = struct {
        /// Directory used for `init`'s path. Defaults to the process cwd. Not
        /// retained.
        dir: ?std.Io.Dir = null,
        /// Maximum live keys. Replacing an existing key needs no free slot.
        capacity: usize = 256,
        max_key_bytes: usize = 128,
        max_value_bytes: usize = 4096,
        /// Refuse to replay a journal larger than this; a bound, not a target.
        max_journal_bytes: usize = 1 << 20,
        fsync: FsyncPolicy = .always,
    };

    const magic = "DSZJ";
    const header_len = 22; // magic(4) kind(1) reserved(1) lens(8) revision(8)
    const crc_len = 4;
    const kind_put: u8 = 1;
    const kind_erase: u8 = 2;

    const Entry = struct {
        key: []u8,
        value: []u8,
        revision: Revision,
    };

    allocator: std.mem.Allocator,
    io: std.Io,
    file: std.Io.File,
    entries: []Entry,
    entry_count: usize = 0,
    max_key_bytes: usize,
    max_value_bytes: usize,
    max_journal_bytes: usize,
    fsync: FsyncPolicy,
    end_offset: u64 = 0,
    closed: bool = false,

    /// Opens (creating if absent) and replays the journal at `path`. Fails with
    /// `error.CorruptRecord` or `error.JournalTooLarge` instead of starting
    /// from a partial view; a torn final record is truncated and ignored.
    pub fn init(
        allocator: std.mem.Allocator,
        io: std.Io,
        path: []const u8,
        options: Options,
    ) !FileStore {
        if (options.capacity == 0 or options.max_key_bytes == 0 or
            options.max_value_bytes == 0 or options.max_journal_bytes == 0)
        {
            return error.OutOfSpace;
        }
        const dir = options.dir orelse std.Io.Dir.cwd();
        const file = try dir.createFile(io, path, .{ .read = true, .truncate = false });
        errdefer file.close(io);

        var store = FileStore{
            .allocator = allocator,
            .io = io,
            .file = file,
            .entries = try allocator.alloc(Entry, options.capacity),
            .max_key_bytes = options.max_key_bytes,
            .max_value_bytes = options.max_value_bytes,
            .max_journal_bytes = options.max_journal_bytes,
            .fsync = options.fsync,
        };
        errdefer allocator.free(store.entries);
        try store.replay();
        return store;
    }

    /// Closes the file and frees every owned key and value. Does not fsync:
    /// `.always` already synced each record, and `.never` accepts the loss.
    pub fn deinit(self: *FileStore) void {
        self.clearEntries();
        self.allocator.free(self.entries);
        if (!self.closed) {
            self.closed = true;
            self.file.close(self.io);
        }
        self.* = undefined;
    }

    pub fn backend(self: *FileStore) Backend {
        return .{
            .context = self,
            .loadFn = loadImpl,
            .compareAndSwapFn = casImpl,
            .eraseFn = eraseImpl,
        };
    }

    fn clearEntries(self: *FileStore) void {
        for (self.entries[0..self.entry_count]) |*entry| {
            self.allocator.free(entry.key);
            self.allocator.free(entry.value);
        }
        self.entry_count = 0;
    }

    fn find(self: *FileStore, key: []const u8) ?usize {
        for (self.entries[0..self.entry_count], 0..) |entry, index| {
            if (std.mem.eql(u8, entry.key, key)) return index;
        }
        return null;
    }

    fn replay(self: *FileStore) !void {
        errdefer self.clearEntries();
        const length = try self.file.length(self.io);
        if (length > @as(u64, self.max_journal_bytes)) return error.JournalTooLarge;
        self.end_offset = 0;
        if (length == 0) return;

        const bytes = try self.allocator.alloc(u8, @intCast(length));
        defer self.allocator.free(bytes);
        if (try self.file.readPositionalAll(self.io, bytes, 0) != bytes.len) {
            return error.CorruptRecord;
        }

        var offset: usize = 0;
        while (offset < bytes.len) {
            const remaining = bytes.len - offset;
            const record = bytes[offset..];
            if (remaining < header_len + crc_len) {
                return self.truncateAt(offset);
            }
            if (!std.mem.eql(u8, record[0..4], magic)) return error.CorruptRecord;
            const kind = record[4];
            const key_len = std.mem.readInt(u32, record[6..10], .little);
            const value_len = std.mem.readInt(u32, record[10..14], .little);
            if (kind != kind_put and kind != kind_erase) return error.CorruptRecord;
            if (@as(usize, key_len) > self.max_key_bytes) return error.CorruptRecord;
            if (@as(usize, value_len) > self.max_value_bytes) return error.CorruptRecord;
            if (kind == kind_erase and value_len != 0) return error.CorruptRecord;

            const body_len = header_len + @as(usize, key_len) + @as(usize, value_len);
            const total = body_len + crc_len;
            if (remaining < total) return self.truncateAt(offset);

            var crc = std.hash.Crc32.init();
            crc.update(record[4..body_len]);
            const stored = std.mem.readInt(u32, record[body_len..][0..4], .little);
            if (crc.final() != stored) {
                // A bad checksum on the final record is a torn append; a bad
                // checksum followed by more data is corruption.
                if (offset + total == bytes.len) return self.truncateAt(offset);
                return error.CorruptRecord;
            }

            const key = record[header_len..body_len][0..@as(usize, key_len)];
            const value = record[header_len + @as(usize, key_len) .. body_len];
            const revision = std.mem.readInt(u64, record[14..22], .little);
            try self.applyRecord(kind, key, value, revision);
            offset += total;
        }
        self.end_offset = @intCast(offset);
    }

    fn applyRecord(
        self: *FileStore,
        kind: u8,
        key: []const u8,
        value: []const u8,
        revision: Revision,
    ) !void {
        const index = self.find(key);
        if (kind == kind_erase) {
            if (index) |slot| {
                self.allocator.free(self.entries[slot].key);
                self.allocator.free(self.entries[slot].value);
                self.entries[slot] = self.entries[self.entry_count - 1];
                self.entry_count -= 1;
            }
            return;
        }

        const value_copy = try self.allocator.dupe(u8, value);
        errdefer self.allocator.free(value_copy);
        if (index) |slot| {
            self.allocator.free(self.entries[slot].value);
            self.entries[slot].value = value_copy;
            self.entries[slot].revision = revision;
            return;
        }

        if (self.entry_count >= self.entries.len) return error.OutOfSpace;
        const key_copy = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(key_copy);
        self.entries[self.entry_count] = .{
            .key = key_copy,
            .value = value_copy,
            .revision = revision,
        };
        self.entry_count += 1;
    }

    /// Appends one record. On any I/O or fsync error the file is reset to the
    /// previous end so a later replay does not see a half-acknowledged write.
    fn appendRecord(
        self: *FileStore,
        kind: u8,
        key: []const u8,
        value: []const u8,
        revision: Revision,
    ) !void {
        var header: [header_len]u8 = undefined;
        @memcpy(header[0..4], magic);
        header[4] = kind;
        header[5] = 0;
        std.mem.writeInt(u32, header[6..10], @intCast(key.len), .little);
        std.mem.writeInt(u32, header[10..14], @intCast(value.len), .little);
        std.mem.writeInt(u64, header[14..22], revision, .little);

        var crc = std.hash.Crc32.init();
        crc.update(header[4..header_len]);
        crc.update(key);
        crc.update(value);
        var trailer: [crc_len]u8 = undefined;
        std.mem.writeInt(u32, &trailer, crc.final(), .little);

        const start = self.end_offset;
        errdefer self.file.setLength(self.io, start) catch {};

        const key_bytes: u64 = @intCast(key.len);
        const value_bytes: u64 = @intCast(value.len);
        const key_at = start + header_len;
        const value_at = key_at + key_bytes;
        const crc_at = value_at + value_bytes;
        try self.file.writePositionalAll(self.io, &header, start);
        if (key.len > 0) try self.file.writePositionalAll(self.io, key, key_at);
        if (value.len > 0) try self.file.writePositionalAll(self.io, value, value_at);
        try self.file.writePositionalAll(self.io, &trailer, crc_at);

        if (self.fsync == .always) try self.file.sync(self.io);
        self.end_offset = crc_at + crc_len;
    }

    fn truncateAt(self: *FileStore, length: usize) !void {
        const end: u64 = @intCast(length);
        try self.file.setLength(self.io, end);
        if (self.fsync == .always) try self.file.sync(self.io);
        self.end_offset = end;
    }

    fn loadImpl(context: *anyopaque, allocator: std.mem.Allocator, key: []const u8) !?Record {
        const self: *FileStore = @ptrCast(@alignCast(context));
        const index = self.find(key) orelse return null;
        return .{
            .revision = self.entries[index].revision,
            .value = try allocator.dupe(u8, self.entries[index].value),
        };
    }

    fn casImpl(context: *anyopaque, key: []const u8, expected: ?Revision, value: []const u8) !Revision {
        const self: *FileStore = @ptrCast(@alignCast(context));
        if (key.len > self.max_key_bytes) return error.KeyTooLong;
        if (value.len > self.max_value_bytes) return error.ValueTooLarge;

        const index = self.find(key);
        var revision: Revision = undefined;
        if (index) |slot| {
            if (expected == null or expected.? != self.entries[slot].revision) return error.Conflict;
            revision = self.entries[slot].revision +% 1;
            if (revision == 0) revision = 1;
        } else {
            if (expected != null) return error.NotFound;
            if (self.entry_count >= self.entries.len) return error.OutOfSpace;
            revision = 1;
        }

        const value_copy = try self.allocator.dupe(u8, value);
        errdefer self.allocator.free(value_copy);
        var key_copy: ?[]u8 = null;
        errdefer if (key_copy) |copy| self.allocator.free(copy);
        if (index == null) key_copy = try self.allocator.dupe(u8, key);

        try self.appendRecord(kind_put, key, value, revision);

        if (index) |slot| {
            self.allocator.free(self.entries[slot].value);
            self.entries[slot].value = value_copy;
            self.entries[slot].revision = revision;
        } else {
            self.entries[self.entry_count] = .{
                .key = key_copy.?,
                .value = value_copy,
                .revision = revision,
            };
            self.entry_count += 1;
        }
        return revision;
    }

    fn eraseImpl(context: *anyopaque, key: []const u8, expected: ?Revision) !void {
        const self: *FileStore = @ptrCast(@alignCast(context));
        const index = self.find(key) orelse return error.NotFound;
        const entry = &self.entries[index];
        if (expected) |revision| {
            if (revision != entry.revision) return error.Conflict;
        }
        try self.appendRecord(kind_erase, key, &.{}, entry.revision);
        self.allocator.free(entry.key);
        self.allocator.free(entry.value);
        self.entries[index] = self.entries[self.entry_count - 1];
        self.entry_count -= 1;
    }
};

const testing = std.testing;

test "create-only and revision-checked writes" {
    var store = try MemoryStore.init(testing.allocator, 4, 32, 64);
    defer store.deinit();
    const backend = store.backend();

    const first = try backend.compareAndSwap("giveaway:1", null, "v1");
    try testing.expectEqual(@as(Revision, 1), first);
    try testing.expectError(error.Conflict, backend.compareAndSwap("giveaway:1", null, "again"));

    const second = try backend.compareAndSwap("giveaway:1", first, "v2");
    try testing.expectEqual(@as(Revision, 2), second);
    try testing.expectError(error.Conflict, backend.compareAndSwap("giveaway:1", first, "stale"));

    var record = (try backend.load(testing.allocator, "giveaway:1")).?;
    defer record.deinit(testing.allocator);
    try testing.expectEqual(second, record.revision);
    try testing.expectEqualStrings("v2", record.value);

    try testing.expectError(error.Conflict, backend.erase("giveaway:1", first));
    try backend.erase("giveaway:1", second);
    try testing.expect((try backend.load(testing.allocator, "giveaway:1")) == null);
}

test "bounds are explicit and copies are owned" {
    var store = try MemoryStore.init(testing.allocator, 1, 8, 8);
    defer store.deinit();
    const backend = store.backend();

    try testing.expectError(error.KeyTooLong, backend.compareAndSwap("toolongkey", null, "v"));
    try testing.expectError(error.ValueTooLarge, backend.compareAndSwap("k", null, "toolongvalue"));
    _ = try backend.compareAndSwap("k", null, "v");
    try testing.expectError(error.OutOfSpace, backend.compareAndSwap("other", null, "v"));

    var record = (try backend.load(testing.allocator, "k")).?;
    defer record.deinit(testing.allocator);
    record.value[0] = 'x';
    var again = (try backend.load(testing.allocator, "k")).?;
    defer again.deinit(testing.allocator);
    try testing.expectEqualStrings("v", again.value);
}

fn openTestStore(
    tmp: *const testing.TmpDir,
    path: []const u8,
    options: FileStore.Options,
) !FileStore {
    var resolved = options;
    resolved.dir = tmp.dir;
    return FileStore.init(testing.allocator, testing.io, path, resolved);
}

fn appendRaw(tmp: *const testing.TmpDir, path: []const u8, bytes: []const u8) !void {
    const io = testing.io;
    const file = try tmp.dir.createFile(io, path, .{ .truncate = false });
    defer file.close(io);
    try file.writePositionalAll(io, bytes, try file.length(io));
}

fn patchByte(tmp: *const testing.TmpDir, path: []const u8, offset: u64, value: u8) !void {
    const io = testing.io;
    const file = try tmp.dir.createFile(io, path, .{ .truncate = false });
    defer file.close(io);
    try file.writePositionalAll(io, &.{value}, offset);
}

fn testFileLength(tmp: *const testing.TmpDir, path: []const u8) !u64 {
    const io = testing.io;
    const file = try tmp.dir.openFile(io, path, .{});
    defer file.close(io);
    return file.length(io);
}

test "file store persists create, replace and erase across reopen" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const last_revision: Revision = blk: {
        var store = try openTestStore(&tmp, "journal.bin", .{});
        defer store.deinit();
        const backend = store.backend();

        const first = try backend.compareAndSwap("giveaway:1", null, "v1");
        try testing.expectEqual(@as(Revision, 1), first);
        try testing.expectError(error.Conflict, backend.compareAndSwap("giveaway:1", null, "again"));
        const second = try backend.compareAndSwap("giveaway:1", first, "v2");
        try testing.expectEqual(@as(Revision, 2), second);
        try testing.expectError(error.Conflict, backend.compareAndSwap("giveaway:1", first, "stale"));
        try testing.expectError(error.NotFound, backend.compareAndSwap("missing", first, "v"));

        _ = try backend.compareAndSwap("other", null, "o1");
        try testing.expectError(error.Conflict, backend.erase("other", 5));
        try backend.erase("other", 1);
        try testing.expectError(error.NotFound, backend.erase("other", 1));
        try testing.expect((try backend.load(testing.allocator, "other")) == null);
        break :blk second;
    };

    var store = try openTestStore(&tmp, "journal.bin", .{});
    defer store.deinit();
    const backend = store.backend();

    var record = (try backend.load(testing.allocator, "giveaway:1")).?;
    defer record.deinit(testing.allocator);
    try testing.expectEqual(last_revision, record.revision);
    try testing.expectEqualStrings("v2", record.value);
    try testing.expect((try backend.load(testing.allocator, "other")) == null);

    const third = try backend.compareAndSwap("giveaway:1", record.revision, "v3");
    try testing.expectEqual(@as(Revision, 3), third);
}

test "file store truncates a torn tail and keeps intact records" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const healthy_length: u64 = blk: {
        var store = try openTestStore(&tmp, "journal.bin", .{});
        defer store.deinit();
        _ = try store.backend().compareAndSwap("k", null, "value-1");
        break :blk store.end_offset;
    };

    // Shorter than a full header: an interrupted append.
    try appendRaw(&tmp, "journal.bin", "DSZJ\x01\x00torn");
    var store = try openTestStore(&tmp, "journal.bin", .{});
    try testing.expectEqual(healthy_length, try testFileLength(&tmp, "journal.bin"));
    var record = (try store.backend().load(testing.allocator, "k")).?;
    defer record.deinit(testing.allocator);
    try testing.expectEqualStrings("value-1", record.value);
    _ = try store.backend().compareAndSwap("k2", null, "value-2");
    store.deinit();

    // A complete header that promises more bytes than the file holds.
    var truncated_header: [FileStore.header_len]u8 = undefined;
    @memcpy(truncated_header[0..4], FileStore.magic);
    truncated_header[4] = FileStore.kind_put;
    truncated_header[5] = 0;
    std.mem.writeInt(u32, truncated_header[6..10], 100, .little);
    std.mem.writeInt(u32, truncated_header[10..14], 0, .little);
    std.mem.writeInt(u64, truncated_header[14..22], 3, .little);
    try appendRaw(&tmp, "journal.bin", &truncated_header);

    var repaired = try openTestStore(&tmp, "journal.bin", .{});
    defer repaired.deinit();
    var second = (try repaired.backend().load(testing.allocator, "k2")).?;
    defer second.deinit(testing.allocator);
    try testing.expectEqualStrings("value-2", second.value);
}

test "file store rejects a corrupt record instead of guessing" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    {
        var store = try openTestStore(&tmp, "journal.bin", .{});
        defer store.deinit();
        _ = try store.backend().compareAndSwap("alpha", null, "first");
        _ = try store.backend().compareAndSwap("beta", null, "second");
    }

    // Flip a byte in the first record's value; a later record follows, so this
    // is corruption rather than a torn final write.
    try patchByte(&tmp, "journal.bin", FileStore.header_len + "alpha".len, 'X');
    try testing.expectError(
        error.CorruptRecord,
        openTestStore(&tmp, "journal.bin", .{}),
    );

    // A bad checksum on the final record is a torn append: drop it, keep the
    // earlier record.
    {
        var store = try openTestStore(&tmp, "tail.bin", .{});
        defer store.deinit();
        _ = try store.backend().compareAndSwap("keep", null, "v");
    }
    const tail_length = try testFileLength(&tmp, "tail.bin");
    try patchByte(&tmp, "tail.bin", tail_length - 1, 0xFF);
    var store = try openTestStore(&tmp, "tail.bin", .{});
    defer store.deinit();
    try testing.expect((try store.backend().load(testing.allocator, "keep")) == null);
    try testing.expectEqual(@as(u64, 0), store.end_offset);
    try testing.expectEqual(@as(u64, 0), try testFileLength(&tmp, "tail.bin"));
}

test "file store enforces bounds and refuses an oversized journal" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    {
        var store = try openTestStore(&tmp, "bounds.bin", .{
            .capacity = 1,
            .max_key_bytes = 8,
            .max_value_bytes = 8,
            .fsync = .never,
        });
        defer store.deinit();
        const backend = store.backend();

        try testing.expectError(error.KeyTooLong, backend.compareAndSwap("toolongkey", null, "v"));
        try testing.expectError(error.ValueTooLarge, backend.compareAndSwap("k", null, "toolongvalue"));
        _ = try backend.compareAndSwap("k", null, "v");
        try testing.expectError(error.OutOfSpace, backend.compareAndSwap("other", null, "v"));
        _ = try backend.compareAndSwap("k", 1, "w");
    }

    {
        var store = try openTestStore(&tmp, "large.bin", .{});
        defer store.deinit();
        const backend = store.backend();
        _ = try backend.compareAndSwap("k", null, "v");
        _ = try backend.compareAndSwap("k", 1, "w");
    }
    try testing.expectError(
        error.JournalTooLarge,
        openTestStore(&tmp, "large.bin", .{ .max_journal_bytes = 32 }),
    );
    try testing.expectError(
        error.OutOfSpace,
        openTestStore(&tmp, "rejected.bin", .{ .capacity = 0 }),
    );
}
