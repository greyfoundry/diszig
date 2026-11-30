//! Commands wire contracts, dependency layer 0, batch 1.

const std = @import("std");
const json = @import("../json.zig");

pub const Error = error{
    InvalidName,
    TooManyLocalizations,
    InvalidLocalization,
    StringValueTooLong,
};

pub const ApplicationCommandHandler = enum(u8) {
    app_handler = 1,
    discord_launch_activity = 2,
};

pub const InboundApplicationCommandHandler = json.InboundEnum(ApplicationCommandHandler);

pub const ApplicationCommandOptionType = enum(u8) {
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

pub const InboundApplicationCommandOptionType = json.InboundEnum(ApplicationCommandOptionType);

pub const ApplicationCommandPermissionType = enum(u8) {
    role = 1,
    user = 2,
    channel = 3,
};

pub const InboundApplicationCommandPermissionType = json.InboundEnum(ApplicationCommandPermissionType);

pub const ApplicationCommandType = enum(u8) {
    chat = 1,
    user = 2,
    message = 3,
    primary_entry_point = 4,
};

pub const InboundApplicationCommandType = json.InboundEnum(ApplicationCommandType);

pub const ApplicationCommandOptionNumberChoice = struct {
    name: []const u8,
    /// Raw map for batch 1; validated for count and string values.
    name_localizations: ?std.json.Value = null,
    value: f64,

    pub fn validate(self: ApplicationCommandOptionNumberChoice) Error!void {
        try validateName(self.name);
        try validateLocalizations(self.name_localizations);
    }
};

pub const ApplicationCommandOptionNumberChoiceResponse = struct {
    name: []const u8,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    value: f64,
};

pub const ApplicationCommandOptionStringChoice = struct {
    name: []const u8,
    name_localizations: ?std.json.Value = null,
    value: []const u8,

    pub fn validate(self: ApplicationCommandOptionStringChoice) Error!void {
        try validateName(self.name);
        try validateLocalizations(self.name_localizations);
        if (self.value.len > 6000) return error.StringValueTooLong;
    }
};

pub const ApplicationCommandOptionStringChoiceResponse = struct {
    name: []const u8,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    value: []const u8,
};

fn validateName(name: []const u8) Error!void {
    if (name.len == 0 or name.len > 100) return error.InvalidName;
}

fn validateLocalizations(value: ?std.json.Value) Error!void {
    const map = value orelse return;
    switch (map) {
        .object => |object| {
            if (object.count() > 34) return error.TooManyLocalizations;
            var iterator = object.iterator();
            while (iterator.next()) |entry| {
                switch (entry.value_ptr.*) {
                    .string => |text| {
                        if (text.len == 0 or text.len > 100) return error.InvalidLocalization;
                    },
                    else => return error.InvalidLocalization,
                }
            }
        },
        .null => {},
        else => return error.InvalidLocalization,
    }
}

test "command enum values" {
    try std.testing.expectEqual(@as(u8, 2), @backingInt(ApplicationCommandHandler.discord_launch_activity));
    try std.testing.expectEqual(@as(u8, 11), @backingInt(ApplicationCommandOptionType.attachment));
    try std.testing.expectEqual(@as(u8, 3), @backingInt(ApplicationCommandPermissionType.channel));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(ApplicationCommandType.primary_entry_point));
}

test "choice validation enforces name, localization and value bounds" {
    var parsed = try std.json.parseFromSlice(ApplicationCommandOptionStringChoice, std.testing.allocator,
        \\{"name":"choice","name_localizations":{"fr":"choix"},"value":"v"}
    , .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try parsed.value.validate();

    const long_value: [6001]u8 = @splat('x');
    try std.testing.expectError(
        error.StringValueTooLong,
        (ApplicationCommandOptionStringChoice{ .name = "n", .value = &long_value }).validate(),
    );
    try std.testing.expectError(
        error.InvalidName,
        (ApplicationCommandOptionStringChoice{ .name = "", .value = "v" }).validate(),
    );
}

test "unknown inbound command enum is retained" {
    var parsed = try std.json.parseFromSlice(InboundApplicationCommandType, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?ApplicationCommandType, null), parsed.value.known());
    try std.testing.expectEqual(@as(i64, 99), parsed.value.raw.integer);
}

// Batch 2 option, permission and autocomplete objects. Slices borrow JSON.
const Snowflake = @import("../snowflake.zig").Snowflake;
const channels = @import("channels.zig");

pub const ApplicationCommandOptionIntegerChoice = struct {
    name: []const u8,
    name_localizations: ?std.json.Value = null,
    value: i64,
};

