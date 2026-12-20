//! Modal components: text inputs, labels, file uploads, radio groups,
//! checkbox groups and checkboxes.
//!
//! Message-only layouts are not members of `LabelChild`, so they cannot appear in
//! a modal. Submitted values are resolved against the declared component, which
//! rejects unknown radio values, missing required fields, undeclared checkbox
//! groups and attachment ids the caller did not receive.

const std = @import("std");
const protocol = @import("protocol");
const legacy = @import("legacy.zig");

const Snowflake = protocol.Snowflake;

pub const Error = error{
    InvalidCustomId,
    InvalidTitle,
    InvalidComponentCount,
    InvalidLabel,
    InvalidDescription,
    InvalidPlaceholder,
    InvalidValue,
    InvalidLength,
    InvalidFileType,
    TooManyFileTypes,
    EmptyOptions,
    TooManyOptions,
    InvalidOption,
    DuplicateOption,
    TooManyDefaults,
    InvalidFileCount,
    MissingValue,
    UnknownCustomId,
    UnknownOption,
    UnknownAttachment,
    RequiredMissing,
} || legacy.Error;

pub const TextInputStyle = enum(u8) {
    short = 1,
    paragraph = 2,
};

pub const ColorPicker = struct {
    custom_id: []const u8,
    default: ?u24 = null,
    required: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: ColorPicker) Error!void {
        try validateCustomId(self.custom_id);
    }

    pub fn writeJson(self: ColorPicker, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":28,\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        try writeId(self.id, writer);
        if (self.default) |color| try writer.print(",\"default\":{d}", .{color});
        if (self.required) |required| try writeBool("required", required, writer);
        try writer.writeAll("}");
    }
};

pub const TextInput = struct {
    custom_id: []const u8,
    style: TextInputStyle = .short,
    min_length: ?u16 = null,
    max_length: ?u16 = null,
    required: ?bool = null,
    value: ?[]const u8 = null,
    placeholder: ?[]const u8 = null,
    id: ?i64 = null,

    pub fn validate(self: TextInput) Error!void {
        try validateCustomId(self.custom_id);
        const min = self.min_length orelse 0;
        const max = self.max_length orelse 4000;
        if (min > max or max == 0 or max > 4000 or min > 4000) return error.InvalidLength;
        if (self.value) |value| {
            if (value.len > 4000) return error.InvalidValue;
        }
        if (self.placeholder) |placeholder| {
            if (placeholder.len > 100) return error.InvalidPlaceholder;
        }
    }

    pub fn writeJson(self: TextInput, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":4");
        try writeId(self.id, writer);
        try writer.writeAll(",\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        try writer.print(",\"style\":{d}", .{@backingInt(self.style)});
        if (self.min_length) |value| try writer.print(",\"min_length\":{d}", .{value});
        if (self.max_length) |value| try writer.print(",\"max_length\":{d}", .{value});
        if (self.required) |value| try writeBool("required", value, writer);
        if (self.value) |value| {
            try writer.writeAll(",\"value\":");
            try std.json.Stringify.value(value, .{}, writer);
        }
        if (self.placeholder) |value| {
            try writer.writeAll(",\"placeholder\":");
            try std.json.Stringify.value(value, .{}, writer);
        }
        try writer.writeAll("}");
    }
};

