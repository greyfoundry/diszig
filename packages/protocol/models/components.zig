//! Components wire contracts, dependency layer 0, batch 1.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const guilds = @import("guilds.zig");
const interactions = @import("interactions.zig");
const shared_models = @import("shared.zig");

pub const Error = error{
    InvalidLabel,
    InvalidValue,
    DescriptionTooLong,
    UrlTooLong,
    MissingAttachmentReference,
};

pub const ButtonStyleTypes = enum(u8) {
    primary = 1,
    secondary = 2,
    success = 3,
    danger = 4,
    link = 5,
    premium = 6,
};

pub const InboundButtonStyleTypes = json.InboundEnum(ButtonStyleTypes);

pub const MessageComponentSeparatorSpacingSize = enum(u8) {
    small = 1,
    large = 2,
};

pub const InboundMessageComponentSeparatorSpacingSize = json.InboundEnum(MessageComponentSeparatorSpacingSize);

pub const MessageComponentTypes = enum(u8) {
    action_row = 1,
    button = 2,
    string_select = 3,
    text_input = 4,
    user_select = 5,
    role_select = 6,
    mentionable_select = 7,
    channel_select = 8,
    section = 9,
    text_display = 10,
    thumbnail = 11,
    media_gallery = 12,
    file = 13,
    separator = 14,
    container = 17,
    label = 18,
    file_upload = 19,
    radio_group = 21,
    checkbox_group = 22,
    checkbox = 23,
    collapsible = 24,
    overflow_menu = 25,
    menu_action_item = 26,
    color_picker = 28,

    pub fn jsonStringify(self: @This(), writer: anytype) !void {
        try writer.write(@backingInt(self));
    }
};

pub const InboundMessageComponentTypes = json.InboundEnum(MessageComponentTypes);

pub const ThumbnailSize = enum(u8) {
    large_responsive = 0,
    large = 1,
    medium_responsive = 2,
    medium = 3,
    small = 4,

    pub fn jsonStringify(self: @This(), writer: anytype) !void {
        try writer.write(@backingInt(self));
    }
};
pub const InboundThumbnailSize = json.InboundEnum(ThumbnailSize);
pub const MenuActionItemStyle = enum(u8) {
    default = 1,
    danger = 2,
    link = 3,

    pub fn jsonStringify(self: @This(), writer: anytype) !void {
        try writer.write(@backingInt(self));
    }
};
pub const InboundMenuActionItemStyle = json.InboundEnum(MenuActionItemStyle);

pub const SnowflakeSelectDefaultValueTypes = enum {
    user,
    role,
    channel,
};

pub const InboundSnowflakeSelectDefaultValueTypes = json.InboundStringEnum(SnowflakeSelectDefaultValueTypes);

pub const TextInputStyleTypes = enum(u8) {
    short = 1,
    paragraph = 2,
};

pub const InboundTextInputStyleTypes = json.InboundEnum(TextInputStyleTypes);

pub const CheckboxGroupOptionForRequest = struct {
    label: []const u8,
    value: []const u8,
    description: ?[]const u8 = null,
    default: ?bool = null,

    pub fn validate(self: CheckboxGroupOptionForRequest) Error!void {
        try validateOption(self.label, self.value, self.description);
    }
};

pub const RadioGroupOptionForRequest = struct {
    label: []const u8,
    value: []const u8,
    description: ?[]const u8 = null,
    default: ?bool = null,

    pub fn validate(self: RadioGroupOptionForRequest) Error!void {
        try validateOption(self.label, self.value, self.description);
    }
};

pub const UnfurledMediaRequest = struct {
    url: []const u8,

    pub fn validate(self: UnfurledMediaRequest) Error!void {
        if (self.url.len > 2048) return error.UrlTooLong;
    }
};

/// The schema name requires an attachment reference; the wire shape is the same
/// as UnfurledMediaRequest.
pub const UnfurledMediaRequestWithAttachmentReferenceRequired = struct {
    url: []const u8,

    pub fn validate(self: UnfurledMediaRequestWithAttachmentReferenceRequired) Error!void {
        const prefix = "attachment://";
        if (!std.mem.startsWith(u8, self.url, prefix)) return error.MissingAttachmentReference;
        if (self.url.len == prefix.len) return error.MissingAttachmentReference;
        if (self.url.len > 2048) return error.UrlTooLong;
    }
};

