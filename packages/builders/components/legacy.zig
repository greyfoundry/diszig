//! Legacy message components: action rows, buttons and select menus.
//!
//! Serialization is strict and mirrors the documented wire shape. Link buttons
//! carry `url` and never `custom_id`; premium buttons carry `sku_id`; interactive
//! buttons require `custom_id`. Select defaults and limits are checked before
//! serialization. Unknown inbound component types are retained, never converted.

const std = @import("std");
const protocol = @import("protocol");

const json = protocol.json;
const Snowflake = protocol.Snowflake;

pub const Error = error{
    EmptyRow,
    TooManyButtons,
    MissingCustomId,
    InvalidCustomId,
    CustomIdNotAllowed,
    MissingUrl,
    InvalidUrl,
    MissingSkuId,
    InvalidStyle,
    EmptyOptions,
    TooManyOptions,
    InvalidOptionLabel,
    InvalidOptionValue,
    InvalidOptionDescription,
    InvalidPlaceholder,
    InvalidMinMax,
    TooManyDefaults,
    DefaultNotInOptions,
    FieldNotAllowed,
    InvalidEmoji,
    InvalidGroupCount,
    TooManyActions,
};

pub const Emoji = struct {
    id: ?Snowflake = null,
    name: ?[]const u8 = null,
    animated: ?bool = null,

    pub fn validate(self: Emoji) Error!void {
        if (self.id == null and self.name == null) return error.InvalidEmoji;
        if (self.id != null and self.name != null) return error.InvalidEmoji;
        if (self.name) |name| {
            if (name.len == 0 or name.len > 64) return error.InvalidEmoji;
        }
    }

    pub fn writeJson(self: Emoji, writer: anytype) !void {
        var first = true;
        try writer.writeAll("{");
        if (self.id) |id| {
            var buffer: [20]u8 = undefined;
            const text = try std.fmt.bufPrint(&buffer, "{d}", .{id.toU64()});
            try writer.writeAll("\"id\":");
            try std.json.Stringify.value(text, .{}, writer);
            first = false;
        }
        if (self.name) |name| {
            if (!first) try writer.writeAll(",");
            try writer.writeAll("\"name\":");
            try std.json.Stringify.value(name, .{}, writer);
            first = false;
        }
        if (self.animated) |animated| {
            if (!first) try writer.writeAll(",");
            try writer.writeAll("\"animated\":");
            try writer.writeAll(if (animated) "true" else "false");
        }
        try writer.writeAll("}");
    }
};

pub const ButtonStyle = enum(u8) {
    primary = 1,
    secondary = 2,
    success = 3,
    danger = 4,
    link = 5,
    premium = 6,
};

pub const Button = struct {
    style: ButtonStyle,
    label: ?[]const u8 = null,
    emoji: ?Emoji = null,
    custom_id: ?[]const u8 = null,
    url: ?[]const u8 = null,
    sku_id: ?Snowflake = null,
    disabled: ?bool = null,

    pub fn validate(self: Button) Error!void {
        if (self.label) |label| {
            if (label.len == 0 or label.len > 80) return error.InvalidOptionLabel;
        }
        if (self.emoji) |emoji| try emoji.validate();
        switch (self.style) {
            .link => {
                if (self.custom_id != null) return error.CustomIdNotAllowed;
                const url = self.url orelse return error.MissingUrl;
                try validateUrl(url);
                if (self.sku_id != null) return error.FieldNotAllowed;
            },
            .premium => {
                if (self.custom_id != null or self.url != null) return error.CustomIdNotAllowed;
                if (self.sku_id == null) return error.MissingSkuId;
            },
            else => {
                const custom_id = self.custom_id orelse return error.MissingCustomId;
                try validateCustomId(custom_id);
                if (self.url != null or self.sku_id != null) return error.FieldNotAllowed;
            },
        }
    }

    pub fn writeJson(self: Button, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":2,\"style\":");
        try writer.print("{d}", .{@backingInt(self.style)});
        if (self.label) |label| {
            try writer.writeAll(",\"label\":");
            try std.json.Stringify.value(label, .{}, writer);
        }
        if (self.emoji) |emoji| {
            try writer.writeAll(",\"emoji\":");
            try emoji.writeJson(writer);
        }
        if (self.custom_id) |custom_id| {
            try writer.writeAll(",\"custom_id\":");
            try std.json.Stringify.value(custom_id, .{}, writer);
        }
        if (self.url) |url| {
            try writer.writeAll(",\"url\":");
            try std.json.Stringify.value(url, .{}, writer);
        }
        if (self.sku_id) |sku| {
            var buffer: [20]u8 = undefined;
            const text = try std.fmt.bufPrint(&buffer, "{d}", .{sku.toU64()});
            try writer.writeAll(",\"sku_id\":");
            try std.json.Stringify.value(text, .{}, writer);
        }
        if (self.disabled) |disabled| {
            try writer.writeAll(",\"disabled\":");
            try writer.writeAll(if (disabled) "true" else "false");
        }
        try writer.writeAll("}");
    }
};