pub const FileUpload = struct {
    custom_id: []const u8,
    min_values: ?u8 = null,
    max_values: ?u8 = null,
    required: ?bool = null,
    file_types: ?[]const []const u8 = null,
    id: ?i64 = null,

    pub fn validate(self: FileUpload) Error!void {
        try validateCustomId(self.custom_id);
        const min = self.min_values orelse 1;
        const max = self.max_values orelse 1;
        if (min > 10 or max == 0 or max > 10 or min > max) return error.InvalidFileCount;
        const required = self.required orelse true;
        if (required and min == 0) return error.InvalidFileCount;
        if (self.file_types) |types| {
            if (types.len > 10) return error.TooManyFileTypes;
            for (types) |kind| try validateFileType(kind);
        }
    }

    pub fn writeJson(self: FileUpload, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":19");
        try writeId(self.id, writer);
        try writer.writeAll(",\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        if (self.min_values) |value| try writer.print(",\"min_values\":{d}", .{value});
        if (self.max_values) |value| try writer.print(",\"max_values\":{d}", .{value});
        if (self.required) |value| try writeBool("required", value, writer);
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

pub const Choice = struct {
    value: []const u8,
    label: []const u8,
    description: ?[]const u8 = null,
    default: ?bool = null,

    pub fn validate(self: Choice) Error!void {
        if (self.value.len == 0 or self.value.len > 100) return error.InvalidOption;
        if (self.label.len == 0 or self.label.len > 100) return error.InvalidOption;
        if (self.description) |description| {
            if (description.len > 100) return error.InvalidDescription;
        }
    }

    fn writeJson(self: Choice, writer: anytype) !void {
        try writer.writeAll("{\"value\":");
        try std.json.Stringify.value(self.value, .{}, writer);
        try writer.writeAll(",\"label\":");
        try std.json.Stringify.value(self.label, .{}, writer);
        if (self.description) |description| {
            try writer.writeAll(",\"description\":");
            try std.json.Stringify.value(description, .{}, writer);
        }
        if (self.default) |value| try writeBool("default", value, writer);
        try writer.writeAll("}");
    }
};

pub const RadioGroup = struct {
    custom_id: []const u8,
    options: []const Choice,
    required: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: RadioGroup) Error!void {
        try validateCustomId(self.custom_id);
        if (self.options.len < 2) return error.EmptyOptions;
        if (self.options.len > 10) return error.TooManyOptions;
        var defaults: usize = 0;
        for (self.options, 0..) |option, index| {
            try option.validate();
            if (option.default orelse false) defaults += 1;
            for (self.options[0..index]) |previous| {
                if (std.mem.eql(u8, previous.value, option.value)) return error.DuplicateOption;
            }
        }
        if (defaults > 1) return error.TooManyDefaults;
    }

    pub fn writeJson(self: RadioGroup, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":21");
        try writeId(self.id, writer);
        try writer.writeAll(",\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        try writer.writeAll(",\"options\":[");
        for (self.options, 0..) |option, index| {
            if (index != 0) try writer.writeAll(",");
            try option.writeJson(writer);
        }
        try writer.writeAll("]");
        if (self.required) |value| try writeBool("required", value, writer);
        try writer.writeAll("}");
    }
};

pub const CheckboxGroup = struct {
    custom_id: []const u8,
    options: []const Choice,
    min_values: ?u8 = null,
    max_values: ?u8 = null,
    required: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: CheckboxGroup) Error!void {
        try validateCustomId(self.custom_id);
        if (self.options.len == 0) return error.EmptyOptions;
        if (self.options.len > 10) return error.TooManyOptions;
        const min = self.min_values orelse 1;
        const max = self.max_values orelse @as(u8, @intCast(self.options.len));
        if (min > 10 or max == 0 or max > 10 or min > max) return error.InvalidLength;
        const required = self.required orelse true;
        if (required and min == 0) return error.InvalidLength;
        var defaults: usize = 0;
        for (self.options, 0..) |option, index| {
            try option.validate();
            if (option.default orelse false) defaults += 1;
            for (self.options[0..index]) |previous| {
                if (std.mem.eql(u8, previous.value, option.value)) return error.DuplicateOption;
            }
        }
        if (defaults > @as(usize, max)) return error.TooManyDefaults;
    }

    pub fn writeJson(self: CheckboxGroup, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":22");
        try writeId(self.id, writer);
        try writer.writeAll(",\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        try writer.writeAll(",\"options\":[");
        for (self.options, 0..) |option, index| {
            if (index != 0) try writer.writeAll(",");
            try option.writeJson(writer);
        }
        try writer.writeAll("]");
        if (self.min_values) |value| try writer.print(",\"min_values\":{d}", .{value});
        if (self.max_values) |value| try writer.print(",\"max_values\":{d}", .{value});
        if (self.required) |value| try writeBool("required", value, writer);
        try writer.writeAll("}");
    }
};

