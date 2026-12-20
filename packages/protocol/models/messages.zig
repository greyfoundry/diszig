//! Messages wire contracts, dependency layer 0, batch 1.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const shared = @import("shared.zig");
const components = @import("components.zig");
const resources = @import("resources.zig");
const users = @import("users.zig");

pub const BaseTheme = enum(u8) { unset = 0, dark = 1, light = 2, darker = 3, midnight = 4 };
pub const SharedClientThemeResponse = struct {
    colors: []const []const u8,
    gradient_angle: i64,
    base_mix: i64,
    base_theme: json.Presence(json.InboundEnum(BaseTheme)) = .absent,
};

pub const Error = error{
    TextTooLong,
    UrlTooLong,
    PlaceholderTooLong,
    InvalidPlaceholderVersion,
};

pub const AllowedMentionTypes = enum {
    users,
    roles,
    everyone,
};

pub const InboundAllowedMentionTypes = json.InboundStringEnum(AllowedMentionTypes);

pub const BlockMessageActionMetadata = struct {
    custom_message: ?[]const u8 = null,

    pub fn validate(self: BlockMessageActionMetadata) Error!void {
        if (self.custom_message) |value| {
            if (value.len > 300) return error.TextTooLong;
        }
    }
};

pub const BlockMessageActionMetadataResponse = struct {
    custom_message: ?[]const u8 = null,
};

pub const EmbeddedActivityLocationKind = enum {
    gc,
    pc,
    party,
};

pub const InboundEmbeddedActivityLocationKind = json.InboundStringEnum(EmbeddedActivityLocationKind);

pub const MessageEmbedAudioResponse = struct {
    url: ?[]const u8 = null,
    proxy_url: ?[]const u8 = null,
    content_type: ?[]const u8 = null,
    description: ?[]const u8 = null,
};

pub const MessageEmbedAuthorResponse = struct {
    name: []const u8,
    url: ?[]const u8 = null,
    icon_url: ?[]const u8 = null,
    proxy_icon_url: ?[]const u8 = null,
};

pub const MessageEmbedFieldResponse = struct {
    name: []const u8,
    value: []const u8,
    @"inline": bool,
};

pub const MessageEmbedFooterResponse = struct {
    text: []const u8,
    icon_url: ?[]const u8 = null,
    proxy_icon_url: ?[]const u8 = null,
};

pub const MessageEmbedProviderResponse = struct {
    name: []const u8,
    url: ?[]const u8 = null,
};

pub const MessageLobbyMemberResponse = struct {
    additional_name: []const u8,
};

pub const MessageReactionCountDetailsResponse = struct {
    burst: i32,
    normal: i32,
};

pub const MessageReferenceType = enum(u8) {
    default = 0,
};

pub const InboundMessageReferenceType = json.InboundEnum(MessageReferenceType);

pub const MessageShareCustomUserThemeBaseTheme = enum(u8) {
    unset = 0,
    dark = 1,
    light = 2,
    darker = 3,
    midnight = 4,
};

pub const InboundMessageShareCustomUserThemeBaseTheme = json.InboundEnum(MessageShareCustomUserThemeBaseTheme);

pub const MessageType = enum(u8) {
    default = 0,
    recipient_add = 1,
    recipient_remove = 2,
    call = 3,
    channel_name_change = 4,
    channel_icon_change = 5,
    channel_pinned_message = 6,
    user_join = 7,
    guild_boost = 8,
    guild_boost_tier_1 = 9,
    guild_boost_tier_2 = 10,
    guild_boost_tier_3 = 11,
    channel_follow_add = 12,
    guild_discovery_disqualified = 14,
    guild_discovery_requalified = 15,
    guild_discovery_grace_period_initial_warning = 16,
    guild_discovery_grace_period_final_warning = 17,
    thread_created = 18,
    reply = 19,
    chat_input_command = 20,
    thread_starter_message = 21,
    guild_invite_reminder = 22,
    context_menu_command = 23,
    auto_moderation_action = 24,
    role_subscription_purchase = 25,
    interaction_premium_upsell = 26,
    stage_start = 27,
    stage_end = 28,
    stage_speaker = 29,
    stage_topic = 31,
    guild_application_premium_subscription = 32,
    guild_incident_alert_mode_enabled = 36,
    guild_incident_alert_mode_disabled = 37,
    guild_incident_report_raid = 38,
    guild_incident_report_false_alarm = 39,
    poll_result = 46,
    hd_streaming_upgraded = 55,
};