fn validateOption(label: []const u8, value: []const u8, description: ?[]const u8) Error!void {
    if (label.len == 0 or label.len > 100) return error.InvalidLabel;
    if (value.len == 0 or value.len > 100) return error.InvalidValue;
    if (description) |text| {
        if (text.len > 100) return error.DescriptionTooLong;
    }
}

test "component enum values" {
    try std.testing.expectEqual(@as(u8, 6), @backingInt(ButtonStyleTypes.premium));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(MessageComponentSeparatorSpacingSize.large));
    try std.testing.expectEqual(@as(u8, 23), @backingInt(MessageComponentTypes.checkbox));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(TextInputStyleTypes.paragraph));
    try std.testing.expectEqualStrings("channel", @tagName(SnowflakeSelectDefaultValueTypes.channel));
}

test "component request validation" {
    try (CheckboxGroupOptionForRequest{ .label = "l", .value = "v" }).validate();
    try std.testing.expectError(
        error.InvalidLabel,
        (CheckboxGroupOptionForRequest{ .label = "", .value = "v" }).validate(),
    );
    const long_description: [101]u8 = @splat('x');
    try std.testing.expectError(
        error.DescriptionTooLong,
        (RadioGroupOptionForRequest{
            .label = "l",
            .value = "v",
            .description = &long_description,
        }).validate(),
    );
}

test "unfurled media requires an attachment reference when specified" {
    try (UnfurledMediaRequest{ .url = "https://example.com/a.png" }).validate();
    try std.testing.expectError(
        error.MissingAttachmentReference,
        (UnfurledMediaRequestWithAttachmentReferenceRequired{ .url = "https://example.com/a.png" }).validate(),
    );
    try (UnfurledMediaRequestWithAttachmentReferenceRequired{ .url = "attachment://a.png" }).validate();
}

test "unknown inbound component enum is retained" {
    var parsed = try std.json.parseFromSlice(InboundMessageComponentTypes, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?MessageComponentTypes, null), parsed.value.known());
}

// Batches 2-7: defaults, emojis, media, text/selections, layout and modal forms.
pub const SnowflakeSelectDefaultValue = struct {
    type: InboundSnowflakeSelectDefaultValueTypes,
    id: Snowflake,
};

pub const UserSelectDefaultValue = SnowflakeSelectDefaultValue;
pub const RoleSelectDefaultValue = SnowflakeSelectDefaultValue;
pub const ChannelSelectDefaultValue = SnowflakeSelectDefaultValue;
pub const UserSelectDefaultValueResponse = SnowflakeSelectDefaultValue;
pub const RoleSelectDefaultValueResponse = SnowflakeSelectDefaultValue;
pub const ChannelSelectDefaultValueResponse = SnowflakeSelectDefaultValue;

pub const ComponentEmojiForRequest = struct {
    name: []const u8,
    id: ?Snowflake = null,
};

pub const ComponentEmojiResponse = struct {
    name: []const u8,
    animated: ?bool = null,
    id: ?Snowflake = null,
};

pub const UnfurledMediaResponse = struct {
    id: Snowflake,
    url: []const u8,
    attachment_id: ?Snowflake = null,
    content_scan_metadata: ?shared_models.ContentScanMetadataResponse = null,
    content_type: ?[]const u8 = null,
    flags: ?u64 = null,
    height: ?i32 = null,
    placeholder: ?[]const u8 = null,
    placeholder_version: ?i32 = null,
    proxy_url: ?[]const u8 = null,
    width: ?i32 = null,
};

pub const TextDisplayComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    content: []const u8,
    id: ?i64 = null,
};

pub const TextDisplayComponentForModalRequest = TextDisplayComponentForMessageRequest;

pub const TextDisplayComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    content: []const u8,
};

pub const SeparatorComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    divider: ?bool = null,
    id: ?i64 = null,
    spacing: ?MessageComponentSeparatorSpacingSize = null,
};

pub const SeparatorComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    spacing: InboundMessageComponentSeparatorSpacingSize,
    divider: bool,
};

pub const TextInputComponentForModalRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    style: TextInputStyleTypes,
    id: ?i64 = null,
    label: ?[]const u8 = null,
    max_length: ?i32 = null,
    min_length: ?i32 = null,
    placeholder: ?[]const u8 = null,
    required: ?bool = null,
    value: ?[]const u8 = null,
};

pub const TextInputComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    custom_id: []const u8,
    style: InboundTextInputStyleTypes,
    label: []const u8,
    min_length: i32,
    max_length: i32,
    placeholder: ?[]const u8 = null,
    required: ?bool = null,
    value: ?[]const u8 = null,
};

