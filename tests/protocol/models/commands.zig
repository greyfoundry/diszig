//! Commands model batch 1 contracts.

const std = @import("std");
const diszig = @import("diszig");
const commands = diszig.protocol.models.commands;
const channels = diszig.protocol.models.channels;

test "every listed schema is exported" {
    _ = commands.ApplicationCommandHandler;
    _ = commands.ApplicationCommandOptionNumberChoice;
    _ = commands.ApplicationCommandOptionNumberChoiceResponse;
    _ = commands.ApplicationCommandOptionStringChoice;
    _ = commands.ApplicationCommandOptionStringChoiceResponse;
    _ = commands.ApplicationCommandOptionType;
    _ = commands.ApplicationCommandPermissionType;
    _ = commands.ApplicationCommandType;
}

test "enum values match the pinned schema" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(commands.ApplicationCommandHandler.app_handler));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(commands.ApplicationCommandHandler.discord_launch_activity));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(commands.ApplicationCommandOptionType.sub_command));
    try std.testing.expectEqual(@as(u8, 10), @backingInt(commands.ApplicationCommandOptionType.number));
    try std.testing.expectEqual(@as(u8, 11), @backingInt(commands.ApplicationCommandOptionType.attachment));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(commands.ApplicationCommandPermissionType.role));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(commands.ApplicationCommandType.primary_entry_point));
}

test "choice requests enforce documented bounds" {
    try (commands.ApplicationCommandOptionStringChoice{
        .name = "choice",
        .value = "value",
    }).validate();
    try (commands.ApplicationCommandOptionNumberChoice{
        .name = "number",
        .value = 1.5,
    }).validate();

    try std.testing.expectError(
        error.InvalidName,
        (commands.ApplicationCommandOptionStringChoice{ .name = "", .value = "v" }).validate(),
    );
    const long_value: [6001]u8 = @splat('x');
    try std.testing.expectError(
        error.StringValueTooLong,
        (commands.ApplicationCommandOptionStringChoice{ .name = "n", .value = &long_value }).validate(),
    );

    var too_many = try std.json.parseFromSlice(std.json.Value, std.testing.allocator,
        \\{"a":"1","b":"2","c":"3","d":"4","e":"5","f":"6","g":"7","h":"8","i":"9","j":"10","k":"11","l":"12","m":"13","n":"14","o":"15","p":"16","q":"17","r":"18","s":"19","t":"20","u":"21","v":"22","w":"23","x":"24","y":"25","z":"26","aa":"27","bb":"28","cc":"29","dd":"30","ee":"31","ff":"32","gg":"33","hh":"34","ii":"35"}
    , .{});
    defer too_many.deinit();
    try std.testing.expectError(
        error.TooManyLocalizations,
        (commands.ApplicationCommandOptionStringChoice{
            .name = "n",
            .value = "v",
            .name_localizations = too_many.value,
        }).validate(),
    );
}

test "choice responses parse value and optional localization" {
    var number = try std.json.parseFromSlice(commands.ApplicationCommandOptionNumberChoiceResponse, std.testing.allocator,
        \\{"name":"n","name_localized":"N","name_localizations":{"fr":"N"},"value":2.5}
    , .{ .ignore_unknown_fields = true });
    defer number.deinit();
    try std.testing.expectEqual(@as(f64, 2.5), number.value.value);
    try std.testing.expectEqualStrings("N", number.value.name_localized.?);

    var string = try std.json.parseFromSlice(commands.ApplicationCommandOptionStringChoiceResponse, std.testing.allocator,
        \\{"name":"s","value":"v"}
    , .{ .ignore_unknown_fields = true });
    defer string.deinit();
    try std.testing.expectEqualStrings("v", string.value.value);
    try std.testing.expect(string.value.name_localized == null);
}

test "unknown inbound command enum is retained" {
    var parsed = try std.json.parseFromSlice(commands.InboundApplicationCommandOptionType, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?commands.ApplicationCommandOptionType, null), parsed.value.known());
}

fn parseChoice(allocator: std.mem.Allocator, payload: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const value = try std.json.parseFromSliceLeaky(commands.ApplicationCommandOptionStringChoice, arena.allocator(), payload, .{
        .ignore_unknown_fields = true,
    });
    try value.validate();
}

test "allocation failure while parsing localizations is leak free" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        parseChoice,
        .{"{\"name\":\"choice\",\"name_localizations\":{\"fr\":\"choix\",\"de\":\"auswahl\"},\"value\":\"v\"}"},
    );
}

test "batch 2 option responses preserve unknown channel types" {
    var channel = try std.json.parseFromSlice(commands.ApplicationCommandChannelOptionResponse, std.testing.allocator,
        \\{"type":7,"name":"where","description":"Channel","channel_types":[0,99],"required":true}
    , .{ .ignore_unknown_fields = true });
    defer channel.deinit();
    try std.testing.expectEqual(commands.ApplicationCommandOptionType.channel, channel.value.type.known().?);
    try std.testing.expectEqual(@as(usize, 2), channel.value.channel_types.?.len);
    try std.testing.expectEqual(@as(?channels.ChannelTypes, null), channel.value.channel_types.?[1].known());
}

