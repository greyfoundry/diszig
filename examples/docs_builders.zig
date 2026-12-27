//! Compile-checked builder example for `docs/builders.mdx`.

const std = @import("std");
const diszig = @import("diszig");

pub fn buildMessage() !void {
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);

    const message = diszig.builders.Message{
        .content = .{ .value = "Build **complete**" },
        .embeds = &.{
            .{
                .title = "Status",
                .description = "All checks passed",
                .color = 0x6D28D9,
                .fields = &.{.{ .name = "Duration", .value = "1.2 s" }},
            },
        },
        .allowed_mentions = .{},
    };
    try message.writeJson(&writer);

    std.debug.print("{s}\n", .{writer.buffered()});
}

pub fn main() void {
    std.mem.doNotOptimizeAway(&buildMessage);
    std.mem.doNotOptimizeAway(&buildComponents);
    std.mem.doNotOptimizeAway(&buildWebsitePreview);
    std.debug.print("builder example compiles\n", .{});
}

pub fn buildComponents() !void {
    const builders = diszig.builders;
    const menu = builders.legacy.OverflowMenu{ .groups = &.{.{ .components = &.{
        .{ .label = "Details", .custom_id = "details" },
        .{ .label = "Documentation", .style = .link, .url = "https://docs.discord.com" },
    } }} };
    const message = builders.Message{
        .flags = builders.v2.is_components_v2,
        .components = &.{.{ .collapsible = .{ .items = &.{.{
            .label = "Actions",
            .components = &.{.{ .action_row = .{ .mixed = &.{.{ .overflow_menu = menu }} } }},
        }} } }},
    };
    var buffer: [2048]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try message.writeJson(&writer);
    const modal = builders.modal.Modal{
        .custom_id = "theme",
        .title = "Theme",
        .components = &.{.{ .label = "Accent", .component = .{ .color_picker = .{
            .custom_id = "accent",
            .default = 0x5865F2,
            .required = false,
        } } }},
    };
    writer = std.Io.Writer.fixed(&buffer);
    try modal.writeJson(&writer);
}

pub fn buildWebsitePreview() !void {
    const preview = diszig.builders.ComponentEmbed{ .component = .{ .components = &.{
        .{ .text = .{ .content = "# Release notes" } },
        .{ .action_row = .{ .buttons = &.{.{
            .style = .link,
            .label = "Documentation",
            .url = "https://github.com/greyfoundry/diszig",
        }} } },
    } } };
    var buffer: [3000]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try preview.writeJson(&writer);
}