pub const TextInputFormFieldResponse = struct {
    field_type: guilds.InboundGuildMemberVerificationFormFieldType,
    description: ?[]const u8 = null,
    label: ?[]const u8 = null,
    placeholder: ?[]const u8 = null,
    required: ?bool = null,
    response: ?[]const u8 = null,
};

pub const FileUploadComponentForModalRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    file_types: ?[]const []const u8 = null,
    id: ?i64 = null,
    max_values: ?i32 = null,
    min_values: ?i32 = null,
    required: ?bool = null,
};

pub const CheckboxComponentForModalRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    default: ?bool = null,
    id: ?i64 = null,
};

pub const CheckboxGroupComponentForModalRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    options: []const CheckboxGroupOptionForRequest,
    id: ?i64 = null,
    max_values: ?i32 = null,
    min_values: ?i32 = null,
    required: ?bool = null,
};

pub const RadioGroupComponentForModalRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    options: []const RadioGroupOptionForRequest,
    id: ?i64 = null,
    required: ?bool = null,
};

pub const FileComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    file: UnfurledMediaRequestWithAttachmentReferenceRequired,
    id: ?i64 = null,
    spoiler: ?bool = null,
};

pub const ThumbnailComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    media: UnfurledMediaRequest,
    description: ?[]const u8 = null,
    id: ?i64 = null,
    spoiler: ?bool = null,
    size: ?ThumbnailSize = null,
};

pub const ThumbnailComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    media: UnfurledMediaResponse,
    description: []const u8,
    spoiler: bool,
    size: ?InboundThumbnailSize = null,
};

pub const ButtonComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    style: ButtonStyleTypes,
    custom_id: ?[]const u8 = null,
    disabled: ?bool = null,
    emoji: ?ComponentEmojiForRequest = null,
    id: ?i64 = null,
    label: ?[]const u8 = null,
    sku_id: ?Snowflake = null,
    url: ?[]const u8 = null,
};

pub const ButtonComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    style: InboundButtonStyleTypes,
    custom_id: ?[]const u8 = null,
    disabled: ?bool = null,
    emoji: ?ComponentEmojiResponse = null,
    label: ?[]const u8 = null,
    sku_id: ?Snowflake = null,
    url: ?[]const u8 = null,
};

fn SelectComponentRequest(comptime Default: type) type {
    return struct {
        type: MessageComponentTypes,
        custom_id: []const u8,
        default_values: ?[]const Default = null,
        disabled: ?bool = null,
        id: ?i64 = null,
        max_values: ?i32 = null,
        min_values: ?i32 = null,
        placeholder: ?[]const u8 = null,
        required: ?bool = null,
    };
}

fn SelectComponentResponse(comptime Default: type) type {
    return struct {
        type: InboundMessageComponentTypes,
        id: i64,
        custom_id: []const u8,
        min_values: i32,
        max_values: i32,
        default_values: ?[]const Default = null,
        disabled: ?bool = null,
        placeholder: ?[]const u8 = null,
    };
}

pub const UserSelectComponentForMessageRequest = SelectComponentRequest(UserSelectDefaultValue);
pub const UserSelectComponentForModalRequest = UserSelectComponentForMessageRequest;
pub const RoleSelectComponentForMessageRequest = SelectComponentRequest(RoleSelectDefaultValue);
pub const RoleSelectComponentForModalRequest = RoleSelectComponentForMessageRequest;
pub const MentionableSelectComponentForMessageRequest = SelectComponentRequest(SnowflakeSelectDefaultValue);
pub const MentionableSelectComponentForModalRequest = MentionableSelectComponentForMessageRequest;
pub const UserSelectComponentResponse = SelectComponentResponse(UserSelectDefaultValueResponse);
pub const RoleSelectComponentResponse = SelectComponentResponse(RoleSelectDefaultValueResponse);
pub const MentionableSelectComponentResponse = SelectComponentResponse(SnowflakeSelectDefaultValue);

pub const ChannelSelectComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    channel_types: ?[]const @import("channels.zig").ChannelTypes = null,
    default_values: ?[]const ChannelSelectDefaultValue = null,
    disabled: ?bool = null,
    id: ?i64 = null,
    max_values: ?i32 = null,
    min_values: ?i32 = null,
    placeholder: ?[]const u8 = null,
    required: ?bool = null,
};

pub const ChannelSelectComponentForModalRequest = ChannelSelectComponentForMessageRequest;

