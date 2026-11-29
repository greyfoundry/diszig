//! Focused command dispatch.
//!
//! A caller-supplied backing slice bounds the registry. There is no plugin
//! discovery, dynamic loading, hidden persistence or all-in-one bot framework.
//! Handlers receive the parsed interaction and a small invocation view; the
//! caller owns contexts and allocators.

const std = @import("std");
const protocol = @import("protocol");

pub const Error = error{
    TooManyCommands,
    DuplicateCommand,
    EmptyCommand,
    NameTooLong,
    UnknownCommand,
    NotACommand,
    MissingData,
    InvalidData,
};

pub const Interaction = protocol.events.interactions.Interaction;

pub const Entry = struct {
    name: []const u8 = "",
    handler: Handler = undefined,
    used: bool = false,
};

pub const Handler = *const fn (
    context: *anyopaque,
    interaction: *const Interaction,
    invocation: Invocation,
) anyerror!void;

pub const Invocation = struct {
    name: []const u8,
};

/// Fixed-capacity registry. `init` rejects an empty backing slice because a
/// dispatcher that can never register is a configuration error.
pub const Registry = struct {
    entries: []Entry,
    count: usize = 0,

    pub fn init(backing: []Entry) Error!Registry {
        if (backing.len == 0) return error.TooManyCommands;
        for (backing) |*entry| entry.* = .{};
        return .{ .entries = backing };
    }

    pub fn register(self: *Registry, name: []const u8, handler: Handler) Error!void {
        if (name.len == 0) return error.EmptyCommand;
        if (name.len > 32) return error.NameTooLong;
        for (self.entries) |entry| {
            if (entry.used and std.mem.eql(u8, entry.name, name)) return error.DuplicateCommand;
        }
        for (self.entries) |*entry| {
            if (!entry.used) {
                entry.* = .{ .name = name, .handler = handler, .used = true };
                self.count += 1;
                return;
            }
        }
        return error.TooManyCommands;
    }

    pub fn registered(self: *const Registry) usize {
        return self.count;
    }

    pub fn find(self: *const Registry, name: []const u8) ?Handler {
        for (self.entries) |entry| {
            if (entry.used and std.mem.eql(u8, entry.name, name)) return entry.handler;
        }
        return null;
    }

    /// Dispatches an application command. Unknown names are an explicit error so
    /// the application can answer with its own message; there is no silent
    /// fallback.
    pub fn dispatch(self: *Registry, context: *anyopaque, interaction: *const Interaction) !void {
        const name = try commandName(interaction);
        const handler = self.find(name) orelse return error.UnknownCommand;
        try handler(context, interaction, .{ .name = name });
    }
};

fn commandName(interaction: *const Interaction) Error![]const u8 {
    const kind = interaction.type.known() orelse return error.InvalidData;
    if (kind != .application_command) return error.NotACommand;
    const data = interaction.data orelse return error.MissingData;
    const object = switch (data) {
        .object => |value| value,
        else => return error.InvalidData,
    };
    const name_value = object.get("name") orelse return error.MissingData;
    return switch (name_value) {
        .string => |value| if (value.len == 0) error.EmptyCommand else value,
        else => error.InvalidData,
    };
}

const TestState = struct {
    calls: usize = 0,
    last_name: []const u8 = "",
};

fn testHandler(context: *anyopaque, interaction: *const Interaction, invocation: Invocation) anyerror!void {
    _ = interaction;
    const state: *TestState = @ptrCast(@alignCast(context));
    state.calls += 1;
    state.last_name = invocation.name;
}

test "registry dispatches known commands and rejects duplicates" {
    var backing: [2]Entry = undefined;
    var registry = try Registry.init(&backing);
    try registry.register("ping", testHandler);
    try std.testing.expectError(error.DuplicateCommand, registry.register("ping", testHandler));

    var parsed = try std.json.parseFromSlice(
        Interaction,
        std.testing.allocator,
        \\{"id":"1","application_id":"2","type":2,"token":"t","version":1,"data":{"name":"ping"}}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer parsed.deinit();

    var state = TestState{};
    try registry.dispatch(&state, &parsed.value);
    try std.testing.expectEqual(@as(usize, 1), state.calls);
    try std.testing.expectEqualStrings("ping", state.last_name);
}

test "unknown and non-command interactions fail explicitly" {
    var backing: [1]Entry = undefined;
    var registry = try Registry.init(&backing);
    try registry.register("ping", testHandler);

    var unknown = try std.json.parseFromSlice(
        Interaction,
        std.testing.allocator,
        \\{"id":"1","application_id":"2","type":2,"token":"t","version":1,"data":{"name":"nope"}}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer unknown.deinit();
    var state = TestState{};
    try std.testing.expectError(error.UnknownCommand, registry.dispatch(&state, &unknown.value));

    var component = try std.json.parseFromSlice(
        Interaction,
        std.testing.allocator,
        \\{"id":"1","application_id":"2","type":3,"token":"t","version":1,"data":{"custom_id":"x"}}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer component.deinit();
    try std.testing.expectError(error.NotACommand, registry.dispatch(&state, &component.value));
}

test "storage bound and empty backing are explicit" {
    try std.testing.expectError(error.TooManyCommands, Registry.init(&.{}));
    var backing: [1]Entry = undefined;
    var registry = try Registry.init(&backing);
    try registry.register("one", testHandler);
    try std.testing.expectError(error.TooManyCommands, registry.register("two", testHandler));
}