pub const InboundMessageType = json.InboundEnum(MessageType);

pub const PollLayoutTypes = enum(u8) {
    default = 1,
};

pub const InboundPollLayoutTypes = json.InboundEnum(PollLayoutTypes);

pub const PollResultsEntryResponse = struct {
    id: i32,
    count: i32,
    me_voted: bool,
};

pub const ReactionTypes = enum(u8) {
    normal = 0,
    burst = 1,
};

pub const InboundReactionTypes = json.InboundEnum(ReactionTypes);

pub const RichEmbedAudio = struct {
    url: ?[]const u8 = null,
    description: ?[]const u8 = null,

    pub fn validate(self: RichEmbedAudio) Error!void {
        try optionalText(self.url, 2048, error.UrlTooLong);
        try optionalText(self.description, 4096, error.TextTooLong);
    }
};

pub const RichEmbedAuthor = struct {
    name: ?[]const u8 = null,
    url: ?[]const u8 = null,
    icon_url: ?[]const u8 = null,

    pub fn validate(self: RichEmbedAuthor) Error!void {
        try optionalText(self.name, 256, error.TextTooLong);
        try optionalText(self.url, 2048, error.UrlTooLong);
        try optionalText(self.icon_url, 2048, error.UrlTooLong);
    }
};

pub const RichEmbedField = struct {
    name: []const u8,
    value: []const u8,
    @"inline": ?bool = null,

    pub fn validate(self: RichEmbedField) Error!void {
        if (self.name.len > 256) return error.TextTooLong;
        if (self.value.len > 1024) return error.TextTooLong;
    }
};

pub const RichEmbedFooter = struct {
    text: ?[]const u8 = null,
    icon_url: ?[]const u8 = null,

    pub fn validate(self: RichEmbedFooter) Error!void {
        try optionalText(self.text, 2048, error.TextTooLong);
        try optionalText(self.icon_url, 2048, error.UrlTooLong);
    }
};

pub const RichEmbedImage = struct {
    url: ?[]const u8 = null,
    width: ?i64 = null,
    height: ?i64 = null,
    placeholder: ?[]const u8 = null,
    placeholder_version: ?i64 = null,
    is_animated: ?bool = null,
    description: ?[]const u8 = null,

    pub fn validate(self: RichEmbedImage) Error!void {
        try validateImage(self.url, self.placeholder, self.placeholder_version, self.description);
    }
};

pub const RichEmbedProvider = struct {
    name: ?[]const u8 = null,
    url: ?[]const u8 = null,

    pub fn validate(self: RichEmbedProvider) Error!void {
        try optionalText(self.name, 256, error.TextTooLong);
        try optionalText(self.url, 2048, error.UrlTooLong);
    }
};

pub const RichEmbedVideo = struct {
    url: ?[]const u8 = null,
    width: ?i64 = null,
    height: ?i64 = null,
    placeholder: ?[]const u8 = null,
    placeholder_version: ?i64 = null,
    is_animated: ?bool = null,
    description: ?[]const u8 = null,

    pub fn validate(self: RichEmbedVideo) Error!void {
        try validateImage(self.url, self.placeholder, self.placeholder_version, self.description);
    }
};

/// Wire values for searchable embeds; exact lowercase strings.
pub const SearchableEmbedType = enum {
    image,
    video,
    gif,
    sound,
    article,

    pub fn parseWire(text: []const u8) ?SearchableEmbedType {
        inline for (@typeInfo(SearchableEmbedType).@"enum".field_values) |enum_value| {
            const tag: SearchableEmbedType = @fromBackingInt(@intCast(enum_value));
            if (std.mem.eql(u8, @tagName(tag), text)) return tag;
        }
        return null;
    }
};

pub const InboundSearchableEmbedType = json.InboundStringEnum(SearchableEmbedType);

/// Slack-compatible webhook embed field. The pinned schema allows an unusually
/// large 152133-character name and value; the bound is enforced rather than
/// truncated.
pub const WebhookSlackEmbedField = struct {
    name: ?[]const u8 = null,
    value: ?[]const u8 = null,
    @"inline": ?bool = null,

    pub const max_text_len = 152_133;

    pub fn validate(self: WebhookSlackEmbedField) Error!void {
        try optionalText(self.name, max_text_len, error.TextTooLong);
        try optionalText(self.value, max_text_len, error.TextTooLong);
    }
};

