//! Channels wire contracts, dependency layer 0, batch 1.
//!
//! The pinned schema's `ChannelPermissionOverwrites` is the overwrite *type*
//! enum (role/member), not the overwrite object.

const std = @import("std");
const json = @import("../json.zig");

pub const ChannelPermissionOverwrites = enum(u8) {
    role = 0,
    member = 1,
};

pub const InboundChannelPermissionOverwrites = json.InboundEnum(ChannelPermissionOverwrites);

pub const ChannelTypes = enum(u8) {
    guild_text = 0,
    dm = 1,
    guild_voice = 2,
    group_dm = 3,
    guild_category = 4,
    guild_announcement = 5,
    announcement_thread = 10,
    public_thread = 11,
    private_thread = 12,
    guild_stage_voice = 13,
    guild_directory = 14,
    guild_forum = 15,
};

pub const InboundChannelTypes = json.InboundEnum(ChannelTypes);

pub const ForumLayout = enum(u8) {
    default = 0,
    list = 1,
    grid = 2,
};

pub const InboundForumLayout = json.InboundEnum(ForumLayout);

pub const ThreadAutoArchiveDuration = enum(u16) {
    one_hour = 60,
    one_day = 1440,
    three_day = 4320,
    seven_day = 10080,
};

pub const InboundThreadAutoArchiveDuration = json.InboundEnum(ThreadAutoArchiveDuration);

pub const ThreadSearchTagSetting = enum {
    match_all,
    match_some,
};

pub const InboundThreadSearchTagSetting = json.InboundStringEnum(ThreadSearchTagSetting);

pub const ThreadSortOrder = enum(u8) {
    latest_activity = 0,
    creation_date = 1,
};

pub const InboundThreadSortOrder = json.InboundEnum(ThreadSortOrder);

pub const ThreadSortingMode = enum {
    relevance,
    creation_time,
    last_message_time,
    archive_time,
};

pub const InboundThreadSortingMode = json.InboundStringEnum(ThreadSortingMode);

test "documented channel enum values" {
    try std.testing.expectEqual(@as(u8, 0), @backingInt(ChannelTypes.guild_text));
    try std.testing.expectEqual(@as(u8, 15), @backingInt(ChannelTypes.guild_forum));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(ChannelPermissionOverwrites.member));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(ForumLayout.grid));
    try std.testing.expectEqual(@as(u16, 10080), @backingInt(ThreadAutoArchiveDuration.seven_day));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(ThreadSortOrder.creation_date));
    try std.testing.expectEqualStrings("match_some", @tagName(ThreadSearchTagSetting.match_some));
    try std.testing.expectEqualStrings("archive_time", @tagName(ThreadSortingMode.archive_time));
}

test "unknown inbound channel enums are retained" {
    var integer = try std.json.parseFromSlice(InboundChannelTypes, std.testing.allocator, "99", .{});
    defer integer.deinit();
    try std.testing.expectEqual(@as(?ChannelTypes, null), integer.value.known());

    var string = try std.json.parseFromSlice(InboundThreadSortingMode, std.testing.allocator, "\"future_mode\"", .{});
    defer string.deinit();
    try std.testing.expectEqual(@as(?ThreadSortingMode, null), string.value.known());
    try std.testing.expectEqualStrings("future_mode", string.value.raw);
}

// Batch 2 response/request objects. Slices are borrowed from the parsed JSON.
const Snowflake = @import("../snowflake.zig").Snowflake;
const messages = @import("messages.zig");
const shared_models = @import("shared.zig");

/// Shared inbound permission-bitfield parser from the event layer.
pub const PermissionBits = @import("../events/shared.zig").PermissionBits;

pub const ChannelFollowerResponse = struct {
    channel_id: Snowflake,
    webhook_id: Snowflake,
};

pub const ChannelPermissionOverwriteRequest = struct {
    id: Snowflake,
    allow: ?[]const u8 = null,
    deny: ?[]const u8 = null,
    type: ?InboundChannelPermissionOverwrites = null,
};

pub const ChannelPermissionOverwriteResponse = struct {
    id: Snowflake,
    type: InboundChannelPermissionOverwrites,
    allow: PermissionBits,
    deny: PermissionBits,
};

pub const CreateOrUpdateThreadTagRequest = struct {
    name: []const u8,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    moderated: ?bool = null,
};

pub const CreatePrivateChannelRequest = struct {
    access_tokens: ?[]const []const u8 = null,
    nicks: ?std.json.Value = null,
    recipient_id: ?Snowflake = null,
};

pub const CreateTextThreadWithMessageRequest = struct {
    name: []const u8,
    auto_archive_duration: ?ThreadAutoArchiveDuration = null,
    rate_limit_per_user: ?i32 = null,
};

pub const CreateTextThreadWithoutMessageRequest = struct {
    name: []const u8,
    auto_archive_duration: ?ThreadAutoArchiveDuration = null,
    invitable: ?bool = null,
    rate_limit_per_user: ?i32 = null,
    type: ?InboundChannelTypes = null,
};

pub const FlagToChannelActionMetadata = struct {
    channel_id: Snowflake,
};

pub const FlagToChannelActionMetadataResponse = struct {
    channel_id: Snowflake,
};

pub const ForumTagResponse = struct {
    id: Snowflake,
    name: []const u8,
    moderated: bool,
    /// Required but nullable in the schema.
    emoji_id: ?Snowflake,
    emoji_name: ?[]const u8,
};

pub const InviteChannelRecipientResponse = struct {
    id: Snowflake,
    username: []const u8,
    avatar: ?[]const u8,
};

pub const MessageMentionChannelResponse = struct {
    id: Snowflake,
    name: []const u8,
    type: InboundChannelTypes,
    guild_id: Snowflake,
};