pub const ChannelSelectComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    custom_id: []const u8,
    min_values: i32,
    max_values: i32,
    channel_types: ?[]const @import("channels.zig").InboundChannelTypes = null,
    default_values: ?[]const ChannelSelectDefaultValueResponse = null,
    disabled: ?bool = null,
    placeholder: ?[]const u8 = null,
};

pub const StringSelectOptionForRequest = struct {
    label: []const u8,
    value: []const u8,
    default: ?bool = null,
    description: ?[]const u8 = null,
    emoji: ?ComponentEmojiForRequest = null,
};

pub const StringSelectOptionResponse = struct {
    label: []const u8,
    value: []const u8,
    default: ?bool = null,
    description: ?[]const u8 = null,
    emoji: ?ComponentEmojiResponse = null,
};

pub const StringSelectComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    custom_id: []const u8,
    options: []const StringSelectOptionForRequest,
    disabled: ?bool = null,
    id: ?i64 = null,
    max_values: ?i32 = null,
    min_values: ?i32 = null,
    placeholder: ?[]const u8 = null,
    required: ?bool = null,
};

pub const StringSelectComponentForModalRequest = StringSelectComponentForMessageRequest;

pub const StringSelectComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    custom_id: []const u8,
    min_values: i32,
    max_values: i32,
    options: []const StringSelectOptionResponse,
    disabled: ?bool = null,
    placeholder: ?[]const u8 = null,
};

pub const MediaGalleryItemForMessageRequest = struct {
    media: UnfurledMediaRequest,
    description: ?[]const u8 = null,
    spoiler: ?bool = null,
};

pub const MediaGalleryItemResponse = struct {
    media: UnfurledMediaResponse,
    description: ?[]const u8 = null,
    spoiler: ?bool = null,
};

pub const MediaGalleryComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    items: []const MediaGalleryItemForMessageRequest,
    id: ?i64 = null,
};

pub const MediaGalleryComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    items: []const MediaGalleryItemResponse,
};

pub const FileComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    file: UnfurledMediaResponse,
    name: []const u8,
    size: i64,
    spoiler: bool,
};

pub const MessageActionRowChildRequest = union(enum) {
    overflow_menu: OverflowMenuComponentForMessageRequest,
    button: ButtonComponentForMessageRequest,
    channel_select: ChannelSelectComponentForMessageRequest,
    mentionable_select: MentionableSelectComponentForMessageRequest,
    role_select: RoleSelectComponentForMessageRequest,
    string_select: StringSelectComponentForMessageRequest,
    user_select: UserSelectComponentForMessageRequest,
};

pub const MessageActionRowChildResponse = union(enum) {
    overflow_menu: OverflowMenuComponentResponse,
    button: ButtonComponentResponse,
    channel_select: ChannelSelectComponentResponse,
    mentionable_select: MentionableSelectComponentResponse,
    role_select: RoleSelectComponentResponse,
    string_select: StringSelectComponentResponse,
    text_input: TextInputComponentResponse,
    user_select: UserSelectComponentResponse,
};

pub const ActionRowComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    components: []const MessageActionRowChildRequest,
    id: ?i64 = null,
};

pub const ActionRowComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    components: []const MessageActionRowChildResponse,
};

pub const ActionRowComponentForModalRequest = struct {
    type: MessageComponentTypes,
    components: []const TextInputComponentForModalRequest,
    id: ?i64 = null,
};

pub const SectionAccessoryRequest = union(enum) {
    overflow_menu: OverflowMenuComponentForMessageRequest,
    button: ButtonComponentForMessageRequest,
    thumbnail: ThumbnailComponentForMessageRequest,
};

pub const SectionAccessoryResponse = union(enum) {
    overflow_menu: OverflowMenuComponentResponse,
    button: ButtonComponentResponse,
    thumbnail: ThumbnailComponentResponse,
};

pub const SectionComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    components: []const TextDisplayComponentForMessageRequest,
    accessory: SectionAccessoryRequest,
    id: ?i64 = null,
};

pub const SectionComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    components: []const TextDisplayComponentResponse,
    accessory: SectionAccessoryResponse,
};

pub const ContainerChildRequest = union(enum) {
    collapsible: CollapsibleComponentForMessageRequest,
    action_row: ActionRowComponentForMessageRequest,
    file: FileComponentForMessageRequest,
    media_gallery: MediaGalleryComponentForMessageRequest,
    section: SectionComponentForMessageRequest,
    separator: SeparatorComponentForMessageRequest,
    text_display: TextDisplayComponentForMessageRequest,
};