pub const Checkbox = struct {
    custom_id: []const u8,
    default: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: Checkbox) Error!void {
        try validateCustomId(self.custom_id);
    }

    pub fn writeJson(self: Checkbox, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":23");
        try writeId(self.id, writer);
        try writer.writeAll(",\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        if (self.default) |value| try writeBool("default", value, writer);
        try writer.writeAll("}");
    }
};

/// Modal selects add the modal-only `required` field without changing message
/// serialization.
pub const Select = struct {
    component: legacy.Select,
    required: ?bool = null,

    pub fn validate(self: Select) Error!void {
        try self.component.validate();
    }

    pub fn customId(self: Select) []const u8 {
        return self.component.custom_id;
    }

    pub fn componentType(self: Select) u8 {
        return switch (self.component.kind) {
            .string => 3,
            .user => 5,
            .role => 6,
            .mentionable => 7,
            .channel => 8,
        };
    }

    pub fn writeJson(self: Select, writer: anytype) !void {
        try self.component.writeJsonWith(writer, self.required);
    }
};

/// Label children are modal-only; message layouts are not representable.
pub const LabelChild = union(enum) {
    color_picker: ColorPicker,
    text_input: TextInput,
    select: Select,
    file_upload: FileUpload,
    radio_group: RadioGroup,
    checkbox_group: CheckboxGroup,
    checkbox: Checkbox,

    pub fn validate(self: LabelChild) Error!void {
        switch (self) {
            .color_picker => |value| try value.validate(),
            .text_input => |value| try value.validate(),
            .select => |value| try value.validate(),
            .file_upload => |value| try value.validate(),
            .radio_group => |value| try value.validate(),
            .checkbox_group => |value| try value.validate(),
            .checkbox => |value| try value.validate(),
        }
    }

    pub fn customId(self: LabelChild) []const u8 {
        return switch (self) {
            .color_picker => |value| value.custom_id,
            .text_input => |value| value.custom_id,
            .select => |value| value.customId(),
            .file_upload => |value| value.custom_id,
            .radio_group => |value| value.custom_id,
            .checkbox_group => |value| value.custom_id,
            .checkbox => |value| value.custom_id,
        };
    }

    pub fn componentType(self: LabelChild) u8 {
        return switch (self) {
            .color_picker => 28,
            .text_input => 4,
            .select => |value| value.componentType(),
            .file_upload => 19,
            .radio_group => 21,
            .checkbox_group => 22,
            .checkbox => 23,
        };
    }

    pub fn writeJson(self: LabelChild, writer: anytype) !void {
        switch (self) {
            .color_picker => |value| try value.writeJson(writer),
            .text_input => |value| try value.writeJson(writer),
            .select => |value| try value.writeJson(writer),
            .file_upload => |value| try value.writeJson(writer),
            .radio_group => |value| try value.writeJson(writer),
            .checkbox_group => |value| try value.writeJson(writer),
            .checkbox => |value| try value.writeJson(writer),
        }
    }
};

pub const Label = struct {
    label: []const u8,
    component: LabelChild,
    description: ?[]const u8 = null,
    id: ?i64 = null,

    pub fn validate(self: Label) Error!void {
        if (self.label.len == 0 or self.label.len > 45) return error.InvalidLabel;
        if (self.description) |description| {
            if (description.len > 100) return error.InvalidDescription;
        }
        try self.component.validate();
    }

    pub fn writeJson(self: Label, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":18");
        try writeId(self.id, writer);
        try writer.writeAll(",\"label\":");
        try std.json.Stringify.value(self.label, .{}, writer);
        if (self.description) |description| {
            try writer.writeAll(",\"description\":");
            try std.json.Stringify.value(description, .{}, writer);
        }
        try writer.writeAll(",\"component\":");
        try self.component.writeJson(writer);
        try writer.writeAll("}");
    }
};