pub const SelectOption = struct {
    label: []const u8,
    value: []const u8,
    description: ?[]const u8 = null,
    emoji: ?Emoji = null,
    default: ?bool = null,

    pub fn validate(self: SelectOption) Error!void {
        if (self.label.len == 0 or self.label.len > 100) return error.InvalidOptionLabel;
        if (self.value.len == 0 or self.value.len > 100) return error.InvalidOptionValue;
        if (self.description) |description| {
            if (description.len > 100) return error.InvalidOptionDescription;
        }
        if (self.emoji) |emoji| try emoji.validate();
    }
};

pub const SelectKind = enum {
    string,
    user,
    role,
    mentionable,
    channel,

    fn componentType(self: SelectKind) u8 {
        return switch (self) {
            .string => 3,
            .user => 5,
            .role => 6,
            .mentionable => 7,
            .channel => 8,
        };
    }
};

pub const Select = struct {
    kind: SelectKind,
    custom_id: []const u8,
    placeholder: ?[]const u8 = null,
    min_values: ?u8 = null,
    max_values: ?u8 = null,
    disabled: ?bool = null,
    options: ?[]const SelectOption = null,
    channel_types: ?[]const u16 = null,
    /// For string selects the defaults are option values; otherwise snowflakes.
    default_values: ?[]const []const u8 = null,

    pub fn validate(self: Select) Error!void {
        try validateCustomId(self.custom_id);
        if (self.placeholder) |placeholder| {
            if (placeholder.len > 150) return error.InvalidPlaceholder;
        }
        const min = self.min_values orelse 0;
        const max = self.max_values orelse 1;
        if (min > max or max == 0 or max > 25 or min > 25) return error.InvalidMinMax;

        switch (self.kind) {
            .string => {
                const options = self.options orelse return error.EmptyOptions;
                if (options.len == 0) return error.EmptyOptions;
                if (options.len > 25) return error.TooManyOptions;
                for (options) |option| try option.validate();
                if (@as(usize, max) > options.len) return error.InvalidMinMax;
                if (self.channel_types != null) return error.FieldNotAllowed;
                if (self.default_values) |defaults| {
                    if (defaults.len > @as(usize, max)) return error.TooManyDefaults;
                    for (defaults) |value| {
                        if (!hasOption(options, value)) return error.DefaultNotInOptions;
                    }
                }
            },
            .channel => {
                if (self.options != null) return error.FieldNotAllowed;
                try validateDefaults(self.default_values, max);
            },
            else => {
                if (self.options != null or self.channel_types != null) return error.FieldNotAllowed;
                try validateDefaults(self.default_values, max);
            },
        }
    }

    pub fn writeJson(self: Select, writer: anytype) !void {
        try self.writeJsonWith(writer, null);
    }

    /// `required` is modal-only. Message serialization passes null so the field
    /// never appears in a message component payload.
    pub fn writeJsonWith(self: Select, writer: anytype, required: ?bool) !void {
        try self.validate();
        try writer.writeAll("{\"type\":");
        try writer.print("{d}", .{self.kind.componentType()});
        try writer.writeAll(",\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        if (self.options) |options| {
            try writer.writeAll(",\"options\":[");
            for (options, 0..) |option, index| {
                if (index != 0) try writer.writeAll(",");
                try writer.writeAll("{\"label\":");
                try std.json.Stringify.value(option.label, .{}, writer);
                try writer.writeAll(",\"value\":");
                try std.json.Stringify.value(option.value, .{}, writer);
                if (option.description) |description| {
                    try writer.writeAll(",\"description\":");
                    try std.json.Stringify.value(description, .{}, writer);
                }
                if (option.emoji) |emoji| {
                    try writer.writeAll(",\"emoji\":");
                    try emoji.writeJson(writer);
                }
                if (option.default) |default| {
                    try writer.writeAll(",\"default\":");
                    try writer.writeAll(if (default) "true" else "false");
                }
                try writer.writeAll("}");
            }
            try writer.writeAll("]");
        }
        if (self.channel_types) |types| {
            try writer.writeAll(",\"channel_types\":[");
            for (types, 0..) |channel_type, index| {
                if (index != 0) try writer.writeAll(",");
                try writer.print("{d}", .{channel_type});
            }
            try writer.writeAll("]");
        }
        if (self.placeholder) |placeholder| {
            try writer.writeAll(",\"placeholder\":");
            try std.json.Stringify.value(placeholder, .{}, writer);
        }
        if (self.min_values) |min| try writer.print(",\"min_values\":{d}", .{min});
        if (self.max_values) |max| try writer.print(",\"max_values\":{d}", .{max});
        if (self.disabled) |disabled| {
            try writer.writeAll(",\"disabled\":");
            try writer.writeAll(if (disabled) "true" else "false");
        }
        if (self.default_values) |defaults| {
            try writer.writeAll(",\"default_values\":[");
            for (defaults, 0..) |value, index| {
                if (index != 0) try writer.writeAll(",");
                try std.json.Stringify.value(value, .{}, writer);
            }
            try writer.writeAll("]");
        }
        if (required) |value| {
            try writer.writeAll(",\"required\":");
            try writer.writeAll(if (value) "true" else "false");
        }
        try writer.writeAll("}");
    }
};

