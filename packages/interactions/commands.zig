//! Application command definitions and permissions.
//!
//! Definitions are validated against the pinned application-command reference:
//! names, descriptions, option types and nesting, choice/autocomplete exclusivity,
//! required-before-optional ordering, localization keys limited to documented
//! locales, and installation/interaction context combinations. Permission
//! payloads are only modelled; no local authority is inferred.

const std = @import("std");
const protocol = @import("protocol");

const Permissions = protocol.permissions.Permissions;
const Snowflake = protocol.Snowflake;

pub const Error = error{
    InvalidName,
    InvalidDescription,
    InvalidLocalization,
    DuplicateLocalization,
    InvalidChoice,
    TooManyChoices,
    TooManyOptions,
    DuplicateOption,
    RequiredAfterOptional,
    MixedSubcommands,
    InvalidNesting,
    OptionsNotAllowed,
    FieldNotAllowed,
    InvalidChannelType,
    InvalidFileType,
    TooManyFileTypes,
    InvalidLength,
    InvalidValue,
    ChoicesWithAutocomplete,
    InvalidHandler,
    PrivateChannelRequiresUserInstall,
    TooManyPermissions,
    DuplicatePermission,
};

pub const CommandType = enum(u8) {
    chat_input = 1,
    user = 2,
    message = 3,
    primary_entry_point = 4,
};