pub const Modal = struct {
    custom_id: []const u8,
    title: []const u8,
    components: []const Label,

    pub fn validate(self: Modal) Error!void {
        try validateCustomId(self.custom_id);
        if (self.title.len == 0 or self.title.len > 45) return error.InvalidTitle;
        if (self.components.len == 0 or self.components.len > 5) return error.InvalidComponentCount;
        for (self.components, 0..) |label, index| {
            try label.validate();
            for (self.components[0..index]) |previous| {
                if (std.mem.eql(u8, previous.component.customId(), label.component.customId())) {
                    return error.DuplicateOption;
                }
            }
        }
    }

    pub fn writeJson(self: Modal, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"custom_id\":");
        try std.json.Stringify.value(self.custom_id, .{}, writer);
        try writer.writeAll(",\"title\":");
        try std.json.Stringify.value(self.title, .{}, writer);
        try writer.writeAll(",\"components\":[");
        for (self.components, 0..) |label, index| {
            if (index != 0) try writer.writeAll(",");
            try label.writeJson(writer);
        }
        try writer.writeAll("]}");
    }
};

/// One submitted value. JSON `value` is a string for text/radio and a boolean
/// for checkboxes, so both forms are kept distinct from absence.
pub const Value = union(enum) {
    absent,
    text: []const u8,
    boolean: bool,
    null,
    color: u24,

    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !Value {
        const raw = try std.json.innerParse(std.json.Value, allocator, source, options);
        return switch (raw) {
            .null => .null,
            .string => |text| .{ .text = text },
            .bool => |value| .{ .boolean = value },
            .integer => |value| if (value >= 0 and value <= 0xFFFFFF) .{ .color = @intCast(value) } else error.UnexpectedToken,
            else => error.UnexpectedToken,
        };
    }
};

/// One submitted component from a MODAL_SUBMIT payload. Exactly the fields the
/// documented response structure allows are read; absent is distinct from false.
pub const Incoming = struct {
    component_type: u8,
    custom_id: []const u8,
    id: ?i64 = null,
    value: Value = .absent,
    values: ?[]const []const u8 = null,

    /// Accepts a direct submitted component or the single Label wrapper.
    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !Incoming {
        const Leaf = struct {
            type: u8,
            custom_id: []const u8,
            id: ?i64 = null,
            value: Value = .absent,
            values: ?[]const []const u8 = null,
        };
        const Wire = struct {
            type: u8,
            custom_id: ?[]const u8 = null,
            id: ?i64 = null,
            value: Value = .absent,
            values: ?[]const []const u8 = null,
            component: ?Leaf = null,
        };
        const wire = try std.json.innerParse(Wire, allocator, source, options);
        const leaf: Leaf = if (wire.type == 18) wire.component orelse return error.MissingField else .{
            .type = wire.type,
            .custom_id = wire.custom_id orelse return error.MissingField,
            .id = wire.id,
            .value = wire.value,
            .values = wire.values,
        };
        return .{ .component_type = leaf.type, .custom_id = leaf.custom_id, .id = leaf.id, .value = leaf.value, .values = leaf.values };
    }
};

pub const Resolved = union(enum) {
    color: ?u24,
    text: []const u8,
    selection: []const []const u8,
    uploads: []const []const u8,
    radio: ?[]const u8,
    checked: bool,
};

pub const Submission = struct {
    custom_id: []const u8,
    components: []const Incoming,

    /// Resolves one label against the submitted records. Unknown custom ids fail
    /// closed; required components must be present.
    pub fn resolve(self: Submission, child: LabelChild, known_attachments: []const u64) Error!Resolved {
        try child.validate();
        var matches: usize = 0;
        for (self.components) |record| {
            if (std.mem.eql(u8, record.custom_id, child.customId())) matches += 1;
        }
        if (matches > 1) return error.DuplicateOption;
        const incoming = self.find(child.customId()) orelse {
            if (isRequired(child)) return error.RequiredMissing;
            return switch (child) {
                .color_picker => .{ .color = null },
                .checkbox => error.RequiredMissing,
                .radio_group => .{ .radio = null },
                .text_input => .{ .text = "" },
                .select, .file_upload, .checkbox_group => .{ .selection = &.{} },
            };
        };
        if (incoming.component_type != child.componentType()) return error.UnknownCustomId;

        return switch (child) {
            .color_picker => |picker| switch (incoming.value) {
                .color => |color| .{ .color = color },
                .null => if (picker.required orelse true) error.RequiredMissing else .{ .color = null },
                else => error.MissingValue,
            },
            .text_input => |input| try resolveText(input, incoming),
            .select => |select| try resolveSelect(select, incoming),
            .file_upload => |upload| try resolveUpload(upload, incoming, known_attachments),
            .radio_group => |group| try resolveRadio(group, incoming),
            .checkbox_group => |group| try resolveCheckboxGroup(group, incoming),
            .checkbox => .{ .checked = try resolveCheckbox(incoming) },
        };
    }

    fn find(self: Submission, custom_id: []const u8) ?Incoming {
        for (self.components) |incoming| {
            if (std.mem.eql(u8, incoming.custom_id, custom_id)) return incoming;
        }
        return null;
    }
};