pub const RichEmbedThumbnail = struct {
    url: ?[]const u8 = null,
    width: ?i64 = null,
    height: ?i64 = null,
    placeholder: ?[]const u8 = null,
    placeholder_version: ?i64 = null,
    is_animated: ?bool = null,
    description: ?[]const u8 = null,

    pub fn validate(self: RichEmbedThumbnail) Error!void {
        try validateImage(self.url, self.placeholder, self.placeholder_version, self.description);
    }
};

fn validateImage(
    url: ?[]const u8,
    placeholder: ?[]const u8,
    placeholder_version: ?i64,
    description: ?[]const u8,
) Error!void {
    try optionalText(url, 2048, error.UrlTooLong);
    try optionalText(placeholder, 64, error.PlaceholderTooLong);
    try optionalText(description, 4096, error.TextTooLong);
    if (placeholder_version) |value| {
        if (value < 0 or value > 2_147_483_647) return error.InvalidPlaceholderVersion;
    }
}

fn optionalText(value: ?[]const u8, limit: usize, comptime err: Error) Error!void {
    if (value) |text| {
        if (text.len > limit) return err;
    }
}

test "message enums" {
    try std.testing.expectEqual(@as(u8, 55), @backingInt(MessageType.hd_streaming_upgraded));
    try std.testing.expectEqual(@as(u8, 46), @backingInt(MessageType.poll_result));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(PollLayoutTypes.default));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(ReactionTypes.burst));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(MessageShareCustomUserThemeBaseTheme.midnight));
    try std.testing.expectEqualStrings("party", @tagName(EmbeddedActivityLocationKind.party));
    try std.testing.expectEqualStrings("roles", @tagName(AllowedMentionTypes.roles));
}

test "rich embed field and image validation" {
    try (RichEmbedField{ .name = "n", .value = "v" }).validate();
    const long_name: [257]u8 = @splat('x');
    try std.testing.expectError(
        error.TextTooLong,
        (RichEmbedField{ .name = &long_name, .value = "v" }).validate(),
    );
    try std.testing.expectError(
        error.InvalidPlaceholderVersion,
        (RichEmbedImage{ .placeholder_version = -1 }).validate(),
    );
    const long_placeholder: [65]u8 = @splat('p');
    try std.testing.expectError(
        error.PlaceholderTooLong,
        (RichEmbedThumbnail{ .placeholder = &long_placeholder }).validate(),
    );
}

test "rich embed video and slack field validation" {
    try (RichEmbedVideo{
        .url = "https://x/v.mp4",
        .width = 640,
        .height = 360,
        .is_animated = true,
        .description = "clip",
    }).validate();
    try std.testing.expectError(
        error.InvalidPlaceholderVersion,
        (RichEmbedVideo{ .placeholder_version = 2_147_483_648 }).validate(),
    );

    try (WebhookSlackEmbedField{ .name = "n", .value = "v", .@"inline" = true }).validate();
    const long_name: [152_133]u8 = @splat('n');
    try (WebhookSlackEmbedField{ .name = &long_name }).validate();
    const long_value: [152_134]u8 = @splat('v');
    try std.testing.expectError(
        error.TextTooLong,
        (WebhookSlackEmbedField{ .value = &long_value }).validate(),
    );
}

test "searchable embed types use exact wire strings" {
    try std.testing.expectEqualStrings("image", @tagName(SearchableEmbedType.image));
    try std.testing.expectEqualStrings("gif", @tagName(SearchableEmbedType.gif));
    try std.testing.expectEqual(@as(?SearchableEmbedType, null), SearchableEmbedType.parseWire("future"));

    var parsed = try std.json.parseFromSlice(InboundSearchableEmbedType, std.testing.allocator, "\"video\"", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?SearchableEmbedType, .video), parsed.value.known());
}

test "unknown inbound message enums are retained" {
    var parsed = try std.json.parseFromSlice(InboundMessageType, std.testing.allocator, "250", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?MessageType, null), parsed.value.known());
}

// Batch 3 message request/response objects.
pub const BlockMessageAction = struct {
    type: shared.AutomodActionType,
    metadata: ?BlockMessageActionMetadata = null,
};