pub const OptionType = enum(u8) {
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

pub const Handler = enum(u8) {
    app_handler = 1,
    discord_launch_activity = 2,
};

pub const IntegrationType = enum(u8) {
    guild_install = 0,
    user_install = 1,
};

pub const ContextType = enum(u8) {
    guild = 0,
    bot_dm = 1,
    private_channel = 2,
};

pub const PermissionType = enum(u8) {
    role = 1,
    user = 2,
    channel = 3,
};

/// The documented localization targets. Unknown tags are rejected instead of
/// being forwarded to Discord.
pub const Locale = enum {
    id,
    da,
    de,
    en_gb,
    en_us,
    es_es,
    es_419,
    fr,
    hr,
    it,
    lt,
    hu,
    nl,
    no,
    pl,
    pt_br,
    ro,
    fi,
    sv_se,
    vi,
    tr,
    cs,
    el,
    bg,
    ru,
    uk,
    hi,
    th,
    zh_cn,
    ja,
    zh_tw,
    ko,

    pub fn tag(self: Locale) []const u8 {
        return switch (self) {
            .id => "id",
            .da => "da",
            .de => "de",
            .en_gb => "en-GB",
            .en_us => "en-US",
            .es_es => "es-ES",
            .es_419 => "es-419",
            .fr => "fr",
            .hr => "hr",
            .it => "it",
            .lt => "lt",
            .hu => "hu",
            .nl => "nl",
            .no => "no",
            .pl => "pl",
            .pt_br => "pt-BR",
            .ro => "ro",
            .fi => "fi",
            .sv_se => "sv-SE",
            .vi => "vi",
            .tr => "tr",
            .cs => "cs",
            .el => "el",
            .bg => "bg",
            .ru => "ru",
            .uk => "uk",
            .hi => "hi",
            .th => "th",
            .zh_cn => "zh-CN",
            .ja => "ja",
            .zh_tw => "zh-TW",
            .ko => "ko",
        };
    }

    pub fn parse(text: []const u8) Error!Locale {
        inline for (@typeInfo(Locale).@"enum".field_names) |name| {
            const value: Locale = @field(Locale, name);
            if (std.mem.eql(u8, value.tag(), text)) return value;
        }
        return error.InvalidLocalization;
    }
};

pub const Localization = struct {
    locale: Locale,
    value: []const u8,
};

pub const NumericValue = union(enum) {
    integer: i64,
    number: f64,
};

pub const ChoiceValue = union(enum) {
    string: []const u8,
    integer: i64,
    number: f64,
};

const ChildKind = enum { parameter, sub_command };

pub const Choice = struct {
    name: []const u8,
    name_localizations: []const Localization = &.{},
    value: ChoiceValue,
};

pub const Option = struct {
    type: OptionType,
    name: []const u8,
    name_localizations: []const Localization = &.{},
    description: []const u8,
    description_localizations: []const Localization = &.{},
    required: bool = false,
    choices: ?[]const Choice = null,
    options: ?[]const Option = null,
    channel_types: ?[]const u16 = null,
    min_value: ?NumericValue = null,
    max_value: ?NumericValue = null,
    min_length: ?u16 = null,
    max_length: ?u16 = null,
    autocomplete: ?bool = null,
    file_types: ?[]const []const u8 = null,

    pub fn validate(self: Option, depth: u8) Error!void {
        try validateName(self.name, true);
        try validateLocalizations(self.name_localizations, true, 32);
        try validateDescription(self.description);
        try validateLocalizations(self.description_localizations, false, 100);

        switch (self.type) {
            .sub_command_group => {
                if (depth != 0) return error.InvalidNesting;
                try rejectParameterFields(self);
                try self.validateChildren(depth + 1, .sub_command);
            },
            .sub_command => {
                if (depth > 1) return error.InvalidNesting;
                try rejectParameterFields(self);
                try self.validateChildren(depth + 1, .parameter);
            },
            else => {
                if (depth > 2) return error.InvalidNesting;
                if (self.options != null) return error.OptionsNotAllowed;
            },
        }

        if (self.type != .string and (self.min_length != null or self.max_length != null)) {
            return error.FieldNotAllowed;
        }
        if (self.type != .channel and self.channel_types != null) return error.FieldNotAllowed;
        if (self.type != .attachment and self.file_types != null) return error.FieldNotAllowed;

        if (self.type == .string) {
            const min = self.min_length orelse 0;
            const max = self.max_length orelse 6000;
            if (min > 6000 or max == 0 or max > 6000 or min > max) return error.InvalidLength;
        }

        if (self.channel_types) |types| {
            for (types) |channel_type| {
                switch (channel_type) {
                    0, 1, 2, 3, 4, 5, 10, 11, 12, 13, 14, 15, 16 => {},
                    else => return error.InvalidChannelType,
                }
            }
        }

        if (self.file_types) |types| {
            if (types.len > 10) return error.TooManyFileTypes;
            for (types) |kind| try validateFileType(kind);
        }

        const is_numeric_choice_option = self.type == .string or self.type == .integer or self.type == .number;
        if (self.autocomplete orelse false) {
            if (!is_numeric_choice_option) return error.FieldNotAllowed;
            if (self.choices != null) return error.ChoicesWithAutocomplete;
        }
        if (self.choices) |choices| {
            if (!is_numeric_choice_option) return error.FieldNotAllowed;
            if (choices.len > 25) return error.TooManyChoices;
            for (choices) |choice| {
                try validateChoice(choice, self.type);
            }
        }

        try validateRange(self);
    }

    fn validateChildren(self: Option, depth: u8, kind: ChildKind) Error!void {
        const children = self.options orelse return;
        if (children.len > 25) return error.TooManyOptions;
        var seen_optional = false;
        for (children, 0..) |child, index| {
            try child.validate(depth);
            switch (kind) {
                .parameter => {
                    if (child.type == .sub_command or child.type == .sub_command_group) {
                        return error.InvalidNesting;
                    }
                    if (child.required) {
                        if (seen_optional) return error.RequiredAfterOptional;
                    } else {
                        seen_optional = true;
                    }
                },
                .sub_command => {
                    if (child.type != .sub_command) return error.InvalidNesting;
                },
            }
            for (children[0..index]) |previous| {
                if (std.mem.eql(u8, previous.name, child.name)) return error.DuplicateOption;
            }
        }
    }

    fn rejectParameterFields(self: Option) Error!void {
        if (self.required) return error.FieldNotAllowed;
        if (self.choices != null) return error.FieldNotAllowed;
        if (self.channel_types != null) return error.FieldNotAllowed;
        if (self.min_value != null or self.max_value != null) return error.FieldNotAllowed;
        if (self.min_length != null or self.max_length != null) return error.FieldNotAllowed;
        if (self.autocomplete != null) return error.FieldNotAllowed;
        if (self.file_types != null) return error.FieldNotAllowed;
    }

    pub fn writeJson(self: Option, writer: anytype) !void {
        try self.validate(0);
        try writer.writeAll("{\"type\":");
        try writer.print("{d}", .{@backingInt(self.type)});
        try writer.writeAll(",\"name\":");
        try std.json.Stringify.value(self.name, .{}, writer);
        try writeLocalizations(self.name_localizations, "name_localizations", writer);
        try writer.writeAll(",\"description\":");
        try std.json.Stringify.value(self.description, .{}, writer);
        try writeLocalizations(self.description_localizations, "description_localizations", writer);
        if (self.required) try writer.writeAll(",\"required\":true");
        if (self.choices) |choices| {
            try writer.writeAll(",\"choices\":[");
            for (choices, 0..) |choice, index| {
                if (index != 0) try writer.writeAll(",");
                try writer.writeAll("{\"name\":");
                try std.json.Stringify.value(choice.name, .{}, writer);
                try writeLocalizations(choice.name_localizations, "name_localizations", writer);
                try writer.writeAll(",\"value\":");
                switch (choice.value) {
                    .string => |value| try std.json.Stringify.value(value, .{}, writer),
                    .integer => |value| try writer.print("{d}", .{value}),
                    .number => |value| try std.json.Stringify.value(value, .{}, writer),
                }
                try writer.writeAll("}");
            }
            try writer.writeAll("]");
        }
        if (self.options) |options| {
            try writer.writeAll(",\"options\":[");
            for (options, 0..) |option, index| {
                if (index != 0) try writer.writeAll(",");
                try option.writeJson(writer);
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
        if (self.min_value) |value| try writeNumeric("min_value", value, writer);
        if (self.max_value) |value| try writeNumeric("max_value", value, writer);
        if (self.min_length) |value| try writer.print(",\"min_length\":{d}", .{value});
        if (self.max_length) |value| try writer.print(",\"max_length\":{d}", .{value});
        if (self.autocomplete) |value| {
            try writer.writeAll(",\"autocomplete\":");
            try writer.writeAll(if (value) "true" else "false");
        }
        if (self.file_types) |types| {
            try writer.writeAll(",\"file_types\":[");
            for (types, 0..) |kind, index| {
                if (index != 0) try writer.writeAll(",");
                try std.json.Stringify.value(kind, .{}, writer);
            }
            try writer.writeAll("]");
        }
        try writer.writeAll("}");
    }
};

pub const Command = struct {
    type: CommandType = .chat_input,
    name: []const u8,
    name_localizations: []const Localization = &.{},
    description: []const u8,
    description_localizations: []const Localization = &.{},
    options: ?[]const Option = null,
    default_member_permissions: ?Permissions = null,
    dm_permission: ?bool = null,
    nsfw: ?bool = null,
    integration_types: ?[]const IntegrationType = null,
    contexts: ?[]const ContextType = null,
    handler: ?Handler = null,

    pub fn validate(self: Command) Error!void {
        const chat_like = self.type == .chat_input or self.type == .primary_entry_point;
        try validateName(self.name, chat_like);
        try validateLocalizations(self.name_localizations, chat_like, 32);
        if (chat_like) {
            try validateDescription(self.description);
        } else {
            if (self.description.len != 0) return error.InvalidDescription;
        }
        try validateLocalizations(self.description_localizations, false, 100);

        if (self.type == .chat_input) {
            if (self.options) |options| {
                if (options.len > 25) return error.TooManyOptions;
                try validateOptionList(options);
            }
        } else if (self.options != null) {
            return error.OptionsNotAllowed;
        }

        // `handler` is optional in the documented structure; Discord applies its
        // own default when it is omitted. It is only valid for primary entries.
        if (self.type != .primary_entry_point and self.handler != null) {
            return error.InvalidHandler;
        }

        if (self.integration_types != null and self.contexts != null) {
            if (containsContext(self.contexts.?, .private_channel) and
                !containsIntegration(self.integration_types.?, .user_install))
            {
                return error.PrivateChannelRequiresUserInstall;
            }
        } else if (self.contexts != null and containsContext(self.contexts.?, .private_channel)) {
            return error.PrivateChannelRequiresUserInstall;
        }
    }

    pub fn writeJson(self: Command, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":");
        try writer.print("{d}", .{@backingInt(self.type)});
        try writer.writeAll(",\"name\":");
        try std.json.Stringify.value(self.name, .{}, writer);
        try writeLocalizations(self.name_localizations, "name_localizations", writer);
        try writer.writeAll(",\"description\":");
        try std.json.Stringify.value(self.description, .{}, writer);
        try writeLocalizations(self.description_localizations, "description_localizations", writer);
        if (self.options) |options| {
            try writer.writeAll(",\"options\":[");
            for (options, 0..) |option, index| {
                if (index != 0) try writer.writeAll(",");
                try option.writeJson(writer);
            }
            try writer.writeAll("]");
        }
        if (self.default_member_permissions) |permissions| {
            try writer.writeAll(",\"default_member_permissions\":\"");
            try permissions.writeDecimal(writer);
            try writer.writeAll("\"");
        }
        if (self.dm_permission) |value| try writeBool("dm_permission", value, writer);
        if (self.nsfw) |value| try writeBool("nsfw", value, writer);
        if (self.integration_types) |types| {
            try writer.writeAll(",\"integration_types\":[");
            for (types, 0..) |kind, index| {
                if (index != 0) try writer.writeAll(",");
                try writer.print("{d}", .{@backingInt(kind)});
            }
            try writer.writeAll("]");
        }
        if (self.contexts) |types| {
            try writer.writeAll(",\"contexts\":[");
            for (types, 0..) |kind, index| {
                if (index != 0) try writer.writeAll(",");
                try writer.print("{d}", .{@backingInt(kind)});
            }
            try writer.writeAll("]");
        }
        if (self.handler) |value| try writer.print(",\"handler\":{d}", .{@backingInt(value)});
        try writer.writeAll("}");
    }
};

pub const CommandPermission = struct {
    id: Snowflake,
    type: PermissionType,
    permission: bool,

    pub fn writeJson(self: CommandPermission, writer: anytype) !void {
        try writer.writeAll("{\"id\":");
        try writeSnowflake(self.id, writer);
        try writer.print(",\"type\":{d},\"permission\":{s}", .{
            @backingInt(self.type),
            if (self.permission) "true" else "false",
        });
        try writer.writeAll("}");
    }
};

pub const PermissionsPayload = struct {
    permissions: []const CommandPermission,

    pub fn validate(self: PermissionsPayload) Error!void {
        if (self.permissions.len > 100) return error.TooManyPermissions;
        for (self.permissions, 0..) |permission, index| {
            for (self.permissions[0..index]) |previous| {
                if (previous.id.toU64() == permission.id.toU64() and previous.type == permission.type) {
                    return error.DuplicatePermission;
                }
            }
        }
    }

    pub fn writeJson(self: PermissionsPayload, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"permissions\":[");
        for (self.permissions, 0..) |permission, index| {
            if (index != 0) try writer.writeAll(",");
            try permission.writeJson(writer);
        }
        try writer.writeAll("]}");
    }
};

pub const GuildPermissions = struct {
    id: Snowflake,
    application_id: Snowflake,
    guild_id: Snowflake,
    permissions: []const CommandPermission,

    pub fn validate(self: GuildPermissions) Error!void {
        try (PermissionsPayload{ .permissions = self.permissions }).validate();
    }

    pub fn writeJson(self: GuildPermissions, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"id\":");
        try writeSnowflake(self.id, writer);
        try writer.writeAll(",\"application_id\":");
        try writeSnowflake(self.application_id, writer);
        try writer.writeAll(",\"guild_id\":");
        try writeSnowflake(self.guild_id, writer);
        try writer.writeAll(",\"permissions\":[");
        for (self.permissions, 0..) |permission, index| {
            if (index != 0) try writer.writeAll(",");
            try permission.writeJson(writer);
        }
        try writer.writeAll("]}");
    }
};