fn isRequired(child: LabelChild) bool {
    return switch (child) {
        .color_picker => |value| value.required orelse true,
        .text_input => |value| value.required orelse true,
        .select => |value| value.required orelse true,
        .file_upload => |value| value.required orelse true,
        .radio_group => |value| value.required orelse true,
        .checkbox_group => |value| value.required orelse true,
        .checkbox => false,
    };
}

fn resolveCheckbox(incoming: Incoming) Error!bool {
    return switch (incoming.value) {
        .boolean => |value| value,
        else => error.MissingValue,
    };
}

fn resolveText(input: TextInput, incoming: Incoming) Error!Resolved {
    const text = switch (incoming.value) {
        .text => |value| value,
        else => return error.MissingValue,
    };
    const min = input.min_length orelse 0;
    const max = input.max_length orelse 4000;
    if (text.len < min or text.len > max) return error.InvalidLength;
    if ((input.required orelse true) and text.len == 0) return error.RequiredMissing;
    return .{ .text = text };
}

fn resolveSelect(select: Select, incoming: Incoming) Error!Resolved {
    const min = select.component.min_values orelse 0;
    const max = select.component.max_values orelse 1;
    const values = incoming.values orelse {
        if (min == 0 and !(select.required orelse true)) return .{ .selection = &.{} };
        return error.MissingValue;
    };
    if (values.len < min or values.len > max) return error.InvalidLength;
    if (select.component.kind == .string) {
        const options = select.component.options orelse return error.EmptyOptions;
        for (values) |value| {
            if (!hasOption(options, value)) return error.UnknownOption;
        }
    }
    return .{ .selection = values };
}

fn resolveUpload(upload: FileUpload, incoming: Incoming, known: []const u64) Error!Resolved {
    const values = incoming.values orelse return error.MissingValue;
    const min = upload.min_values orelse 1;
    const max = upload.max_values orelse 1;
    if (values.len == 0) {
        if (upload.required orelse true) return error.RequiredMissing;
        return .{ .uploads = &.{} };
    }
    if (values.len < min or values.len > max) return error.InvalidFileCount;
    for (values) |value| {
        var found = false;
        for (known) |id| {
            var buffer: [20]u8 = undefined;
            const text = std.fmt.bufPrint(&buffer, "{d}", .{id}) catch return error.UnknownAttachment;
            if (std.mem.eql(u8, text, value)) {
                found = true;
                break;
            }
        }
        if (!found) return error.UnknownAttachment;
    }
    return .{ .uploads = values };
}

fn resolveRadio(group: RadioGroup, incoming: Incoming) Error!Resolved {
    const value: ?[]const u8 = switch (incoming.value) {
        .text => |selected| selected,
        .absent => null,
        else => return error.MissingValue,
    };
    if (value) |selected| {
        var found = false;
        for (group.options) |option| {
            if (std.mem.eql(u8, option.value, selected)) {
                found = true;
                break;
            }
        }
        if (!found) return error.UnknownOption;
    } else if (group.required orelse true) {
        return error.RequiredMissing;
    }
    return .{ .radio = value };
}

