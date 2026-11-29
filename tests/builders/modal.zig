//! Modal component builder and submission contracts.

const std = @import("std");
const diszig = @import("diszig");
const modal = diszig.builders.modal;
const legacy = diszig.builders.legacy;

test "modal serializes labels with text, select and checkbox children" {
    const labels = [_]modal.Label{
        .{ .label = "Name", .component = .{ .text_input = .{ .custom_id = "name", .max_length = 100 } } },
        .{
            .label = "Role",
            .component = .{ .select = .{ .component = .{
                .kind = .user,
                .custom_id = "role",
                .max_values = 1,
            } } },
        },
        .{ .label = "Updates", .component = .{ .checkbox = .{ .custom_id = "updates", .default = true } } },
    };
    const form = modal.Modal{ .custom_id = "form", .title = "Profile", .components = &labels };

    var buffer: [2048]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try form.writeJson(&writer);
    try std.testing.expect(std.mem.startsWith(u8, writer.buffered(), "{\"custom_id\":\"form\""));
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":18") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":4") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":5") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"default\":true") != null);
}

test "modal rejects out-of-context and out-of-bounds components" {
    try std.testing.expectError(
        error.InvalidLength,
        (modal.TextInput{ .custom_id = "t", .min_length = 5, .max_length = 2 }).validate(),
    );
    try std.testing.expectError(
        error.InvalidFileCount,
        (modal.FileUpload{ .custom_id = "f", .min_values = 0 }).validate(),
    );
    const long_label: [46]u8 = @splat('x');
    try std.testing.expectError(
        error.InvalidLabel,
        (modal.Label{ .label = &long_label, .component = .{ .checkbox = .{ .custom_id = "c" } } }).validate(),
    );

    const labels = [_]modal.Label{
        .{ .label = "A", .component = .{ .checkbox = .{ .custom_id = "a" } } },
    };
    try std.testing.expectError(
        error.InvalidComponentCount,
        (modal.Modal{ .custom_id = "m", .title = "T", .components = &.{ labels[0], labels[0], labels[0], labels[0], labels[0], labels[0] } }).validate(),
    );
}

test "submission resolves radio and checkbox values" {
    const options = [_]modal.Choice{
        .{ .value = "warrior", .label = "Warrior" },
        .{ .value = "rogue", .label = "Rogue" },
    };
    const radio = modal.LabelChild{ .radio_group = .{ .custom_id = "class", .options = &options } };
    const incoming = [_]modal.Incoming{
        .{ .component_type = 21, .custom_id = "class", .value = .{ .text = "rogue" } },
        .{ .component_type = 23, .custom_id = "flag", .value = .{ .boolean = false } },
    };
    const submission = modal.Submission{ .custom_id = "m", .components = &incoming };

    const value = try submission.resolve(radio, &.{});
    try std.testing.expectEqualStrings("rogue", value.radio.?);

    const checkbox = modal.LabelChild{ .checkbox = .{ .custom_id = "flag" } };
    const checked = try submission.resolve(checkbox, &.{});
    try std.testing.expectEqual(false, checked.checked);
}

test "submission rejects unknown options and attachments" {
    const options = [_]modal.Choice{
        .{ .value = "a", .label = "A" },
        .{ .value = "b", .label = "B" },
    };
    const group = modal.LabelChild{ .radio_group = .{ .custom_id = "pick", .options = &options } };
    const bad = [_]modal.Incoming{.{ .component_type = 21, .custom_id = "pick", .value = .{ .text = "z" } }};
    try std.testing.expectError(
        error.UnknownOption,
        (modal.Submission{ .custom_id = "m", .components = &bad }).resolve(group, &.{}),
    );

    const upload = modal.LabelChild{ .file_upload = .{ .custom_id = "files", .max_values = 2 } };
    const foreign = [_]modal.Incoming{.{ .component_type = 19, .custom_id = "files", .values = &.{"42"} }};
    try std.testing.expectError(
        error.UnknownAttachment,
        (modal.Submission{ .custom_id = "m", .components = &foreign }).resolve(upload, &.{1}),
    );
}

test "select required is modal-only" {
    const options = [_]legacy.SelectOption{.{ .label = "One", .value = "1" }};
    const select = modal.LabelChild{ .select = .{ .component = .{
        .kind = .string,
        .custom_id = "pick",
        .options = &options,
    }, .required = false } };

    var modal_buffer: [512]u8 = undefined;
    var modal_writer = std.Io.Writer.fixed(&modal_buffer);
    try select.writeJson(&modal_writer);
    try std.testing.expect(std.mem.indexOf(u8, modal_writer.buffered(), "\"required\":false") != null);

    var message_buffer: [512]u8 = undefined;
    var message_writer = std.Io.Writer.fixed(&message_buffer);
    try select.select.component.writeJson(&message_writer);
    try std.testing.expect(std.mem.indexOf(u8, message_writer.buffered(), "required") == null);

    const incoming = [_]modal.Incoming{.{ .component_type = 3, .custom_id = "pick", .values = &.{} }};
    const resolved = try (modal.Submission{ .custom_id = "m", .components = &incoming }).resolve(select, &.{});
    try std.testing.expectEqual(@as(usize, 0), resolved.selection.len);
}

test "select resolution validates string options" {
    const options = [_]legacy.SelectOption{
        .{ .label = "One", .value = "1" },
        .{ .label = "Two", .value = "2" },
    };
    const select = modal.LabelChild{ .select = .{ .component = .{
        .kind = .string,
        .custom_id = "pick",
        .options = &options,
        .max_values = 2,
    } } };
    const incoming = [_]modal.Incoming{.{ .component_type = 3, .custom_id = "pick", .values = &.{ "2", "1" } }};
    const resolved = try (modal.Submission{ .custom_id = "m", .components = &incoming }).resolve(select, &.{});
    try std.testing.expectEqual(@as(usize, 2), resolved.selection.len);

    const bad = [_]modal.Incoming{.{ .component_type = 3, .custom_id = "pick", .values = &.{"3"} }};
    try std.testing.expectError(
        error.UnknownOption,
        (modal.Submission{ .custom_id = "m", .components = &bad }).resolve(select, &.{}),
    );
}