fn validateOptionList(options: []const Option) Error!void {
    var has_subcommand = false;
    var has_parameter = false;
    var seen_optional = false;
    for (options, 0..) |option, index| {
        try option.validate(0);
        if (option.type == .sub_command or option.type == .sub_command_group) {
            has_subcommand = true;
        } else {
            has_parameter = true;
            if (option.required) {
                if (seen_optional) return error.RequiredAfterOptional;
            } else {
                seen_optional = true;
            }
        }
        for (options[0..index]) |previous| {
            if (std.mem.eql(u8, previous.name, option.name)) return error.DuplicateOption;
        }
    }
    if (has_subcommand and has_parameter) return error.MixedSubcommands;
}

fn validateChoice(choice: Choice, option_type: OptionType) Error!void {
    if (choice.name.len == 0 or choice.name.len > 100) return error.InvalidChoice;
    try validateLocalizations(choice.name_localizations, false, 100);
    switch (choice.value) {
        .string => |value| {
            if (option_type != .string) return error.InvalidChoice;
            if (value.len > 100) return error.InvalidChoice;
        },
        .integer => |value| {
            if (option_type != .integer) return error.InvalidChoice;
            if (value < min_integer or value > max_integer) return error.InvalidChoice;
        },
        .number => |value| {
            if (option_type != .number) return error.InvalidChoice;
            if (!std.math.isFinite(value) or value < min_number or value > max_number) return error.InvalidChoice;
        },
    }
}