test "batch 2 number, string and attachment options parse" {
    var number = try std.json.parseFromSlice(commands.ApplicationCommandNumberOptionResponse, std.testing.allocator,
        \\{"type":10,"name":"amount","description":"Amount","min_value":1.5,"max_value":9.5,"autocomplete":false}
    , .{ .ignore_unknown_fields = true });
    defer number.deinit();
    try std.testing.expectEqual(@as(f64, 9.5), number.value.max_value.?);
    try std.testing.expectEqual(false, number.value.autocomplete.?);

    var string = try std.json.parseFromSlice(commands.ApplicationCommandStringOption, std.testing.allocator,
        \\{"type":3,"name":"text","description":"Text","min_length":1,"max_length":100}
    , .{ .ignore_unknown_fields = true });
    defer string.deinit();
    try std.testing.expectEqual(@as(i64, 100), string.value.max_length.?);

    var attachment = try std.json.parseFromSlice(commands.ApplicationCommandAttachmentOption, std.testing.allocator,
        \\{"type":11,"name":"file","description":"File","file_types":["image",".pdf"]}
    , .{ .ignore_unknown_fields = true });
    defer attachment.deinit();
    try std.testing.expectEqual(@as(usize, 2), attachment.value.file_types.?.len);
}

test "batch 2 required fields and permissions are explicit" {
    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(commands.ApplicationCommandBooleanOptionResponse, std.testing.allocator,
            \\{"type":5,"description":"Missing name"}
        , .{ .ignore_unknown_fields = true }),
    );

    var permission = try std.json.parseFromSlice(commands.CommandPermissionResponse, std.testing.allocator,
        \\{"id":"1","type":3,"permission":false}
    , .{ .ignore_unknown_fields = true });
    defer permission.deinit();
    try std.testing.expectEqual(commands.ApplicationCommandPermissionType.channel, permission.value.type.known().?);
    try std.testing.expectEqual(false, permission.value.permission);

    var autocomplete = try std.json.parseFromSlice(
        commands.InteractionApplicationCommandAutocompleteCallbackStringData,
        std.testing.allocator,
        "{\"choices\":[{\"name\":\"a\",\"value\":\"b\"}]}",
        .{ .ignore_unknown_fields = true },
    );
    defer autocomplete.deinit();
    try std.testing.expectEqual(@as(usize, 1), autocomplete.value.choices.?.len);
}

test "commands batch 3 integer option, permissions and autocomplete" {
    var option = try std.json.parseFromSlice(commands.ApplicationCommandIntegerOptionResponse, std.testing.allocator,
        \\{"type":4,"name":"count","description":"Count","min_value":0,"max_value":10}
    , .{ .ignore_unknown_fields = true });
    defer option.deinit();
    try std.testing.expectEqual(@as(i64, 10), option.value.max_value.?);

    var permissions = try std.json.parseFromSlice(commands.CommandPermissionsResponse, std.testing.allocator,
        \\{"id":"1","application_id":"2","guild_id":"3","permissions":[{"id":"4","type":1,"permission":true}]}
    , .{ .ignore_unknown_fields = true });
    defer permissions.deinit();
    try std.testing.expectEqual(@as(usize, 1), permissions.value.permissions.len);

    var data = try std.json.parseFromSlice(commands.InteractionApplicationCommandAutocompleteCallbackIntegerData, std.testing.allocator,
        \\{"choices":[{"name":"one","value":1}]}
    , .{ .ignore_unknown_fields = true });
    defer data.deinit();
    try std.testing.expectEqual(@as(i64, 1), data.value.choices.?[0].value);
}

test "commands batch 4 autocomplete and subcommand models" {
    const request = commands.ApplicationCommandAutocompleteCallbackRequest{
        .type = .application_command_autocomplete_result,
        .data = .{ .string = .{ .choices = &.{} } },
    };
    _ = request;

    const subcommand = commands.ApplicationCommandSubcommandOption{
        .type = .sub_command,
        .name = "run",
        .description = "Run",
        .options = &.{.{ .integer = .{
            .type = .integer,
            .name = "count",
            .description = "Count",
        } }},
    };
    try std.testing.expectEqual(@as(usize, 1), subcommand.options.?.len);
    _ = request;
}

test "commands batch 5 subcommand groups and command metadata" {
    const group = commands.ApplicationCommandSubcommandGroupOption{
        .type = .sub_command_group,
        .name = "admin",
        .description = "Admin",
        .options = &.{.{ .type = .sub_command, .name = "ban", .description = "Ban" }},
    };
    try std.testing.expectEqual(@as(usize, 1), group.options.?.len);

    var metadata = try std.json.parseFromSlice(commands.ApplicationCommandInteractionMetadataResponse, std.testing.allocator,
        \\{"id":"1","type":2,"authorizing_integration_owners":{"0":"3"},"target_user":null}
    , .{ .ignore_unknown_fields = true });
    defer metadata.deinit();
    try std.testing.expectEqual(diszig.protocol.models.interactions.InteractionTypes.application_command, metadata.value.type.known().?);
}

test "commands batch 6 create/update/response models" {
    const create = commands.ApplicationCommandCreateRequest{
        .name = "ping",
        .description = "Ping",
        .options = &.{.{ .string = .{
            .type = .string,
            .name = "text",
            .description = "Text",
        } }},
    };
    try std.testing.expectEqual(@as(usize, 1), create.options.?.len);

    const update = commands.ApplicationCommandUpdateRequest{
        .id = try diszig.Snowflake.parse("1"),
        .name = "ping",
    };
    try std.testing.expectEqualStrings("ping", update.name);
}