pub const PrivateChannelLocation = struct {
    id: Snowflake,
    kind: messages.InboundEmbeddedActivityLocationKind,
    channel_id: Snowflake,
};

pub const ThreadMetadataResponse = struct {
    archived: bool,
    archive_timestamp: []const u8,
    auto_archive_duration: InboundThreadAutoArchiveDuration,
    locked: bool,
    create_timestamp: ?[]const u8 = null,
    invitable: ?bool = null,
};

pub const UpdateThreadRequestPartial = struct {
    applied_tags: ?[]const Snowflake = null,
    archived: ?bool = null,
    auto_archive_duration: ?ThreadAutoArchiveDuration = null,
    bitrate: ?i32 = null,
    flags: ?i32 = null,
    invitable: ?bool = null,
    locked: ?bool = null,
    name: ?[]const u8 = null,
    rate_limit_per_user: ?i32 = null,
    rtc_region: ?[]const u8 = null,
    user_limit: ?i32 = null,
    video_quality_mode: ?shared_models.VideoQualityModes = null,
};

pub const UpdateThreadTagRequest = struct {
    name: []const u8,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    id: ?Snowflake = null,
    moderated: ?bool = null,
};

pub const WebhookSourceChannelResponse = struct {
    id: Snowflake,
    name: []const u8,
};

pub const WidgetChannel = struct {
    id: Snowflake,
    name: []const u8,
    position: i32,
};

const resources = @import("resources.zig");
const users = @import("users.zig");

pub const FlagToChannelAction = struct {
    type: shared_models.AutomodActionType,
    metadata: FlagToChannelActionMetadata,
};

pub const FlagToChannelActionResponse = struct {
    type: json.InboundEnum(shared_models.AutomodActionType),
    metadata: FlagToChannelActionMetadataResponse,
};

pub const InviteChannelResponse = struct {
    id: Snowflake,
    type: InboundChannelTypes,
    name: []const u8,
    icon: ?[]const u8 = null,
    nsfw: ?bool = null,
    recipients: ?[]const InviteChannelRecipientResponse = null,
};

pub const ResourceChannelResponse = struct {
    channel_id: Snowflake,
    title: []const u8,
    description: []const u8,
    emoji: ?resources.SettingsEmojiResponse = null,
    icon: ?[]const u8 = null,
};

pub const ChannelFollowerWebhookResponse = struct {
    application_id: ?Snowflake,
    avatar: ?[]const u8,
    channel_id: Snowflake,
    id: Snowflake,
    name: ?[]const u8,
    type: json.InboundEnum(shared_models.WebhookTypes),
    guild_id: ?Snowflake = null,
    source_channel: ?WebhookSourceChannelResponse = null,
    /// Raw map mapped to `guilds.WebhookSourceGuildResponse`.
    source_guild: ?std.json.Value = null,
    user: ?users.UserResponse = null,
};

pub const PrivateChannelResponse = struct {
    id: Snowflake,
    type: InboundChannelTypes,
    flags: u64,
    recipients: []users.UserResponse,
    last_message_id: ?Snowflake = null,
    last_pin_timestamp: ?[]const u8 = null,
};

pub const PrivateGroupChannelResponse = struct {
    id: Snowflake,
    type: InboundChannelTypes,
    flags: u64,
    recipients: []users.UserResponse,
    name: ?[]const u8,
    icon: ?[]const u8,
    owner_id: ?Snowflake,
    application_id: ?Snowflake = null,
    last_message_id: ?Snowflake = null,
    last_pin_timestamp: ?[]const u8 = null,
    managed: ?bool = null,
};

pub const ThreadMemberResponse = struct {
    id: Snowflake,
    user_id: Snowflake,
    join_timestamp: []const u8,
    flags: i32,
    /// Raw map mapped to `guilds.GuildMemberResponse`.
    member: ?std.json.Value = null,
};

pub const CreatedThreadResponse = struct {
    id: Snowflake,
    type: InboundChannelTypes,
    flags: u64,
    guild_id: Snowflake,
    name: []const u8,
    owner_id: Snowflake,
    thread_metadata: std.json.Value,
    message_count: i32,
    member_count: i32,
    total_message_sent: i32,
    applied_tags: ?[]const Snowflake = null,
    bitrate: ?i32 = null,
    last_message_id: ?Snowflake = null,
    last_pin_timestamp: ?[]const u8 = null,
    member: ?ThreadMemberResponse = null,
    parent_id: ?Snowflake = null,
    permissions: ?[]const u8 = null,
    rate_limit_per_user: ?i32 = null,
    rtc_region: ?[]const u8 = null,
    user_limit: ?i32 = null,
    video_quality_mode: ?shared_models.VideoQualityModes = null,
};

/// Identical property set to CreatedThreadResponse in the pinned schema.
pub const ThreadResponse = CreatedThreadResponse;

pub const CreateForumThreadRequest = struct {
    name: []const u8,
    message: messages.BaseCreateMessageCreateRequest,
    applied_tags: ?[]const Snowflake = null,
    auto_archive_duration: ?ThreadAutoArchiveDuration = null,
    rate_limit_per_user: ?i32 = null,
};

pub const ThreadSearchResponse = struct {
    threads: []const ThreadResponse,
    members: []const ThreadMemberResponse,
    has_more: bool,
    total_results: i32,
    first_messages: ?[]const messages.MessageResponse = null,
};

pub const ThreadsResponse = struct {
    threads: []const ThreadResponse,
    members: []const ThreadMemberResponse,
    has_more: bool,
    first_messages: ?[]const messages.MessageResponse = null,
};