const min_integer: i64 = -9_007_199_254_740_991;
const max_integer: i64 = 9_007_199_254_740_991;
const min_number: f64 = -9_007_199_254_740_992;
const max_number: f64 = 9_007_199_254_740_992;

fn validateRange(self: Option) Error!void {
    const numeric = self.type == .integer or self.type == .number;
    if (!numeric and (self.min_value != null or self.max_value != null)) return error.FieldNotAllowed;
    if (!numeric) return;

    if (self.min_value) |value| try validateNumericValue(value, self.type);
    if (self.max_value) |value| try validateNumericValue(value, self.type);
    if (self.min_value != null and self.max_value != null) {
        const order = compareNumeric(self.min_value.?, self.max_value.?);
        if (order > 0) return error.InvalidValue;
    }
}

fn validateNumericValue(value: NumericValue, option_type: OptionType) Error!void {
    switch (value) {
        .integer => |inner| {
            if (option_type != .integer) return error.InvalidValue;
            if (inner < min_integer or inner > max_integer) return error.InvalidValue;
        },
        .number => |inner| {
            if (option_type != .number) return error.InvalidValue;
            if (!std.math.isFinite(inner) or inner < min_number or inner > max_number) return error.InvalidValue;
        },
    }
}

fn compareNumeric(a: NumericValue, b: NumericValue) i8 {
    const left: f64 = switch (a) {
        .integer => |value| @floatFromInt(value),
        .number => |value| value,
    };
    const right: f64 = switch (b) {
        .integer => |value| @floatFromInt(value),
        .number => |value| value,
    };
    if (left < right) return -1;
    if (left > right) return 1;
    return 0;
}