pub const MenuActionItem = struct {
    label: []const u8,
    style: protocol.models.components.MenuActionItemStyle = .default,
    custom_id: ?[]const u8 = null,
    url: ?[]const u8 = null,
    description: ?[]const u8 = null,
    emoji: ?Emoji = null,
    disabled: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: MenuActionItem) Error!void {
        if (self.label.len == 0 or self.label.len > 80) return error.InvalidOptionLabel;
        if (self.description) |text| {
            if (text.len == 0 or text.len > 100) return error.InvalidOptionDescription;
        }
        if (self.emoji) |emoji| try emoji.validate();
        if (self.style == .link) {
            if (self.custom_id != null) return error.CustomIdNotAllowed;
            try validateUrl(self.url orelse return error.MissingUrl);
        } else {
            try validateCustomId(self.custom_id orelse return error.MissingCustomId);
            if (self.url != null) return error.FieldNotAllowed;
        }
    }

    pub fn writeJson(self: MenuActionItem, writer: anytype) !void {
        try self.validate();
        try writer.print("{{\"type\":26,\"style\":{d},\"label\":", .{@backingInt(self.style)});
        try std.json.Stringify.value(self.label, .{}, writer);
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        if (self.custom_id) |id| {
            try writer.writeAll(",\"custom_id\":");
            try std.json.Stringify.value(id, .{}, writer);
        }
        if (self.url) |url| {
            try writer.writeAll(",\"url\":");
            try std.json.Stringify.value(url, .{}, writer);
        }
        if (self.description) |text| {
            try writer.writeAll(",\"description\":");
            try std.json.Stringify.value(text, .{}, writer);
        }
        if (self.emoji) |emoji| {
            try writer.writeAll(",\"emoji\":");
            try emoji.writeJson(writer);
        }
        if (self.disabled) |disabled| try writer.print(",\"disabled\":{s}", .{if (disabled) "true" else "false"});
        try writer.writeAll("}");
    }
};

