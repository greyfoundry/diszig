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
    kind: Kind = .command,
    subcommand_group: ?[]const u8 = null,
    subcommand: ?[]const u8 = null,
    /// Focused option name for autocomplete interactions.
    focused: ?[]const u8 = null,
};

pub const Kind = enum { command, autocomplete };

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

    /// Dispatches an application command or autocomplete interaction. Unknown
    /// names are an explicit error so the application can answer with its own
    /// message; there is no silent fallback. The invocation carries the
    /// subcommand group/command names and the focused autocomplete option.
    pub fn dispatch(self: *Registry, context: *anyopaque, interaction: *const Interaction) !void {
        const invocation = try parseInvocation(interaction);
        const handler = self.find(invocation.name) orelse return error.UnknownCommand;
        try handler(context, interaction, invocation);
    }
};

fn optionName(value: *const std.json.Value) ?[]const u8 {
    const object = switch (value.*) {
        .object => |map| map,
        else => return null,
    };
    const name = object.get("name") orelse return null;
    return switch (name) {
        .string => |text| text,
        else => null,
    };
}

fn optionsArray(value: *const std.json.Value) []const std.json.Value {
    const object = switch (value.*) {
        .object => |map| map,
        else => return &.{},
    };
    const options = object.get("options") orelse return &.{};
    return switch (options) {
        .array => |array| array.items,
        else => &.{},
    };
}

fn optionKind(value: *const std.json.Value) ?u8 {
    const object = switch (value.*) {
        .object => |map| map,
        else => return null,
    };
    const raw = object.get("type") orelse return null;
    return switch (raw) {
        .integer => |number| if (number >= 0 and number <= 255) @intCast(number) else null,
        else => null,
    };
}

fn findKind(options: []const std.json.Value, kind: u8) ?*const std.json.Value {
    for (options) |*option| {
        if (optionKind(option)) |value| {
            if (value == kind) return option;
        }
    }
    return null;
}

fn activeOptions(data: *const std.json.Value, group: *?[]const u8, command: *?[]const u8) []const std.json.Value {
    var current = optionsArray(data);
    if (findKind(current, 2)) |group_option| {
        group.* = optionName(group_option);
        current = optionsArray(group_option);
    }
    if (findKind(current, 1)) |command_option| {
        command.* = optionName(command_option);
        current = optionsArray(command_option);
    }
    return current;
}

fn focusedName(options: []const std.json.Value) ?[]const u8 {
    for (options) |*option| {
        const object = switch (option.*) {
            .object => |map| map,
            else => continue,
        };
        if (object.get("focused")) |focused| {
            switch (focused) {
                .bool => |flag| if (flag) return optionName(option),
                else => {},
            }
        }
    }
    return null;
}

fn parseInvocation(interaction: *const Interaction) Error!Invocation {
    const interaction_kind = interaction.type.known() orelse return error.InvalidData;
    const kind: Kind = switch (interaction_kind) {
        .application_command => .command,
        .application_command_autocomplete => .autocomplete,
        else => return error.NotACommand,
    };
    const data = interaction.data orelse return error.MissingData;
    const object = switch (data) {
        .object => |value| value,
        else => return error.InvalidData,
    };
    const name_value = object.get("name") orelse return error.MissingData;
    const name = switch (name_value) {
        .string => |value| if (value.len == 0) return error.EmptyCommand else value,
        else => return error.InvalidData,
    };

    var invocation = Invocation{ .name = name, .kind = kind };
    const active = activeOptions(&data, &invocation.subcommand_group, &invocation.subcommand);
    if (kind == .autocomplete) {
        invocation.focused = focusedName(active) orelse return error.MissingData;
    }
    return invocation;
}

const TestState = struct {
    calls: usize = 0,
    last_name: []const u8 = "",
    kind: Kind = .command,
    group: ?[]const u8 = null,
    subcommand: ?[]const u8 = null,
    focused: ?[]const u8 = null,
};

fn testHandler(context: *anyopaque, interaction: *const Interaction, invocation: Invocation) anyerror!void {
    _ = interaction;
    const state: *TestState = @ptrCast(@alignCast(context));
    state.calls += 1;
    state.last_name = invocation.name;
    state.kind = invocation.kind;
    state.group = invocation.subcommand_group;
    state.subcommand = invocation.subcommand;
    state.focused = invocation.focused;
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

test "subcommand groups and autocomplete expose typed invocation fields" {
    var backing: [1]Entry = undefined;
    var registry = try Registry.init(&backing);
    try registry.register("admin", testHandler);

    var command = try std.json.parseFromSlice(
        Interaction,
        std.testing.allocator,
        \\{"id":"1","application_id":"2","type":2,"token":"t","version":1,"data":{"name":"admin","options":[{"name":"group","type":2,"options":[{"name":"ban","type":1,"options":[{"name":"user","type":6,"value":"5"}]}]}]}}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer command.deinit();
    var state = TestState{};
    try registry.dispatch(&state, &command.value);
    try std.testing.expectEqual(Kind.command, state.kind);
    try std.testing.expectEqualStrings("group", state.group.?);
    try std.testing.expectEqualStrings("ban", state.subcommand.?);
    try std.testing.expect(state.focused == null);

    var autocomplete = try std.json.parseFromSlice(
        Interaction,
        std.testing.allocator,
        \\{"id":"1","application_id":"2","type":4,"token":"t","version":1,"data":{"name":"admin","options":[{"name":"group","type":2,"options":[{"name":"ban","type":1,"options":[{"name":"user","type":3,"value":"par","focused":true}]}]}]}}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer autocomplete.deinit();
    var auto_state = TestState{};
    try registry.dispatch(&auto_state, &autocomplete.value);
    try std.testing.expectEqual(Kind.autocomplete, auto_state.kind);
    try std.testing.expectEqualStrings("group", auto_state.group.?);
    try std.testing.expectEqualStrings("ban", auto_state.subcommand.?);
    try std.testing.expectEqualStrings("user", auto_state.focused.?);
}

test "autocomplete without a focused option is rejected" {
    var backing: [1]Entry = undefined;
    var registry = try Registry.init(&backing);
    try registry.register("admin", testHandler);

    var autocomplete = try std.json.parseFromSlice(
        Interaction,
        std.testing.allocator,
        \\{"id":"1","application_id":"2","type":4,"token":"t","version":1,"data":{"name":"admin","options":[{"name":"user","type":3,"value":"par"}]}}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer autocomplete.deinit();
    var state = TestState{};
    try std.testing.expectError(error.MissingData, registry.dispatch(&state, &autocomplete.value));
}