pub const BlockMessageActionResponse = struct {
    type: json.InboundEnum(shared.AutomodActionType),
    metadata: BlockMessageActionMetadataResponse,
};

pub const DefaultReactionEmojiResponse = struct {
    emoji_id: ?Snowflake,
    emoji_name: ?[]const u8,
};

pub const MediaGalleryItemForMessageRequest = struct {
    media: components.UnfurledMediaRequest,
    description: ?[]const u8 = null,
    spoiler: ?bool = null,
};

pub const MessageActivityResponse = struct {
    type: json.InboundEnum(users.ActivityActionTypes),
    party_id: ?[]const u8 = null,
};

pub const MessageAllowedMentionsRequest = struct {
    parse: ?[]const AllowedMentionTypes = null,
    replied_user: ?bool = null,
    roles: ?[]const Snowflake = null,
    users: ?[]const Snowflake = null,
};

pub const MessageAttachmentRequest = struct {
    id: Snowflake,
    description: ?[]const u8 = null,
    duration_secs: ?f64 = null,
    filename: ?[]const u8 = null,
    is_spoiler: ?bool = null,
    title: ?[]const u8 = null,
    waveform: ?[]const u8 = null,
};

pub const MessageCallResponse = struct {
    participants: []const Snowflake,
    ended_timestamp: ?[]const u8 = null,
};

pub const MessageEmbedImageResponse = struct {
    content_type: ?[]const u8 = null,
    description: ?[]const u8 = null,
    flags: ?u32 = null,
    height: ?i32 = null,
    placeholder: ?[]const u8 = null,
    placeholder_version: ?i32 = null,
    proxy_url: ?[]const u8 = null,
    url: ?[]const u8 = null,
    width: ?i32 = null,
};

/// Pinned schemas are identical; recorded alias rather than a duplicate struct.
pub const MessageEmbedVideoResponse = MessageEmbedImageResponse;

pub const MessageReactionEmojiResponse = struct {
    id: ?Snowflake,
    name: ?[]const u8,
    animated: ?bool = null,
};

pub const MessageReferenceRequest = struct {
    message_id: Snowflake,
    channel_id: ?Snowflake = null,
    fail_if_not_exists: ?bool = null,
    guild_id: ?Snowflake = null,
    type: ?MessageReferenceType = null,
};

pub const MessageReferenceResponse = struct {
    type: InboundMessageReferenceType,
    channel_id: Snowflake,
    guild_id: ?Snowflake = null,
    message_id: ?Snowflake = null,
};

pub const MessageStickerItemResponse = struct {
    id: Snowflake,
    name: []const u8,
    format_type: json.InboundEnum(resources.StickerFormatTypes),
};

pub const PollEmoji = struct {
    animated: ?bool = null,
    id: ?Snowflake = null,
    name: ?[]const u8 = null,
};

pub const PollEmojiCreateRequest = PollEmoji;

pub const PollResultsResponse = struct {
    answer_counts: []const PollResultsEntryResponse,
    is_finalized: bool,
};

pub const RichEmbed = struct {
    audio: ?RichEmbedAudio = null,
    author: ?RichEmbedAuthor = null,
    color: ?i32 = null,
    description: ?[]const u8 = null,
    fields: ?[]const RichEmbedField = null,
    footer: ?RichEmbedFooter = null,
    image: ?RichEmbedImage = null,
    provider: ?RichEmbedProvider = null,
    thumbnail: ?RichEmbedThumbnail = null,
    timestamp: ?[]const u8 = null,
    title: ?[]const u8 = null,
    type: ?[]const u8 = null,
    url: ?[]const u8 = null,
    video: ?RichEmbedVideo = null,
};

pub const UpdateDefaultReactionEmojiRequest = struct {
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
};

pub const WebhookSlackEmbed = struct {
    author_icon: ?[]const u8 = null,
    author_link: ?[]const u8 = null,
    author_name: ?[]const u8 = null,
    color: ?i32 = null,
    fields: ?[]const WebhookSlackEmbedField = null,
    footer: ?[]const u8 = null,
    footer_icon: ?[]const u8 = null,
    image_url: ?[]const u8 = null,
    pretext: ?[]const u8 = null,
    text: ?[]const u8 = null,
    thumb_url: ?[]const u8 = null,
    title: ?[]const u8 = null,
    title_link: ?[]const u8 = null,
    ts: ?[]const u8 = null,
};