pub const ContainerChildResponse = union(enum) {
    collapsible: CollapsibleComponentResponse,
    action_row: ActionRowComponentResponse,
    file: FileComponentResponse,
    media_gallery: MediaGalleryComponentResponse,
    section: SectionComponentResponse,
    separator: SeparatorComponentResponse,
    text_display: TextDisplayComponentResponse,
};

pub const ContainerComponentForMessageRequest = struct {
    type: MessageComponentTypes,
    components: []const ContainerChildRequest,
    accent_color: ?i32 = null,
    id: ?i64 = null,
    spoiler: ?bool = null,
};

pub const ContainerComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    accent_color: i32,
    components: []const ContainerChildResponse,
    spoiler: bool,
};

pub const LabelChildRequest = union(enum) {
    color_picker: ColorPickerComponentForModalRequest,
    channel_select: ChannelSelectComponentForModalRequest,
    checkbox: CheckboxComponentForModalRequest,
    checkbox_group: CheckboxGroupComponentForModalRequest,
    file_upload: FileUploadComponentForModalRequest,
    mentionable_select: MentionableSelectComponentForModalRequest,
    radio_group: RadioGroupComponentForModalRequest,
    role_select: RoleSelectComponentForModalRequest,
    string_select: StringSelectComponentForModalRequest,
    text_input: TextInputComponentForModalRequest,
    user_select: UserSelectComponentForModalRequest,
};

pub const LabelComponentForModalRequest = struct {
    type: MessageComponentTypes,
    label: []const u8,
    component: LabelChildRequest,
    description: ?[]const u8 = null,
    id: ?i64 = null,
};

pub const ModalComponentRequest = union(enum) {
    action_row: ActionRowComponentForModalRequest,
    label: LabelComponentForModalRequest,
    text_display: TextDisplayComponentForModalRequest,
};

pub const ModalInteractionCallbackRequestData = struct {
    custom_id: []const u8,
    title: []const u8,
    components: []const ModalComponentRequest,
};

pub const ModalInteractionCallbackRequest = struct {
    type: interactions.InteractionCallbackTypes,
    data: ModalInteractionCallbackRequestData,
};

pub const MessageComponentInteractionMetadataResponse = struct {
    id: Snowflake,
    type: interactions.InboundInteractionTypes,
    authorizing_integration_owners: ?std.json.Value = null,
    interacted_message_id: Snowflake,
    original_response_message_id: ?Snowflake = null,
    user: ?std.json.Value = null,
};

pub const ModalSubmitInteractionMetadataResponse = struct {
    id: Snowflake,
    type: interactions.InboundInteractionTypes,
    authorizing_integration_owners: ?std.json.Value = null,
    triggering_interaction_metadata: ?std.json.Value = null,
    original_response_message_id: ?Snowflake = null,
    user: ?std.json.Value = null,
};

pub const MenuActionItemComponentForMessageRequest = struct {
    type: MessageComponentTypes = .menu_action_item,
    label: []const u8,
    style: ?MenuActionItemStyle = null,
    custom_id: ?[]const u8 = null,
    url: ?[]const u8 = null,
    description: ?[]const u8 = null,
    emoji: ?ComponentEmojiForRequest = null,
    disabled: ?bool = null,
    id: ?i64 = null,
};

pub const MenuActionItemComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    label: []const u8,
    style: ?InboundMenuActionItemStyle = null,
    custom_id: ?[]const u8 = null,
    url: ?[]const u8 = null,
    description: ?[]const u8 = null,
    emoji: ?ComponentEmojiResponse = null,
    disabled: ?bool = null,
};

pub const OverflowMenuGroupForRequest = struct {
    components: []const MenuActionItemComponentForMessageRequest,
    label: ?[]const u8 = null,
};
pub const OverflowMenuGroupResponse = struct {
    components: []const MenuActionItemComponentResponse,
    label: ?[]const u8 = null,
};
pub const OverflowMenuComponentForMessageRequest = struct {
    type: MessageComponentTypes = .overflow_menu,
    groups: []const OverflowMenuGroupForRequest,
    id: ?i64 = null,
};
pub const OverflowMenuComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    groups: []const OverflowMenuGroupResponse,
};