pub const OverflowMenu = struct {
    groups: []const Group,
    id: ?i64 = null,

    pub const Group = struct {
        components: []const MenuActionItem,
        label: ?[]const u8 = null,
    };

    pub fn validate(self: OverflowMenu) Error!void {
        if (self.groups.len == 0 or self.groups.len > 8) return error.InvalidGroupCount;
        var count: usize = 0;
        for (self.groups) |group| {
            if (group.label) |label| {
                if (label.len == 0 or label.len > 80) return error.InvalidOptionLabel;
            }
            if (group.components.len == 0 or group.components.len > 8) return error.TooManyActions;
            count += group.components.len;
            if (count > 8) return error.TooManyActions;
            for (group.components) |item| try item.validate();
        }
    }

    pub fn writeJson(self: OverflowMenu, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":25");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"groups\":[");
        for (self.groups, 0..) |group, index| {
            if (index != 0) try writer.writeAll(",");
            try writer.writeAll("{");
            if (group.label) |label| {
                try writer.writeAll("\"label\":");
                try std.json.Stringify.value(label, .{}, writer);
                try writer.writeAll(",");
            }
            try writer.writeAll("\"components\":[");
            for (group.components, 0..) |item, item_index| {
                if (item_index != 0) try writer.writeAll(",");
                try item.writeJson(writer);
            }
            try writer.writeAll("]}");
        }
        try writer.writeAll("]}");
    }
};

pub const RowItem = union(enum) { button: Button, overflow_menu: OverflowMenu };

pub const ActionRow = union(enum) {
    buttons: []const Button,
    select: Select,
    /// Components V2 only. Buttons and overflow menus share the five-slot row.
    mixed: []const RowItem,

    pub fn validate(self: ActionRow) Error!void {
        switch (self) {
            .buttons => |buttons| {
                if (buttons.len == 0) return error.EmptyRow;
                if (buttons.len > 5) return error.TooManyButtons;
                for (buttons) |button| try button.validate();
            },
            .select => |select| try select.validate(),
            .mixed => |items| {
                if (items.len == 0) return error.EmptyRow;
                if (items.len > 5) return error.TooManyButtons;
                for (items) |item| switch (item) {
                    inline else => |value| try value.validate(),
                };
            },
        }
    }

    pub fn writeJson(self: ActionRow, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":1,\"components\":[");
        switch (self) {
            .buttons => |buttons| {
                for (buttons, 0..) |button, index| {
                    if (index != 0) try writer.writeAll(",");
                    try button.writeJson(writer);
                }
            },
            .select => |select| try select.writeJson(writer),
            .mixed => |items| for (items, 0..) |item, index| {
                if (index != 0) try writer.writeAll(",");
                switch (item) {
                    inline else => |value| try value.writeJson(writer),
                }
            },
        }
        try writer.writeAll("]}");
    }
};

/// Unknown inbound component types are preserved rather than remapped.
pub const InboundComponentType = json.InboundEnum(protocol.models.components.MessageComponentTypes);

fn validateCustomId(custom_id: []const u8) Error!void {
    if (custom_id.len == 0 or custom_id.len > 100) return error.InvalidCustomId;
    for (custom_id) |c| {
        if (c < 0x21 or c == 0x7f) return error.InvalidCustomId;
    }
}

fn validateUrl(url: []const u8) Error!void {
    if (url.len == 0 or url.len > 512) return error.InvalidUrl;
    if (!(std.mem.startsWith(u8, url, "https://") or std.mem.startsWith(u8, url, "http://"))) {
        return error.InvalidUrl;
    }
}