pub const ApplicationCommandOptionIntegerChoiceResponse = struct {
    name: []const u8,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    value: i64,
};

pub const ApplicationCommandAttachmentOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    file_types: ?[]const []const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandAttachmentOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    file_types: ?[]const []const u8 = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandBooleanOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandBooleanOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandChannelOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    channel_types: ?[]const channels.ChannelTypes = null,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandChannelOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    channel_types: ?[]const channels.InboundChannelTypes = null,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandMentionableOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandMentionableOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandNumberOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    autocomplete: ?bool = null,
    choices: ?[]const ApplicationCommandOptionNumberChoice = null,
    description_localizations: ?std.json.Value = null,
    max_value: ?f64 = null,
    min_value: ?f64 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandNumberOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    autocomplete: ?bool = null,
    choices: ?[]const ApplicationCommandOptionNumberChoiceResponse = null,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    max_value: ?f64 = null,
    min_value: ?f64 = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandRoleOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandRoleOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandStringOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    autocomplete: ?bool = null,
    choices: ?[]const ApplicationCommandOptionStringChoice = null,
    description_localizations: ?std.json.Value = null,
    max_length: ?i64 = null,
    min_length: ?i64 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandStringOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    autocomplete: ?bool = null,
    choices: ?[]const ApplicationCommandOptionStringChoiceResponse = null,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    max_length: ?i64 = null,
    min_length: ?i64 = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandUserOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandUserOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandPermission = struct {
    id: Snowflake,
    type: InboundApplicationCommandPermissionType,
    permission: bool,
};

/// The schema's response shape is identical to `ApplicationCommandPermission`.
pub const CommandPermissionResponse = ApplicationCommandPermission;

pub const InteractionApplicationCommandAutocompleteCallbackNumberData = struct {
    choices: ?[]const ApplicationCommandOptionNumberChoice = null,
};

pub const InteractionApplicationCommandAutocompleteCallbackStringData = struct {
    choices: ?[]const ApplicationCommandOptionStringChoice = null,
};

pub const ApplicationCommandIntegerOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    autocomplete: ?bool = null,
    choices: ?[]const ApplicationCommandOptionIntegerChoice = null,
    description_localizations: ?std.json.Value = null,
    max_value: ?i64 = null,
    min_value: ?i64 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const ApplicationCommandIntegerOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    autocomplete: ?bool = null,
    choices: ?[]const ApplicationCommandOptionIntegerChoiceResponse = null,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    max_value: ?i64 = null,
    min_value: ?i64 = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    required: ?bool = null,
};

pub const CommandPermissionsResponse = struct {
    id: Snowflake,
    application_id: Snowflake,
    guild_id: Snowflake,
    permissions: []const CommandPermissionResponse,
};

pub const InteractionApplicationCommandAutocompleteCallbackIntegerData = struct {
    choices: ?[]const ApplicationCommandOptionIntegerChoice = null,
};

const interactions = @import("interactions.zig");
const applications = @import("applications.zig");
const guilds = @import("guilds.zig");

pub const AutocompleteCallbackData = union(enum) {
    integer: InteractionApplicationCommandAutocompleteCallbackIntegerData,
    number: InteractionApplicationCommandAutocompleteCallbackNumberData,
    string: InteractionApplicationCommandAutocompleteCallbackStringData,
};

pub const ApplicationCommandAutocompleteCallbackRequest = struct {
    type: interactions.InteractionCallbackTypes,
    data: AutocompleteCallbackData,
};

pub const ApplicationCommandSubcommandChildRequest = union(enum) {
    attachment: ApplicationCommandAttachmentOption,
    boolean: ApplicationCommandBooleanOption,
    channel: ApplicationCommandChannelOption,
    integer: ApplicationCommandIntegerOption,
    mentionable: ApplicationCommandMentionableOption,
    number: ApplicationCommandNumberOption,
    role: ApplicationCommandRoleOption,
    string: ApplicationCommandStringOption,
    user: ApplicationCommandUserOption,
};

pub const ApplicationCommandSubcommandChildResponse = union(enum) {
    attachment: ApplicationCommandAttachmentOptionResponse,
    boolean: ApplicationCommandBooleanOptionResponse,
    channel: ApplicationCommandChannelOptionResponse,
    integer: ApplicationCommandIntegerOptionResponse,
    mentionable: ApplicationCommandMentionableOptionResponse,
    number: ApplicationCommandNumberOptionResponse,
    role: ApplicationCommandRoleOptionResponse,
    string: ApplicationCommandStringOptionResponse,
    user: ApplicationCommandUserOptionResponse,
};

pub const ApplicationCommandSubcommandOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandSubcommandChildRequest = null,
    required: ?bool = null,
};

pub const ApplicationCommandSubcommandOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandSubcommandChildResponse = null,
    required: ?bool = null,
};

pub const ApplicationCommandSubcommandGroupOption = struct {
    type: ApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandSubcommandOption = null,
    required: ?bool = null,
};

pub const ApplicationCommandSubcommandGroupOptionResponse = struct {
    type: InboundApplicationCommandOptionType,
    name: []const u8,
    description: []const u8,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandSubcommandOptionResponse = null,
    required: ?bool = null,
};

pub const ApplicationCommandInteractionMetadataResponse = struct {
    id: Snowflake,
    type: interactions.InboundInteractionTypes,
    authorizing_integration_owners: ?std.json.Value = null,
    original_response_message_id: ?Snowflake = null,
    target_message_id: ?Snowflake = null,
    target_user: ?std.json.Value = null,
    user: ?std.json.Value = null,
};

pub const ApplicationCommandOptionRequest = union(enum) {
    attachment: ApplicationCommandAttachmentOption,
    boolean: ApplicationCommandBooleanOption,
    channel: ApplicationCommandChannelOption,
    integer: ApplicationCommandIntegerOption,
    mentionable: ApplicationCommandMentionableOption,
    number: ApplicationCommandNumberOption,
    role: ApplicationCommandRoleOption,
    string: ApplicationCommandStringOption,
    subcommand: ApplicationCommandSubcommandOption,
    subcommand_group: ApplicationCommandSubcommandGroupOption,
    user: ApplicationCommandUserOption,
};

pub const ApplicationCommandOptionResponse = union(enum) {
    attachment: ApplicationCommandAttachmentOptionResponse,
    boolean: ApplicationCommandBooleanOptionResponse,
    channel: ApplicationCommandChannelOptionResponse,
    integer: ApplicationCommandIntegerOptionResponse,
    mentionable: ApplicationCommandMentionableOptionResponse,
    number: ApplicationCommandNumberOptionResponse,
    role: ApplicationCommandRoleOptionResponse,
    string: ApplicationCommandStringOptionResponse,
    subcommand: ApplicationCommandSubcommandOptionResponse,
    subcommand_group: ApplicationCommandSubcommandGroupOptionResponse,
    user: ApplicationCommandUserOptionResponse,
};

pub const ApplicationCommandCreateRequest = struct {
    name: []const u8,
    type: ?ApplicationCommandType = null,
    description: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandOptionRequest = null,
    default_member_permissions: ?[]const u8 = null,
    dm_permission: ?bool = null,
    contexts: ?[]const interactions.InteractionContextType = null,
    integration_types: ?[]const guilds.ApplicationIntegrationType = null,
    handler: ?ApplicationCommandHandler = null,
};

pub const ApplicationCommandPatchRequestPartial = struct {
    contexts: ?[]const interactions.InteractionContextType = null,
    default_member_permissions: ?[]const u8 = null,
    description: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    dm_permission: ?bool = null,
    handler: ?ApplicationCommandHandler = null,
    integration_types: ?[]const guilds.ApplicationIntegrationType = null,
    name: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandOptionRequest = null,
};

pub const ApplicationCommandUpdateRequest = struct {
    id: Snowflake,
    name: []const u8,
    type: ?ApplicationCommandType = null,
    description: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
    options: ?[]const ApplicationCommandOptionRequest = null,
    default_member_permissions: ?[]const u8 = null,
    dm_permission: ?bool = null,
    contexts: ?[]const interactions.InteractionContextType = null,
    integration_types: ?[]const guilds.ApplicationIntegrationType = null,
    handler: ?ApplicationCommandHandler = null,
};

pub const ApplicationCommandResponse = struct {
    id: Snowflake,
    application_id: Snowflake,
    version: Snowflake,
    default_member_permissions: ?[]const u8,
    type: InboundApplicationCommandType,
    name: []const u8,
    description: []const u8,
    contexts: ?[]const interactions.InboundInteractionContextType = null,
    description_localized: ?[]const u8 = null,
    description_localizations: ?std.json.Value = null,
    dm_permission: ?bool = null,
    guild_id: ?Snowflake = null,
    handler: ?InboundApplicationCommandHandler = null,
    integration_types: ?[]const json.InboundEnum(guilds.ApplicationIntegrationType) = null,
    name_localized: ?[]const u8 = null,
    name_localizations: ?std.json.Value = null,
    nsfw: ?bool = null,
    options: ?[]const ApplicationCommandOptionResponse = null,
};