pub const EmbeddedActivityInstance = struct {
    application_id: Snowflake,
    instance_id: Snowflake,
    launch_id: Snowflake,
    /// Raw map mapped to guild/private channel location models.
    location: std.json.Value,
    /// Raw user list; no owned activity-user model is assigned here.
    users: []const std.json.Value,
};

pub const MessageReactionResponse = struct {
    emoji: MessageReactionEmojiResponse,
    count: i32,
    count_details: MessageReactionCountDetailsResponse,
    burst_colors: []const []const u8,
    me_burst: bool,
    me: bool,
};

pub const PollMedia = struct {
    emoji: ?PollEmoji = null,
    text: ?[]const u8 = null,
};

pub const PollMediaCreateRequest = struct {
    emoji: ?PollEmojiCreateRequest = null,
    text: ?[]const u8 = null,
};

pub const PollMediaResponse = struct {
    emoji: ?MessageReactionEmojiResponse = null,
    text: ?[]const u8 = null,
};

pub const PollAnswerCreateRequest = struct {
    poll_media: PollMediaCreateRequest,
};

pub const PollAnswerResponse = struct {
    answer_id: i32,
    poll_media: PollMediaResponse,
};

pub const LobbyMessageResponse = struct {
    id: Snowflake,
    type: InboundMessageType,
    content: []const u8,
    lobby_id: Snowflake,
    channel_id: Snowflake,
    author: users.UserResponse,
    flags: u64,
    application_id: ?Snowflake = null,
    lobby_member: ?MessageLobbyMemberResponse = null,
    metadata: ?std.json.Value = null,
    moderation_metadata: ?std.json.Value = null,
};

pub const PollAnswerDetailsResponse = struct {
    users: []const users.UserResponse,
};

pub const PollCreateRequest = struct {
    question: PollMedia,
    answers: []const PollAnswerCreateRequest,
    allow_multiselect: ?bool = null,
    duration: ?i32 = null,
    layout_type: ?PollLayoutTypes = null,
};

pub const PollResponse = struct {
    question: PollMediaResponse,
    answers: []const PollAnswerResponse,
    expiry: []const u8,
    allow_multiselect: bool,
    layout_type: InboundPollLayoutTypes,
    results: PollResultsResponse,
};

pub const AttachmentResponse = struct {
    id: Snowflake,
    filename: []const u8,
    size: i64,
    url: []const u8,
    proxy_url: []const u8,
    /// Raw map mapped to `applications.ApplicationResponse`.
    application: ?std.json.Value = null,
    clip_created_at: ?[]const u8 = null,
    clip_participants: ?[]const users.UserResponse = null,
    content_type: ?[]const u8 = null,
    description: ?[]const u8 = null,
    duration_secs: ?f64 = null,
    ephemeral: ?bool = null,
    flags: ?u64 = null,
    height: ?i32 = null,
    placeholder: ?[]const u8 = null,
    placeholder_version: ?i32 = null,
    title: ?[]const u8 = null,
    waveform: ?[]const u8 = null,
    width: ?i32 = null,
};

/// Identical property set in the pinned schema.
pub const MessageAttachmentResponse = AttachmentResponse;

pub const ActivitiesAttachmentResponse = struct {
    attachment: AttachmentResponse,
};

/// Components/embeds/poll/theme stay raw maps to avoid the messages ->
/// components/guilds import cycle; owning types are recorded in evidence.
pub const BaseCreateMessageCreateRequest = struct {
    allowed_mentions: ?std.json.Value = null,
    attachments: ?[]std.json.Value = null,
    components: ?[]std.json.Value = null,
    content: ?[]const u8 = null,
    embeds: ?[]std.json.Value = null,
    flags: ?u64 = null,
    poll: ?std.json.Value = null,
    shared_client_theme: ?std.json.Value = null,
    sticker_ids: ?[]const Snowflake = null,
};

pub const MessageCreateRequest = struct {
    allowed_mentions: ?std.json.Value = null,
    attachments: ?[]std.json.Value = null,
    components: ?[]std.json.Value = null,
    content: ?[]const u8 = null,
    embeds: ?[]std.json.Value = null,
    enforce_nonce: ?bool = null,
    flags: ?u64 = null,
    message_reference: ?MessageReferenceRequest = null,
    nonce: ?std.json.Value = null,
    poll: ?std.json.Value = null,
    shared_client_theme: ?std.json.Value = null,
    sticker_ids: ?[]const Snowflake = null,
    tts: ?bool = null,
};