fn resolveCheckboxGroup(group: CheckboxGroup, incoming: Incoming) Error!Resolved {
    const values = incoming.values orelse return error.MissingValue;
    const min = group.min_values orelse 1;
    const max = group.max_values orelse @as(u8, @intCast(group.options.len));
    if (values.len < min or values.len > max) return error.InvalidLength;
    if (values.len == 0 and (group.required orelse true)) return error.RequiredMissing;
    for (values) |value| {
        var found = false;
        for (group.options) |option| {
            if (std.mem.eql(u8, option.value, value)) {
                found = true;
                break;
            }
        }
        if (!found) return error.UnknownOption;
    }
    return .{ .selection = values };
}

test "color picker distinguishes absent null black and white and parses labels" {
    const picker = LabelChild{ .color_picker = .{ .custom_id = "color", .required = false } };
    for ([_][]const u8{
        "{\"type\":28,\"custom_id\":\"color\"}",
        "{\"type\":28,\"custom_id\":\"color\",\"value\":null}",
        "{\"type\":18,\"component\":{\"type\":28,\"custom_id\":\"color\",\"value\":0}}",
        "{\"type\":28,\"custom_id\":\"color\",\"value\":16777215}",
    }, 0..) |bytes, index| {
        var parsed = try std.json.parseFromSlice(Incoming, std.testing.allocator, bytes, .{});
        defer parsed.deinit();
        const submission = Submission{ .custom_id = "form", .components = &.{parsed.value} };
        if (index == 0) {
            try std.testing.expect(parsed.value.value == .absent);
            try std.testing.expectError(error.MissingValue, submission.resolve(picker, &.{}));
        } else {
            const result = try submission.resolve(picker, &.{});
            try std.testing.expectEqual(([_]?u24{ null, null, 0, 0xFFFFFF })[index], result.color);
        }
    }
    for ([_][]const u8{ "-1", "16777216", "1.5", "[]", "{}" }) |bad| {
        try std.testing.expectError(error.UnexpectedToken, std.json.parseFromSlice(Value, std.testing.allocator, bad, .{}));
    }
    const required = LabelChild{ .color_picker = .{ .custom_id = "color" } };
    const empty = [_]Incoming{.{ .component_type = 28, .custom_id = "color", .value = .null }};
    try std.testing.expectError(error.RequiredMissing, (Submission{ .custom_id = "form", .components = &empty }).resolve(required, &.{}));
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try picker.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "default") == null);
    writer.end = 0;
    try (ColorPicker{ .custom_id = "color", .default = 0 }).writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"default\":0") != null);
}

fn hasOption(options: []const legacy.SelectOption, value: []const u8) bool {
    for (options) |option| {
        if (std.mem.eql(u8, option.value, value)) return true;
    }
    return false;
}

fn validateCustomId(custom_id: []const u8) Error!void {
    if (custom_id.len == 0 or custom_id.len > 100) return error.InvalidCustomId;
    for (custom_id) |c| {
        if (c < 0x21 or c == 0x7f) return error.InvalidCustomId;
    }
}

fn validateFileType(kind: []const u8) Error!void {
    if (std.mem.eql(u8, kind, "image") or std.mem.eql(u8, kind, "video") or std.mem.eql(u8, kind, "audio")) return;
    if (kind.len < 2 or kind.len > 16 or kind[0] != '.') return error.InvalidFileType;
    for (kind[1..]) |c| {
        if (!std.ascii.isAlphanumeric(c)) return error.InvalidFileType;
    }
}

fn writeId(id: ?i64, writer: anytype) !void {
    if (id) |value| try writer.print(",\"id\":{d}", .{value});
}

fn writeBool(name: []const u8, value: bool, writer: anytype) !void {
    try writer.print(",\"{s}\":{s}", .{ name, if (value) "true" else "false" });
}