fn validateDefaults(defaults: ?[]const []const u8, max: u8) Error!void {
    if (defaults) |values| {
        if (values.len > @as(usize, max)) return error.TooManyDefaults;
        for (values) |value| try validateSnowflakeText(value);
    }
}

fn validateSnowflakeText(value: []const u8) Error!void {
    if (value.len == 0 or value.len > 20) return error.FieldNotAllowed;
    for (value) |c| {
        if (!std.ascii.isDigit(c)) return error.FieldNotAllowed;
    }
}

fn hasOption(options: []const SelectOption, value: []const u8) bool {
    for (options) |option| {
        if (std.mem.eql(u8, option.value, value)) return true;
    }
    return false;
}

test "button rows distinguish interactive, link and premium" {
    var buffer: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const row = ActionRow{ .buttons = &.{
        .{ .style = .primary, .label = "Go", .custom_id = "go" },
        .{ .style = .link, .label = "Docs", .url = "https://example.com" },
        .{ .style = .premium, .label = "Buy", .sku_id = try Snowflake.parse("123") },
    } };
    try row.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"custom_id\":\"go\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"url\":\"https://example.com\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"sku_id\":\"123\"") != null);
}

test "link buttons reject custom ids and interactive buttons require them" {
    try std.testing.expectError(
        error.CustomIdNotAllowed,
        (Button{ .style = .link, .custom_id = "x", .url = "https://example.com" }).validate(),
    );
    try std.testing.expectError(
        error.MissingCustomId,
        (Button{ .style = .primary }).validate(),
    );
    try std.testing.expectError(
        error.FieldNotAllowed,
        (Button{ .style = .primary, .custom_id = "x", .url = "https://example.com" }).validate(),
    );
}

test "select variants enforce fields, limits and defaults" {
    const options = [_]SelectOption{
        .{ .label = "One", .value = "1" },
        .{ .label = "Two", .value = "2" },
    };
    var buffer: [512]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const select = Select{
        .kind = .string,
        .custom_id = "pick",
        .options = &options,
        .min_values = 1,
        .max_values = 2,
        .default_values = &.{"2"},
    };
    try select.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":3") != null);

    try std.testing.expectError(
        error.TooManyDefaults,
        (Select{
            .kind = .user,
            .custom_id = "u",
            .max_values = 1,
            .default_values = &.{ "1", "2" },
        }).validate(),
    );
    try std.testing.expectError(
        error.DefaultNotInOptions,
        (Select{
            .kind = .string,
            .custom_id = "s",
            .options = &options,
            .max_values = 2,
            .default_values = &.{"3"},
        }).validate(),
    );
    try std.testing.expectError(
        error.FieldNotAllowed,
        (Select{
            .kind = .channel,
            .custom_id = "c",
            .channel_types = &.{0},
            .options = &options,
        }).validate(),
    );
    try std.testing.expectError(
        error.InvalidMinMax,
        (Select{
            .kind = .string,
            .custom_id = "s",
            .options = &options,
            .min_values = 3,
            .max_values = 2,
        }).validate(),
    );
}

test "buttons and options enforce documented bounds" {
    const buttons: [6]Button = @splat(.{ .style = .primary, .custom_id = "x" });
    try std.testing.expectError(error.TooManyButtons, (ActionRow{ .buttons = &buttons }).validate());

    const options: [26]SelectOption = @splat(.{ .label = "l", .value = "v" });
    try std.testing.expectError(
        error.TooManyOptions,
        (Select{ .kind = .string, .custom_id = "s", .options = &options }).validate(),
    );

    const long_label: [101]u8 = @splat('a');
    try std.testing.expectError(
        error.InvalidOptionLabel,
        (SelectOption{ .label = &long_label, .value = "v" }).validate(),
    );
}

test "unknown inbound component types are retained" {
    var parsed = try std.json.parseFromSlice(InboundComponentType, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?protocol.models.components.MessageComponentTypes, null), parsed.value.known());
    try std.testing.expectEqual(@as(i64, 99), parsed.value.raw.integer);
}
