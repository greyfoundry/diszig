//! Deterministic differential reference dump for the P32.2 harness.
//!
//! Prints one canonical JSON object keyed by scenario name. The paired
//! `.local/review/parity-2026-12-02/differential/dump.mjs` script prints the
//! same scenarios with discord.js 14.28.1, and the comparator normalises key
//! order before comparing. No network request is made.

const std = @import("std");
const diszig = @import("diszig");

const builders = diszig.builders;
const commands = diszig.interactions.commands;
const permissions = diszig.protocol.permissions;
const Snowflake = diszig.Snowflake;
const Timestamp = diszig.Timestamp;

const TimestampStyle = builders.format.TimestampStyle;

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    const writer = &output.writer;

    try writer.writeByte('{');
    var first = true;

    try startScenario(writer, &first, "embed");
    try writeEmbed(writer);

    try startScenario(writer, &first, "legacy_action_row");
    try writeLegacyActionRow(writer);

    try startScenario(writer, &first, "modal");
    try writeModal(writer);

    try startScenario(writer, &first, "app_command");
    try writeCommand(writer);

    try startScenario(writer, &first, "allowed_mentions");
    try writeAllowedMentions(writer);

    try startScenario(writer, &first, "mention_formatting");
    try writeMentionFormatting(writer);

    try startScenario(writer, &first, "timestamp_formatting");
    try writeTimestampFormatting(writer);

    try startScenario(writer, &first, "timestamp_iso");
    try writeTimestampIso(writer);

    try startScenario(writer, &first, "permission_flags");
    try writePermissionFlags(writer);

    try startScenario(writer, &first, "permission_overwrite_order");
    try writePermissionOverwriteOrder(writer);

    try startScenario(writer, &first, "permission_admin");
    try writePermissionAdmin(writer);

    try writer.writeByte('}');
    try writer.writeByte('\n');

    try std.Io.File.stdout().writeStreamingAll(init.io, writer.buffered());
}

fn startScenario(writer: anytype, first: *bool, name: []const u8) !void {
    if (!first.*) try writer.writeByte(',');
    first.* = false;
    try std.json.Stringify.value(name, .{}, writer);
    try writer.writeByte(':');
}

fn writeEmbed(writer: anytype) !void {
    const value = builders.embed.Embed{
        .title = "Parity",
        .description = "Differential fixture",
        .fields = &.{
            .{ .name = "Inline", .value = "yes", .is_inline = true },
            .{ .name = "Plain", .value = "no" },
        },
        .footer = .{ .text = "footer", .icon_url = "https://example.com/icon.png" },
        .timestamp = "2024-01-02T03:04:05.000Z",
    };
    try value.writeJson(writer);
}

fn writeLegacyActionRow(writer: anytype) !void {
    const row = builders.legacy.ActionRow{ .buttons = &.{
        .{ .style = .primary, .label = "Go", .custom_id = "go" },
    } };
    try row.writeJson(writer);
}

fn writeModal(writer: anytype) !void {
    const labels = [_]builders.modal.Label{.{
        .label = "Reason",
        .description = "Why",
        .component = .{ .text_input = .{
            .custom_id = "reason",
            .style = .paragraph,
            .required = true,
            .max_length = 400,
            .placeholder = "Tell us",
        } },
    }};
    const value = builders.modal.Modal{
        .custom_id = "report",
        .title = "Report",
        .components = &labels,
    };
    try value.writeJson(writer);
}

fn writeCommand(writer: anytype) !void {
    const name_localizations = [_]commands.Localization{
        .{ .locale = .de, .value = "waehlen" },
    };
    const description_localizations = [_]commands.Localization{
        .{ .locale = .de, .value = "Waehle eine Option" },
    };
    const option_name_localizations = [_]commands.Localization{
        .{ .locale = .de, .value = "wahl" },
    };
    const choices = [_]commands.Choice{
        .{ .name = "One", .value = .{ .string = "1" } },
        .{ .name = "Two", .value = .{ .string = "2" } },
    };
    const options = [_]commands.Option{
        .{
            .type = .string,
            .name = "pick",
            .name_localizations = &option_name_localizations,
            .description = "Pick one",
            .required = true,
            .choices = &choices,
        },
        .{
            .type = .integer,
            .name = "count",
            .description = "How many",
            .min_value = .{ .integer = 1 },
            .max_value = .{ .integer = 10 },
        },
    };
    const contexts = [_]commands.ContextType{.guild};
    const integrations = [_]commands.IntegrationType{.guild_install};
    const value = commands.Command{
        .name = "choose",
        .name_localizations = &name_localizations,
        .description = "Choose an option",
        .description_localizations = &description_localizations,
        .options = &options,
        .default_member_permissions = permissions.Permissions.init(permissions.MANAGE_GUILD),
        .integration_types = &integrations,
        .contexts = &contexts,
    };
    try value.writeJson(writer);
}

fn writeAllowedMentions(writer: anytype) !void {
    const roles = [_]Snowflake{try Snowflake.parse("43")};
    const users = [_]Snowflake{try Snowflake.parse("42")};
    const value = builders.message.Message{
        .content = .{ .value = "hi <@42>" },
        .allowed_mentions = .{
            .parse = .{ .everyone = true, .users = true, .roles = true },
            .roles = &roles,
            .users = &users,
            .replied_user = true,
        },
    };
    try value.validate();
    try value.writeJson(writer);
}