/// Identical property set to MessageCreateRequest in the pinned schema.
pub const SDKMessageRequest = MessageCreateRequest;

pub const MessageEditRequestPartial = struct {
    allowed_mentions: ?std.json.Value = null,
    attachments: ?[]std.json.Value = null,
    components: ?[]std.json.Value = null,
    content: ?[]const u8 = null,
    embeds: ?[]std.json.Value = null,
    flags: ?u64 = null,
    sticker_ids: ?[]const Snowflake = null,
};

pub const MessageEmbedResponse = struct {
    type: []const u8,
    audio: ?MessageEmbedAudioResponse = null,
    author: ?MessageEmbedAuthorResponse = null,
    color: ?i32 = null,
    /// Raw container component maps mapped to components.ContainerComponentResponse.
    components: ?[]std.json.Value = null,
    description: ?[]const u8 = null,
    fields: ?[]const MessageEmbedFieldResponse = null,
    flags: ?u32 = null,
    footer: ?MessageEmbedFooterResponse = null,
    image: ?MessageEmbedImageResponse = null,
    provider: ?MessageEmbedProviderResponse = null,
    thumbnail: ?MessageEmbedImageResponse = null,
    timestamp: ?[]const u8 = null,
    title: ?[]const u8 = null,
    url: ?[]const u8 = null,
    video: ?MessageEmbedVideoResponse = null,
};

pub const MinimalContentMessageResponse = struct {
    type: InboundMessageType,
    content: []const u8,
    mentions: []const users.UserResponse,
    mention_roles: []const Snowflake,
    attachments: []const MessageAttachmentResponse,
    embeds: []const MessageEmbedResponse,
    timestamp: []const u8,
    edited_timestamp: ?[]const u8,
    flags: u64,
    /// Raw maps mapped to the typed message component responses.
    components: []std.json.Value,
    sticker_items: ?[]const MessageStickerItemResponse = null,
    /// Raw standard sticker maps mapped to resources.StandardStickerResponse.
    stickers: ?[]std.json.Value = null,
};

pub const MessageSnapshotResponse = struct {
    message: MinimalContentMessageResponse,
};

pub const BasicMessageResponse = struct {
    type: InboundMessageType,
    content: []const u8,
    mentions: []const users.UserResponse,
    mention_roles: []const Snowflake,
    attachments: []const MessageAttachmentResponse,
    embeds: []const MessageEmbedResponse,
    timestamp: []const u8,
    edited_timestamp: ?[]const u8,
    flags: u64,
    /// Raw maps mapped to typed message component responses.
    components: []std.json.Value,
    id: Snowflake,
    channel_id: Snowflake,
    author: users.UserResponse,
    pinned: bool,
    mention_everyone: bool,
    tts: bool,
    activity: ?MessageActivityResponse = null,
    /// Raw user map for the actor.
    actor: ?std.json.Value = null,
    /// Raw map mapped to applications.BasicApplicationResponseWithBot.
    application: ?std.json.Value = null,
    application_id: ?Snowflake = null,
    call: ?MessageCallResponse = null,
    /// Raw map mapped to interactions.MessageInteractionResponse.
    interaction: ?std.json.Value = null,
    /// Raw map mapped to interaction metadata responses.
    interaction_metadata: ?std.json.Value = null,
    lobby_member: ?MessageLobbyMemberResponse = null,
    /// Raw maps mapped to channels.MessageMentionChannelResponse.
    mention_channels: ?[]std.json.Value = null,
    message_reference: ?MessageReferenceResponse = null,
    message_snapshots: ?[]const MessageSnapshotResponse = null,
    nonce: ?std.json.Value = null,
    poll: ?PollResponse = null,
    position: ?i32 = null,
    /// Raw map mapped to shared.PurchaseNotificationResponse.
    purchase_notification: ?std.json.Value = null,
    /// Raw map mapped to interactions.ResolvedObjectsResponse.
    resolved: ?std.json.Value = null,
    /// Raw map mapped to guilds.MessageRoleSubscriptionDataResponse.
    role_subscription_data: ?std.json.Value = null,
    /// Raw map mapped to shared.CustomClientThemeResponse.
    shared_client_theme: ?std.json.Value = null,
    sticker_items: ?[]const MessageStickerItemResponse = null,
    /// Raw maps mapped to resources.StandardStickerResponse.
    stickers: ?[]std.json.Value = null,
    /// Raw map mapped to channels.ThreadResponse.
    thread: ?std.json.Value = null,
    webhook_id: ?Snowflake = null,
};