test "text input bounds and styles" {
    try (TextInput{ .custom_id = "name" }).validate();
    try (TextInput{
        .custom_id = "bio",
        .style = .paragraph,
        .min_length = 1,
        .max_length = 4000,
        .placeholder = "Tell us",
    }).validate();
    try std.testing.expectError(error.InvalidLength, (TextInput{
        .custom_id = "x",
        .min_length = 10,
        .max_length = 5,
    }).validate());
    try std.testing.expectError(error.InvalidLength, (TextInput{
        .custom_id = "x",
        .max_length = 4001,
    }).validate());
    try std.testing.expectError(error.InvalidCustomId, (TextInput{ .custom_id = "" }).validate());
}

test "file upload enforces documented counts and filter forms" {
    try (FileUpload{ .custom_id = "f" }).validate();
    try (FileUpload{
        .custom_id = "f",
        .min_values = 0,
        .required = false,
        .max_values = 10,
        .file_types = &.{ "image", "audio", ".pdf" },
    }).validate();
    try std.testing.expectError(error.InvalidFileCount, (FileUpload{
        .custom_id = "f",
        .min_values = 0,
    }).validate());
    try std.testing.expectError(error.InvalidFileCount, (FileUpload{
        .custom_id = "f",
        .max_values = 11,
    }).validate());
    try std.testing.expectError(error.InvalidFileType, (FileUpload{
        .custom_id = "f",
        .file_types = &.{"pdf"},
    }).validate());
    try std.testing.expectError(error.TooManyFileTypes, (FileUpload{
        .custom_id = "f",
        .file_types = &.{ ".a", ".b", ".c", ".d", ".e", ".f", ".g", ".h", ".i", ".j", ".k" },
    }).validate());
}

test "radio group needs 2-10 unique options and one default" {
    const options = [_]Choice{
        .{ .value = "a", .label = "A" },
        .{ .value = "b", .label = "B", .default = true },
    };
    try (RadioGroup{ .custom_id = "r", .options = &options }).validate();

    const one = [_]Choice{.{ .value = "a", .label = "A" }};
    try std.testing.expectError(error.EmptyOptions, (RadioGroup{ .custom_id = "r", .options = &one }).validate());

    const duplicate = [_]Choice{
        .{ .value = "a", .label = "A" },
        .{ .value = "a", .label = "B" },
    };
    try std.testing.expectError(error.DuplicateOption, (RadioGroup{ .custom_id = "r", .options = &duplicate }).validate());

    const two_defaults = [_]Choice{
        .{ .value = "a", .label = "A", .default = true },
        .{ .value = "b", .label = "B", .default = true },
    };
    try std.testing.expectError(error.TooManyDefaults, (RadioGroup{ .custom_id = "r", .options = &two_defaults }).validate());
}

test "checkbox group defaults and required minimums" {
    const options = [_]Choice{
        .{ .value = "a", .label = "A" },
        .{ .value = "b", .label = "B" },
    };
    try (CheckboxGroup{ .custom_id = "c", .options = &options }).validate();
    try (CheckboxGroup{
        .custom_id = "c",
        .options = &options,
        .min_values = 0,
        .required = false,
        .max_values = 2,
    }).validate();
    try std.testing.expectError(error.InvalidLength, (CheckboxGroup{
        .custom_id = "c",
        .options = &options,
        .min_values = 0,
    }).validate());
    try std.testing.expectError(error.InvalidLength, (CheckboxGroup{
        .custom_id = "c",
        .options = &options,
        .min_values = 2,
        .max_values = 1,
    }).validate());
}

test "modal enforces 1-5 unique labels and title bounds" {
    const labels = [_]Label{
        .{ .label = "Name", .component = .{ .text_input = .{ .custom_id = "name" } } },
        .{ .label = "About", .component = .{ .checkbox = .{ .custom_id = "about" } } },
    };
    try (Modal{ .custom_id = "m", .title = "Form", .components = &labels }).validate();
    try std.testing.expectError(error.InvalidComponentCount, (Modal{
        .custom_id = "m",
        .title = "Form",
        .components = &.{},
    }).validate());
    try std.testing.expectError(error.InvalidTitle, (Modal{
        .custom_id = "m",
        .title = "",
        .components = &labels,
    }).validate());
    const duplicate = [_]Label{ labels[0], labels[0] };
    try std.testing.expectError(error.DuplicateOption, (Modal{
        .custom_id = "m",
        .title = "Form",
        .components = &duplicate,
    }).validate());
}

