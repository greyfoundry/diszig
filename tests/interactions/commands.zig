//! Application command definition contracts.

const std = @import("std");
const diszig = @import("diszig");
const commands = diszig.interactions.commands;

test "slash command serializes choices and localization" {
    const localizations = [_]commands.Localization{.{ .locale = .fr, .value = "choisir" }};
    const choices = [_]commands.Choice{
        .{ .name = "One", .value = .{ .string = "1" } },
        .{ .name = "Two", .value = .{ .string = "2" } },
    };
    const options = [_]commands.Option{.{
        .type = .string,
        .name = "pick",
        .description = "Pick one",
        .choices = &choices,
    }};
    const command = commands.Command{
        .name = "choose",
        .name_localizations = &localizations,
        .description = "Choose an option",
        .options = &options,
    };

    var buffer: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try command.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"name_localizations\":{\"fr\":\"choisir\"}") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"value\":\"2\"") != null);
}

test "invalid option combinations are rejected" {
    const choices = [_]commands.Choice{.{ .name = "One", .value = .{ .integer = 1 } }};
    try std.testing.expectError(
        error.InvalidChoice,
        (commands.Option{
            .type = .string,
            .name = "pick",
            .description = "Pick",
            .choices = &choices,
        }).validate(0),
    );

    const optional = commands.Option{ .type = .string, .name = "a", .description = "A" };
    const required = commands.Option{ .type = .string, .name = "b", .description = "B", .required = true };
    try std.testing.expectError(
        error.RequiredAfterOptional,
        (commands.Command{
            .name = "run",
            .description = "Run",
            .options = &.{ optional, required },
        }).validate(),
    );
}

test "user commands are distinct from slash commands" {
    try (commands.Command{ .type = .user, .name = "Inspect User", .description = "" }).validate();
    try std.testing.expectError(
        error.OptionsNotAllowed,
        (commands.Command{
            .type = .user,
            .name = "Inspect User",
            .description = "",
            .options = &.{.{ .type = .string, .name = "x", .description = "X" }},
        }).validate(),
    );
}

test "locale and permission payload contracts" {
    try std.testing.expectEqual(commands.Locale.pt_br, try commands.Locale.parse("pt-BR"));
    try std.testing.expectError(error.InvalidLocalization, commands.Locale.parse("en"));

    const id = try diszig.Snowflake.parse("123");
    const payload = commands.PermissionsPayload{ .permissions = &.{
        .{ .id = id, .type = .role, .permission = false },
    } };
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try payload.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"permission\":false") != null);
}

test "subcommand groups nest one level and required ordering applies to parameters" {
    const parameter = commands.Option{ .type = .integer, .name = "count", .description = "Count" };
    const subcommand = commands.Option{
        .type = .sub_command,
        .name = "search",
        .description = "Search",
        .options = &.{parameter},
    };
    const group = commands.Option{
        .type = .sub_command_group,
        .name = "admin",
        .description = "Admin",
        .options = &.{subcommand},
    };
    try (commands.Command{
        .name = "tool",
        .description = "Tool",
        .options = &.{group},
    }).validate();

    const nested = commands.Option{
        .type = .sub_command_group,
        .name = "deep",
        .description = "Deep",
        .options = &.{group},
    };
    try std.testing.expectError(
        error.InvalidNesting,
        (commands.Command{
            .name = "tool",
            .description = "Tool",
            .options = &.{nested},
        }).validate(),
    );
}