pub const MessageResponse = struct {
    type: InboundMessageType,
    content: []const u8,
    mentions: []const users.UserResponse,
    mention_roles: []const Snowflake,
    attachments: []const MessageAttachmentResponse,
    embeds: []const MessageEmbedResponse,
    timestamp: []const u8,
    edited_timestamp: ?[]const u8,
    flags: u64,
    components: []std.json.Value,
    id: Snowflake,
    channel_id: Snowflake,
    author: users.UserResponse,
    pinned: bool,
    mention_everyone: bool,
    tts: bool,
    activity: ?MessageActivityResponse = null,
    actor: ?std.json.Value = null,
    application: ?std.json.Value = null,
    application_id: ?Snowflake = null,
    call: ?MessageCallResponse = null,
    interaction: ?std.json.Value = null,
    interaction_metadata: ?std.json.Value = null,
    lobby_member: ?MessageLobbyMemberResponse = null,
    mention_channels: ?[]std.json.Value = null,
    message_reference: ?MessageReferenceResponse = null,
    message_snapshots: ?[]const MessageSnapshotResponse = null,
    nonce: ?std.json.Value = null,
    poll: ?PollResponse = null,
    position: ?i32 = null,
    purchase_notification: ?std.json.Value = null,
    reactions: ?[]const MessageReactionResponse = null,
    /// Raw map mapped to BasicMessageResponse/MessageResponse.
    referenced_message: ?std.json.Value = null,
    resolved: ?std.json.Value = null,
    role_subscription_data: ?std.json.Value = null,
    shared_client_theme: ?std.json.Value = null,
    sticker_items: ?[]const MessageStickerItemResponse = null,
    stickers: ?[]std.json.Value = null,
    thread: ?std.json.Value = null,
    webhook_id: ?Snowflake = null,
};

pub const SearchMessageResponse = struct {
    type: InboundMessageType,
    content: []const u8,
    mentions: []const users.UserResponse,
    mention_roles: []const Snowflake,
    attachments: []const MessageAttachmentResponse,
    embeds: []const MessageEmbedResponse,
    timestamp: []const u8,
    edited_timestamp: ?[]const u8,
    flags: u64,
    components: []std.json.Value,
    id: Snowflake,
    channel_id: Snowflake,
    author: users.UserResponse,
    pinned: bool,
    mention_everyone: bool,
    tts: bool,
    hit: bool,
    activity: ?MessageActivityResponse = null,
    actor: ?std.json.Value = null,
    application: ?std.json.Value = null,
    application_id: ?Snowflake = null,
    author_restriction_count: ?i32 = null,
    call: ?MessageCallResponse = null,
    forward_source_author_id: ?Snowflake = null,
    interaction: ?std.json.Value = null,
    interaction_metadata: ?std.json.Value = null,
    lobby_member: ?MessageLobbyMemberResponse = null,
    mention_channels: ?[]std.json.Value = null,
    message_reference: ?MessageReferenceResponse = null,
    message_snapshots: ?[]const MessageSnapshotResponse = null,
    nonce: ?std.json.Value = null,
    poll: ?PollResponse = null,
    position: ?i32 = null,
    purchase_notification: ?std.json.Value = null,
    reactions: ?[]const MessageReactionResponse = null,
    referenced_message: ?std.json.Value = null,
    resolved: ?std.json.Value = null,
    restriction_count: ?i32 = null,
    role_subscription_data: ?std.json.Value = null,
    shared_client_theme: ?std.json.Value = null,
    source_author_restriction_count: ?i32 = null,
    sticker_items: ?[]const MessageStickerItemResponse = null,
    stickers: ?[]std.json.Value = null,
    thread: ?std.json.Value = null,
    webhook_id: ?Snowflake = null,
};

pub const PinnedMessageResponse = struct {
    pinned_at: []const u8,
    message: MessageResponse,
};

pub const PinnedMessagesResponse = struct {
    items: []const PinnedMessageResponse,
    has_more: bool,
};