fn validateName(name: []const u8, chat_like: bool) Error!void {
    if (name.len == 0 or name.len > 32) return error.InvalidName;
    if (chat_like) {
        var view = std.unicode.Utf8View.init(name) catch return error.InvalidName;
        var iterator = view.iterator();
        while (iterator.nextCodepoint()) |codepoint| {
            if (codepoint < 0x80) {
                const c: u8 = @intCast(codepoint);
                if (std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-' or c == '_') continue;
                return error.InvalidName;
            }
            // Non-ASCII letters and digits are allowed by Discord's Unicode regex.
            // Zig's standard library has no Unicode category tables, so the
            // category itself is not verifiable locally.
        }
    } else {
        for (name) |c| {
            if (c < 0x20 or c == 0x7f) return error.InvalidName;
        }
    }
}

fn validateDescription(description: []const u8) Error!void {
    if (description.len == 0 or description.len > 100) return error.InvalidDescription;
}

fn validateLocalizations(list: []const Localization, chat_like: bool, max_len: usize) Error!void {
    for (list, 0..) |entry, index| {
        if (entry.value.len == 0 or entry.value.len > max_len) return error.InvalidLocalization;
        if (chat_like) try validateName(entry.value, true);
        for (list[0..index]) |previous| {
            if (previous.locale == entry.locale) return error.DuplicateLocalization;
        }
    }
}

fn validateFileType(kind: []const u8) Error!void {
    if (std.mem.eql(u8, kind, "image") or std.mem.eql(u8, kind, "video") or std.mem.eql(u8, kind, "audio")) return;
    if (kind.len < 2 or kind.len > 16 or kind[0] != '.') return error.InvalidFileType;
    for (kind[1..]) |c| {
        if (!std.ascii.isAlphanumeric(c)) return error.InvalidFileType;
    }
}

fn containsContext(list: []const ContextType, value: ContextType) bool {
    for (list) |item| if (item == value) return true;
    return false;
}

fn containsIntegration(list: []const IntegrationType, value: IntegrationType) bool {
    for (list) |item| if (item == value) return true;
    return false;
}

fn writeLocalizations(list: []const Localization, field: []const u8, writer: anytype) !void {
    if (list.len == 0) return;
    try writer.print(",\"{s}\":{{", .{field});
    for (list, 0..) |entry, index| {
        if (index != 0) try writer.writeAll(",");
        try std.json.Stringify.value(entry.locale.tag(), .{}, writer);
        try writer.writeAll(":");
        try std.json.Stringify.value(entry.value, .{}, writer);
    }
    try writer.writeAll("}");
}

fn writeNumeric(field: []const u8, value: NumericValue, writer: anytype) !void {
    try writer.print(",\"{s}\":", .{field});
    switch (value) {
        .integer => |inner| try writer.print("{d}", .{inner}),
        .number => |inner| try std.json.Stringify.value(inner, .{}, writer),
    }
}

fn writeBool(field: []const u8, value: bool, writer: anytype) !void {
    try writer.print(",\"{s}\":{s}", .{ field, if (value) "true" else "false" });
}

fn writeSnowflake(id: Snowflake, writer: anytype) !void {
    var buffer: [20]u8 = undefined;
    const text = try std.fmt.bufPrint(&buffer, "{d}", .{id.toU64()});
    try std.json.Stringify.value(text, .{}, writer);
}

test "locale tags round-trip and unknown tags are rejected" {
    try std.testing.expectEqual(Locale.en_gb, try Locale.parse("en-GB"));
    try std.testing.expectEqual(Locale.zh_tw, try Locale.parse("zh-TW"));
    try std.testing.expectEqualStrings("es-419", Locale.es_419.tag());
    try std.testing.expectError(error.InvalidLocalization, Locale.parse("xx-YY"));
}

test "chat input names follow the documented character rules" {
    try validateName("ping", true);
    try validateName("user-info_2", true);
    try std.testing.expectError(error.InvalidName, validateName("Ping", true));
    try std.testing.expectError(error.InvalidName, validateName("two words", true));
    try std.testing.expectError(error.InvalidName, validateName("", true));
    try validateName("Mixed Case", false);
}

test "required options must precede optional ones" {
    const required = Option{ .type = .string, .name = "a", .description = "A", .required = true };
    const optional = Option{ .type = .string, .name = "b", .description = "B" };
    try validateOptionList(&.{ required, optional });
    try std.testing.expectError(
        error.RequiredAfterOptional,
        validateOptionList(&.{ optional, required }),
    );
}

test "choices and autocomplete are mutually exclusive" {
    const choices = [_]Choice{.{ .name = "One", .value = .{ .string = "1" } }};
    try (Option{
        .type = .string,
        .name = "pick",
        .description = "Pick",
        .choices = &choices,
    }).validate(0);
    try std.testing.expectError(
        error.ChoicesWithAutocomplete,
        (Option{
            .type = .string,
            .name = "pick",
            .description = "Pick",
            .choices = &choices,
            .autocomplete = true,
        }).validate(0),
    );
    try std.testing.expectError(
        error.InvalidChoice,
        (Option{
            .type = .integer,
            .name = "pick",
            .description = "Pick",
            .choices = &choices,
        }).validate(0),
    );
}

test "subcommands nest only under groups and parameters only under subcommands" {
    const parameter = Option{ .type = .string, .name = "query", .description = "Query" };
    const subcommand = Option{
        .type = .sub_command,
        .name = "search",
        .description = "Search",
        .options = &.{parameter},
    };
    try validateOptionList(&.{subcommand});

    const group = Option{
        .type = .sub_command_group,
        .name = "admin",
        .description = "Admin",
        .options = &.{subcommand},
    };
    try validateOptionList(&.{group});

    const nested_group = Option{
        .type = .sub_command_group,
        .name = "nested",
        .description = "Nested",
        .options = &.{group},
    };
    try std.testing.expectError(error.InvalidNesting, validateOptionList(&.{nested_group}));

    try std.testing.expectError(
        error.MixedSubcommands,
        validateOptionList(&.{ subcommand, parameter }),
    );
}

test "user commands reject slash-only fields and primary entry points need handlers" {
    const user = Command{ .type = .user, .name = "Inspect User", .description = "" };
    try user.validate();

    try std.testing.expectError(
        error.OptionsNotAllowed,
        (Command{
            .type = .user,
            .name = "Inspect User",
            .description = "",
            .options = &.{.{ .type = .string, .name = "x", .description = "X" }},
        }).validate(),
    );

    try std.testing.expectError(
        error.InvalidDescription,
        (Command{ .type = .message, .name = "Bookmark", .description = "no" }).validate(),
    );

    try std.testing.expectError(
        error.InvalidHandler,
        (Command{ .name = "ping", .description = "Ping", .handler = .app_handler }).validate(),
    );
    try (Command{
        .type = .primary_entry_point,
        .name = "play",
        .description = "Play",
        .handler = .discord_launch_activity,
    }).validate();
    try (Command{
        .type = .primary_entry_point,
        .name = "play",
        .description = "Play",
    }).validate();
}

test "private channel context requires user installation" {
    const contexts = [_]ContextType{.private_channel};
    try std.testing.expectError(
        error.PrivateChannelRequiresUserInstall,
        (Command{
            .type = .chat_input,
            .name = "profile",
            .description = "Profile",
            .contexts = &contexts,
        }).validate(),
    );

    const integrations = [_]IntegrationType{.user_install};
    try (Command{
        .type = .chat_input,
        .name = "profile",
        .description = "Profile",
        .integration_types = &integrations,
        .contexts = &contexts,
    }).validate();
}

test "command serialization preserves localized choices and wire types" {
    const name_localizations = [_]Localization{.{ .locale = .de, .value = "waehlen" }};
    const choices = [_]Choice{
        .{ .name = "One", .value = .{ .string = "1" } },
        .{ .name = "Two", .value = .{ .string = "2" } },
    };
    const options = [_]Option{.{
        .type = .string,
        .name = "pick",
        .description = "Pick one",
        .choices = &choices,
        .name_localizations = &name_localizations,
    }};
    const command = Command{
        .name = "choose",
        .name_localizations = &name_localizations,
        .description = "Choose",
        .options = &options,
        .default_member_permissions = Permissions.init(8),
    };

    var buffer: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try command.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"name_localizations\":{\"de\":\"waehlen\"}") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"value\":\"1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"default_member_permissions\":\"8\"") != null);
}

test "permission payloads bound and deduplicate entries" {
    const role = try Snowflake.parse("1");
    const payload = PermissionsPayload{ .permissions = &.{
        .{ .id = role, .type = .role, .permission = true },
        .{ .id = role, .type = .user, .permission = false },
    } };
    try payload.validate();

    try std.testing.expectError(
        error.DuplicatePermission,
        (PermissionsPayload{ .permissions = &.{
            .{ .id = role, .type = .role, .permission = true },
            .{ .id = role, .type = .role, .permission = false },
        } }).validate(),
    );

    const hundred: [101]CommandPermission = @splat(.{ .id = role, .type = .role, .permission = true });
    try std.testing.expectError(
        error.TooManyPermissions,
        (PermissionsPayload{ .permissions = &hundred }).validate(),
    );
}