fn writeMentionFormatting(writer: anytype) !void {
    const user = try Snowflake.parse("42");
    const role = try Snowflake.parse("43");
    const channel = try Snowflake.parse("44");

    var user_buffer: [32]u8 = undefined;
    var user_writer = std.Io.Writer.fixed(&user_buffer);
    try builders.format.writeUserMention(&user_writer, user);

    var role_buffer: [32]u8 = undefined;
    var role_writer = std.Io.Writer.fixed(&role_buffer);
    try builders.format.writeRoleMention(&role_writer, role);

    var channel_buffer: [32]u8 = undefined;
    var channel_writer = std.Io.Writer.fixed(&channel_buffer);
    try builders.format.writeChannelMention(&channel_writer, channel);

    var everyone_buffer: [16]u8 = undefined;
    var everyone_writer = std.Io.Writer.fixed(&everyone_buffer);
    try builders.message.writeMention(.everyone, &everyone_writer);

    var here_buffer: [16]u8 = undefined;
    var here_writer = std.Io.Writer.fixed(&here_buffer);
    try builders.message.writeMention(.here, &here_writer);

    try writer.writeByte('{');
    var first = true;
    try objectString(writer, &first, "user");
    try std.json.Stringify.value(user_writer.buffered(), .{}, writer);
    try objectString(writer, &first, "role");
    try std.json.Stringify.value(role_writer.buffered(), .{}, writer);
    try objectString(writer, &first, "channel");
    try std.json.Stringify.value(channel_writer.buffered(), .{}, writer);
    try objectString(writer, &first, "everyone");
    try std.json.Stringify.value(everyone_writer.buffered(), .{}, writer);
    try objectString(writer, &first, "here");
    try std.json.Stringify.value(here_writer.buffered(), .{}, writer);
    try writer.writeByte('}');
}

fn writeTimestampFormatting(writer: anytype) !void {
    const styles = [_]struct { key: []const u8, style: TimestampStyle }{
        .{ .key = "t", .style = .short_time },
        .{ .key = "T", .style = .long_time },
        .{ .key = "d", .style = .short_date },
        .{ .key = "D", .style = .long_date },
        .{ .key = "f", .style = .short_date_time },
        .{ .key = "F", .style = .long_date_time },
        .{ .key = "R", .style = .relative },
    };

    try writer.writeByte('{');
    var first = true;
    for (styles) |entry| {
        var buffer: [32]u8 = undefined;
        var buffer_writer = std.Io.Writer.fixed(&buffer);
        try builders.format.writeTimestamp(&buffer_writer, 1_700_000_000, entry.style);
        try objectString(writer, &first, entry.key);
        try std.json.Stringify.value(buffer_writer.buffered(), .{}, writer);
    }
    try writer.writeByte('}');
}

fn writeTimestampIso(writer: anytype) !void {
    const value = Timestamp.fromUnixMs(1_704_164_645_000);
    try writer.writeByte('"');
    try value.writeIso8601(writer);
    try writer.writeByte('"');
}

fn writePermissionFlags(writer: anytype) !void {
    const flags = [_]struct { key: []const u8, value: u64 }{
        .{ .key = "VIEW_CHANNEL", .value = permissions.VIEW_CHANNEL },
        .{ .key = "SEND_MESSAGES", .value = permissions.SEND_MESSAGES },
        .{ .key = "MANAGE_GUILD", .value = permissions.MANAGE_GUILD },
        .{ .key = "ADMINISTRATOR", .value = permissions.ADMINISTRATOR },
        .{ .key = "SEND_MESSAGES_IN_THREADS", .value = permissions.SEND_MESSAGES_IN_THREADS },
        .{ .key = "MODERATE_MEMBERS", .value = permissions.MODERATE_MEMBERS },
        .{ .key = "PIN_MESSAGES", .value = permissions.PIN_MESSAGES },
        .{ .key = "BYPASS_SLOWMODE", .value = permissions.BYPASS_SLOWMODE },
    };

    try writer.writeByte('{');
    var first = true;
    for (flags) |entry| {
        try objectString(writer, &first, entry.key);
        try writer.print("\"{d}\"", .{entry.value});
    }
    try writer.writeByte('}');
}

fn writePermissionOverwriteOrder(writer: anytype) !void {
    const base = permissions.Permissions.init(permissions.VIEW_CHANNEL | permissions.SEND_MESSAGES);
    const everyone = permissions.Overwrite{
        .deny = permissions.Permissions.init(permissions.VIEW_CHANNEL),
    };
    const roles = [_]permissions.Overwrite{.{
        .allow = permissions.Permissions.init(permissions.VIEW_CHANNEL | permissions.SEND_MESSAGES),
        .deny = permissions.Permissions.init(permissions.SEND_MESSAGES),
    }};
    const member = permissions.Overwrite{
        .deny = permissions.Permissions.init(permissions.SEND_MESSAGES),
    };
    const result = try permissions.compute(base, everyone, &roles, member, true);
    try writer.print(
        "{{\"bits\":\"{d}\",\"has_view_channel\":{s},\"has_send_messages\":{s}}}",
        .{
            result.bits,
            boolText(result.has(permissions.VIEW_CHANNEL)),
            boolText(result.has(permissions.SEND_MESSAGES)),
        },
    );
}

fn writePermissionAdmin(writer: anytype) !void {
    const base = permissions.Permissions.init(permissions.ADMINISTRATOR);
    const everyone = permissions.Overwrite{
        .deny = permissions.Permissions.init(permissions.VIEW_CHANNEL),
    };
    const result = try permissions.compute(base, everyone, &.{}, null, true);
    try writer.print("{{\"bits\":\"{d}\"}}", .{result.bits});
}

fn objectString(writer: anytype, first: *bool, name: []const u8) !void {
    if (!first.*) try writer.writeByte(',');
    first.* = false;
    try std.json.Stringify.value(name, .{}, writer);
    try writer.writeByte(':');
}

fn boolText(value: bool) []const u8 {
    return if (value) "true" else "false";
}