pub const CollapsibleItemChildRequest = union(enum) {
    action_row: ActionRowComponentForMessageRequest,
    section: SectionComponentForMessageRequest,
    text_display: TextDisplayComponentForMessageRequest,
    media_gallery: MediaGalleryComponentForMessageRequest,
    file: FileComponentForMessageRequest,
    separator: SeparatorComponentForMessageRequest,
};
pub const CollapsibleItemChildResponse = union(enum) {
    action_row: ActionRowComponentResponse,
    section: SectionComponentResponse,
    text_display: TextDisplayComponentResponse,
    media_gallery: MediaGalleryComponentResponse,
    file: FileComponentResponse,
    separator: SeparatorComponentResponse,
};
pub const CollapsibleItemForRequest = struct {
    label: []const u8,
    components: []const CollapsibleItemChildRequest,
    description: ?[]const u8 = null,
    expanded: ?bool = null,
};
pub const CollapsibleItemResponse = struct {
    label: []const u8,
    components: []const CollapsibleItemChildResponse,
    description: ?[]const u8 = null,
    expanded: ?bool = null,
};
pub const CollapsibleComponentForMessageRequest = struct {
    type: MessageComponentTypes = .collapsible,
    items: []const CollapsibleItemForRequest,
    id: ?i64 = null,
};
pub const CollapsibleComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    items: []const CollapsibleItemResponse,
};

pub const ColorPickerComponentForModalRequest = struct {
    type: MessageComponentTypes = .color_picker,
    custom_id: []const u8,
    id: ?i64 = null,
    required: ?bool = null,
    default: ?u24 = null,

    pub fn jsonStringify(self: @This(), writer: anytype) !void {
        try writer.beginObject();
        try writer.objectField("type");
        try writer.write(self.type);
        try writer.objectField("custom_id");
        try writer.write(self.custom_id);
        if (self.id) |id| {
            try writer.objectField("id");
            try writer.write(id);
        }
        if (self.required) |required| {
            try writer.objectField("required");
            try writer.write(required);
        }
        if (self.default) |color| {
            try writer.objectField("default");
            try writer.write(color);
        }
        try writer.endObject();
    }
};
pub const ColorPickerComponentResponse = struct {
    type: InboundMessageComponentTypes,
    id: i64,
    custom_id: []const u8,
    value: json.Presence(u24) = .absent,
};

/// Type 26 uses the normal message-component interaction envelope.
pub const MenuActionItemInteractionData = struct {
    custom_id: []const u8,
    component_type: InboundMessageComponentTypes,
};

test "new inbound component types and thumbnail sizes retain future values" {
    const allocator = std.testing.allocator;
    for ([_]i64{ 24, 25, 26, 28, 99 }) |number| {
        var buffer: [32]u8 = undefined;
        const bytes = try std.fmt.bufPrint(&buffer, "{d}", .{number});
        var value = try std.json.parseFromSlice(InboundMessageComponentTypes, allocator, bytes, .{});
        defer value.deinit();
        try std.testing.expectEqual(number != 99, value.value.known() != null);
    }
    var future = try std.json.parseFromSlice(InboundThumbnailSize, allocator, "99", .{});
    defer future.deinit();
    try std.testing.expect(future.value.known() == null);
    try std.testing.expectEqual(@as(i64, 99), future.value.raw.integer);
    var interaction = try std.json.parseFromSlice(MenuActionItemInteractionData, allocator, "{\"custom_id\":\"action\",\"component_type\":26}", .{});
    defer interaction.deinit();
    try std.testing.expectEqual(MessageComponentTypes.menu_action_item, interaction.value.component_type.known().?);
    const encoded = try std.json.Stringify.valueAlloc(allocator, ThumbnailSize.small, .{});
    defer allocator.free(encoded);
    try std.testing.expectEqualStrings("4", encoded);
    const component_type = try std.json.Stringify.valueAlloc(allocator, MessageComponentTypes.color_picker, .{});
    defer allocator.free(component_type);
    try std.testing.expectEqualStrings("28", component_type);
    try std.testing.expectEqual(@as(?ThumbnailSize, null), std.enums.fromInt(ThumbnailSize, 99));
}

test "color picker request omits an unspecified default with normal stringify options" {
    const allocator = std.testing.allocator;
    const absent = try std.json.Stringify.valueAlloc(allocator, ColorPickerComponentForModalRequest{ .custom_id = "color" }, .{});
    defer allocator.free(absent);
    try std.testing.expectEqualStrings("{\"type\":28,\"custom_id\":\"color\"}", absent);
    const black = try std.json.Stringify.valueAlloc(allocator, ColorPickerComponentForModalRequest{ .custom_id = "color", .default = 0, .required = false }, .{});
    defer allocator.free(black);
    try std.testing.expectEqualStrings("{\"type\":28,\"custom_id\":\"color\",\"required\":false,\"default\":0}", black);
}