test "message-only layouts are not label children" {
    // ActionRow/Container are not members of LabelChild; this test documents the
    // compile-time guarantee by checking the accepted child types.
    const child = LabelChild{ .select = .{ .component = .{
        .kind = .string,
        .custom_id = "s",
        .options = &.{.{ .label = "L", .value = "v" }},
    } } };
    try child.validate();
    try std.testing.expectEqual(@as(u8, 3), child.componentType());
}

test "submitted values resolve against declared components" {
    const options = [_]Choice{
        .{ .value = "a", .label = "A" },
        .{ .value = "b", .label = "B" },
    };
    const radio = LabelChild{ .radio_group = .{ .custom_id = "pick", .options = &options } };
    const incoming = [_]Incoming{
        .{ .component_type = 21, .custom_id = "pick", .value = .{ .text = "b" } },
        .{ .component_type = 23, .custom_id = "flag", .value = .{ .boolean = false } },
    };
    const submission = Submission{ .custom_id = "m", .components = &incoming };
    const value = try submission.resolve(radio, &.{});
    try std.testing.expectEqualStrings("b", value.radio.?);

    const bad = [_]Incoming{.{ .component_type = 21, .custom_id = "pick", .value = .{ .text = "z" } }};
    try std.testing.expectError(error.UnknownOption, (Submission{
        .custom_id = "m",
        .components = &bad,
    }).resolve(radio, &.{}));
}

test "checkbox false is preserved and absence is rejected" {
    const checkbox = LabelChild{ .checkbox = .{ .custom_id = "flag" } };
    const present = [_]Incoming{.{ .component_type = 23, .custom_id = "flag", .value = .{ .boolean = false } }};
    const resolved = try (Submission{ .custom_id = "m", .components = &present }).resolve(checkbox, &.{});
    try std.testing.expectEqual(false, resolved.checked);

    const absent = [_]Incoming{.{ .component_type = 23, .custom_id = "flag" }};
    try std.testing.expectError(error.MissingValue, (Submission{
        .custom_id = "m",
        .components = &absent,
    }).resolve(checkbox, &.{}));
}

test "uploads must reference known attachments within bounds" {
    const upload = LabelChild{ .file_upload = .{ .custom_id = "files" } };
    const known = [_]u64{ 1, 2 };
    const good = [_]Incoming{.{ .component_type = 19, .custom_id = "files", .values = &.{"2"} }};
    const resolved = try (Submission{ .custom_id = "m", .components = &good }).resolve(upload, &known);
    try std.testing.expectEqualStrings("2", resolved.uploads[0]);

    const unknown = [_]Incoming{.{ .component_type = 19, .custom_id = "files", .values = &.{"9"} }};
    try std.testing.expectError(error.UnknownAttachment, (Submission{
        .custom_id = "m",
        .components = &unknown,
    }).resolve(upload, &known));

    const missing = [_]Incoming{.{ .component_type = 19, .custom_id = "files", .values = &.{} }};
    try std.testing.expectError(error.RequiredMissing, (Submission{
        .custom_id = "m",
        .components = &missing,
    }).resolve(upload, &.{}));
}

test "required text and unknown custom ids fail closed" {
    const text = LabelChild{ .text_input = .{ .custom_id = "name" } };
    try std.testing.expectError(error.RequiredMissing, (Submission{ .custom_id = "m", .components = &.{} }).resolve(text, &.{}));

    const wrong = [_]Incoming{.{ .component_type = 4, .custom_id = "other", .value = .{ .text = "x" } }};
    try std.testing.expectError(error.RequiredMissing, (Submission{
        .custom_id = "m",
        .components = &wrong,
    }).resolve(text, &.{}));

    const correct = [_]Incoming{.{ .component_type = 4, .custom_id = "name", .value = .{ .text = "" } }};
    try std.testing.expectError(error.RequiredMissing, (Submission{
        .custom_id = "m",
        .components = &correct,
    }).resolve(text, &.{}));
}
