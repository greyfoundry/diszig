//! Typed, zero-allocation views over an interaction `data` object.
//!
//! The Gateway model keeps `data` as raw JSON because option and resolved
//! shapes depend on the command. This module gives callers small accessors
//! with documented semantics instead of making them repeat JSON walks:
//! subcommand chains, typed option values, the focused autocomplete option and
//! resolved user/member/role/channel maps.
//!
//! Nothing here allocates or copies. Returned slices borrow the parsed JSON and
//! are valid for as long as the caller keeps that parse alive.

const std = @import("std");
const protocol = @import("protocol");

const Value = std.json.Value;

/// Documented application command option types.
pub const ArgumentType = enum(u8) {
    sub_command = 1,
    sub_command_group = 2,
    string = 3,
    integer = 4,
    boolean = 5,
    user = 6,
    channel = 7,
    role = 8,
    mentionable = 9,
    number = 10,
    attachment = 11,
};

pub const Error = error{
    NotAnObject,
};

fn optionsOf(value: *const Value) []const Value {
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
fn optionKind(value: *const Value) ?ArgumentType {
    const object = switch (value.*) {
        .object => |map| map,
        else => return null,
    };
    const raw = object.get("type") orelse return null;
    return switch (raw) {
        .integer => |number| std.enums.fromInt(ArgumentType, number),
        else => null,
    };
}

/// A view over one interaction `data` object and its active option scope.
pub const Arguments = struct {
    data: *const Value,

    pub fn init(data: *const Value) Arguments {
        return .{ .data = data };
    }

    /// Top-level options exactly as received.
    pub fn rootOptions(self: Arguments) []const Value {
        return optionsOf(self.data);
    }

    /// Finds a top-level option by name.
    pub fn rootOption(self: Arguments, name: []const u8) ?*const Value {
        return findOption(self.rootOptions(), name);
    }

    /// First subcommand-group name (`type = 2`), if any.
    pub fn subcommandGroup(self: Arguments) ?[]const u8 {
        return nameOfKind(self.rootOptions(), .sub_command_group);
    }

    /// First subcommand name at the active level: inside the subcommand group
    /// when one is present, otherwise at the top level.
    pub fn subcommand(self: Arguments) ?[]const u8 {
        if (findKind(self.rootOptions(), .sub_command_group)) |group| {
            return nameOfKind(optionsOf(group), .sub_command);
        }
        return nameOfKind(self.rootOptions(), .sub_command);
    }

    /// Options after descending `group -> subcommand -> ...`. Callers that
    /// need the names use `subcommandGroup`/`subcommand`.
    pub fn options(self: Arguments) []const Value {
        var current = self.rootOptions();
        while (true) {
            const group = findKind(current, .sub_command_group);
            if (group) |option| {
                current = optionsOf(option);
                continue;
            }
            const command = findKind(current, .sub_command);
            if (command) |option| {
                current = optionsOf(option);
                continue;
            }
            return current;
        }
    }

    /// Looks up an option in the active scope.
    pub fn get(self: Arguments, name: []const u8) ?*const Value {
        return findOption(self.options(), name);
    }

    pub fn string(self: Arguments, name: []const u8) ?[]const u8 {
        const value = self.get(name) orelse return null;
        const object = switch (value.*) {
            .object => |map| map,
            else => return null,
        };
        const raw = object.get("value") orelse return null;
        return switch (raw) {
            .string => |text| text,
            else => null,
        };
    }

    pub fn integer(self: Arguments, name: []const u8) ?i64 {
        const raw = self.valueOf(name) orelse return null;
        return switch (raw.*) {
            .integer => |numeric| numeric,
            else => null,
        };
    }

    pub fn boolean(self: Arguments, name: []const u8) ?bool {
        const raw = self.valueOf(name) orelse return null;
        return switch (raw.*) {
            .bool => |flag| flag,
            else => null,
        };
    }

    pub fn number(self: Arguments, name: []const u8) ?f64 {
        const raw = self.valueOf(name) orelse return null;
        return switch (raw.*) {
            .float => |numeric| numeric,
            .integer => |numeric| @floatFromInt(numeric),
            else => null,
        };
    }

    fn valueOf(self: Arguments, name: []const u8) ?*const Value {
        const option = self.get(name) orelse return null;
        const object = switch (option.*) {
            .object => |map| map,
            else => return null,
        };
        return object.getPtr("value");
    }

    /// The focused option during autocomplete. Returns null when the request
    /// is a normal command invocation.
    pub fn focused(self: Arguments) ?*const Value {
        return findFocused(self.options());
    }

    pub fn hasFocused(self: Arguments) bool {
        return self.focused() != null;
    }

    /// Looks up `data.resolved.<kind>.<id>` where kind is `users`, `members`,
    /// `roles`, `channels` or `attachments`.
    pub fn resolved(self: Arguments, kind: []const u8, id: []const u8) ?*const Value {
        const object = switch (self.data.*) {
            .object => |map| map,
            else => return null,
        };
        const resolved_value = object.get("resolved") orelse return null;
        const resolved_map = switch (resolved_value) {
            .object => |map| map,
            else => return null,
        };
        const group = resolved_map.get(kind) orelse return null;
        const group_map = switch (group) {
            .object => |map| map,
            else => return null,
        };
        return group_map.getPtr(id);
    }
};

/// Typed data fields shared by command interactions.
pub fn commandName(data: *const Value) ?[]const u8 {
    const object = switch (data.*) {
        .object => |map| map,
        else => return null,
    };
    const name = object.get("name") orelse return null;
    return switch (name) {
        .string => |text| text,
        else => null,
    };
}

pub fn customId(data: *const Value) ?[]const u8 {
    const object = switch (data.*) {
        .object => |map| map,
        else => return null,
    };
    const id = object.get("custom_id") orelse return null;
    return switch (id) {
        .string => |text| text,
        else => null,
    };
}

/// Selected component values (`type = 3` strings) from a modal or component
/// interaction. Returns the raw values array, or an empty slice.
pub fn componentValues(data: *const Value) []const Value {
    const object = switch (data.*) {
        .object => |map| map,
        else => return &.{},
    };
    const values = object.get("values") orelse return &.{};
    return switch (values) {
        .array => |array| array.items,
        else => &.{},
    };
}

fn findOption(options: []const Value, name: []const u8) ?*const Value {
    for (options) |*option| {
        const object = switch (option.*) {
            .object => |map| map,
            else => continue,
        };
        const raw_name = object.get("name") orelse continue;
        const option_name = switch (raw_name) {
            .string => |text| text,
            else => continue,
        };
        if (std.mem.eql(u8, option_name, name)) return option;
    }
    return null;
}

fn findKind(options: []const Value, kind: ArgumentType) ?*const Value {
    for (options) |*option| {
        const option_kind = optionKind(option) orelse continue;
        if (option_kind == kind) return option;
    }
    return null;
}

fn nameOfKind(options: []const Value, kind: ArgumentType) ?[]const u8 {
    const option = findKind(options, kind) orelse return null;
    const object = switch (option.*) {
        .object => |map| map,
        else => return null,
    };
    const raw_name = object.get("name") orelse return null;
    return switch (raw_name) {
        .string => |text| text,
        else => null,
    };
}

fn findFocused(options: []const Value) ?*const Value {
    for (options) |*option| {
        const object = switch (option.*) {
            .object => |map| map,
            else => continue,
        };
        if (object.get("focused")) |focused| {
            switch (focused) {
                .bool => |flag| if (flag) return option,
                else => {},
            }
        }
    }
    return null;
}

test "subcommand groups descend to typed options" {
    const json =
        \\{"id":"1","name":"admin","type":1,"options":[
        \\{"name":"group","type":2,"options":[
        \\{"name":"ban","type":1,"options":[
        \\{"name":"user","type":6,"value":"42"},
        \\{"name":"reason","type":3,"value":"spam"}]}]}]}
    ;
    var parsed = try std.json.parseFromSlice(Value, std.testing.allocator, json, .{});
    defer parsed.deinit();

    const args = Arguments.init(&parsed.value);
    try std.testing.expectEqualStrings("group", args.subcommandGroup().?);
    try std.testing.expectEqualStrings("ban", args.subcommand().?);
    try std.testing.expectEqualStrings("42", args.string("user").?);
    try std.testing.expectEqualStrings("spam", args.string("reason").?);
    try std.testing.expect(args.integer("user") == null);
}

test "values, focused option and resolved maps" {
    const json =
        \\{"id":"1","name":"cmd","options":[
        \\{"name":"count","type":4,"value":7},
        \\{"name":"ratio","type":10,"value":0.5},
        \\{"name":"flag","type":5,"value":true},
        \\{"name":"query","type":3,"value":"partial","focused":true}],
        \\"resolved":{"users":{"42":{"id":"42","username":"u"}}}}
    ;
    var parsed = try std.json.parseFromSlice(Value, std.testing.allocator, json, .{});
    defer parsed.deinit();

    const args = Arguments.init(&parsed.value);
    try std.testing.expectEqual(@as(i64, 7), args.integer("count").?);
    try std.testing.expectEqual(@as(f64, 0.5), args.number("ratio").?);
    try std.testing.expect(args.boolean("flag").?);
    try std.testing.expect(args.hasFocused());
    try std.testing.expectEqualStrings("cmd", commandName(&parsed.value).?);

    const user = args.resolved("users", "42").?;
    try std.testing.expect(std.meta.activeTag(user.*) == .object);
    try std.testing.expectEqualStrings("u", user.object.get("username").?.string);
    try std.testing.expect(args.resolved("users", "404") == null);
}

test "component interactions expose custom id and values" {
    const json =
        \\{"custom_id":"modal:confirm","component_type":5,
        \\"values":["a","b"]}
    ;
    var parsed = try std.json.parseFromSlice(Value, std.testing.allocator, json, .{});
    defer parsed.deinit();

    try std.testing.expectEqualStrings("modal:confirm", customId(&parsed.value).?);
    const values = componentValues(&parsed.value);
    try std.testing.expectEqual(@as(usize, 2), values.len);
    try std.testing.expectEqualStrings("b", values[1].string);
}
