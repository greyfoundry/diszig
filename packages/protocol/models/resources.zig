//! Resources wire contracts, dependency layer 0, batch 1.

const std = @import("std");
const json = @import("../json.zig");
const Snowflake = @import("../snowflake.zig").Snowflake;
const shared = @import("shared.zig");
const users = @import("users.zig");

pub const Error = error{
    InvalidMaxAge,
    InvalidStickerType,
};

pub const CreateGroupDMInviteRequest = struct {
    /// Null means never expire.
    max_age: ?i64 = null,

    pub fn validate(self: CreateGroupDMInviteRequest) Error!void {
        if (self.max_age) |seconds| {
            if (seconds < 1 or seconds > 2_592_000) return error.InvalidMaxAge;
        }
    }
};

pub const InviteTargetTypes = enum(u8) {
    stream = 1,
    embedded_application = 2,
    role_subscriptions_purchase = 3,
};

pub const InboundInviteTargetTypes = json.InboundEnum(InviteTargetTypes);

pub const InviteTypes = enum(u8) {
    guild = 0,
    group_dm = 1,
    friend = 2,
};

pub const InboundInviteTypes = json.InboundEnum(InviteTypes);

pub const ScheduledEventUserCountResponse = struct {
    guild_scheduled_event_count: i32,
    /// Map of exception id to subscribed user count. The key set is open ended,
    /// so the raw JSON object is retained rather than flattened into a list.
    guild_scheduled_event_exception_counts: std.json.Value,
};

pub const StickerFormatTypes = enum(u8) {
    png = 1,
    apng = 2,
    lottie = 3,
    gif = 4,
};

pub const InboundStickerFormatTypes = json.InboundEnum(StickerFormatTypes);

pub const StickerTypes = enum(u8) {
    standard = 1,
    guild = 2,
};

pub const InboundStickerTypes = json.InboundEnum(StickerTypes);

pub const SettingsEmojiResponse = struct {
    id: ?Snowflake,
    name: ?[]const u8,
    animated: bool,
};

pub const StandardStickerResponse = struct {
    id: Snowflake,
    name: []const u8,
    tags: []const u8,
    type: StickerTypes,
    format_type: ?StickerFormatTypes,
    description: ?[]const u8,
    pack_id: Snowflake,
    sort_value: i32,

    pub fn validate(self: StandardStickerResponse) Error!void {
        if (self.type != .standard) return error.InvalidStickerType;
    }
};

test "resource enum values" {
    try std.testing.expectEqual(@as(u8, 3), @backingInt(InviteTargetTypes.role_subscriptions_purchase));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(InviteTypes.friend));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(StickerFormatTypes.gif));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(StickerTypes.guild));
}

test "group DM invite max age bounds" {
    try (CreateGroupDMInviteRequest{}).validate();
    try (CreateGroupDMInviteRequest{ .max_age = 1 }).validate();
    try (CreateGroupDMInviteRequest{ .max_age = 2_592_000 }).validate();
    try std.testing.expectError(error.InvalidMaxAge, (CreateGroupDMInviteRequest{ .max_age = 0 }).validate());
    try std.testing.expectError(error.InvalidMaxAge, (CreateGroupDMInviteRequest{ .max_age = 2_592_001 }).validate());
}

test "unknown inbound resource enum is retained" {
    var parsed = try std.json.parseFromSlice(InboundStickerFormatTypes, std.testing.allocator, "99", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?StickerFormatTypes, null), parsed.value.known());
    try std.testing.expectEqual(@as(i64, 99), parsed.value.raw.integer);
}

test "settings emoji and standard sticker parse" {
    var emoji = try std.json.parseFromSlice(SettingsEmojiResponse, std.testing.allocator,
        \\{"id":null,"name":null,"animated":false}
    , .{ .ignore_unknown_fields = true });
    defer emoji.deinit();
    try std.testing.expectEqual(@as(?Snowflake, null), emoji.value.id);
    try std.testing.expect(!emoji.value.animated);

    var sticker = try std.json.parseFromSlice(StandardStickerResponse, std.testing.allocator,
        \\{"id":"1","name":"wave","tags":"wave","type":1,"format_type":1,"description":null,"pack_id":"2","sort_value":3}
    , .{ .ignore_unknown_fields = true });
    defer sticker.deinit();
    try sticker.value.validate();
    try std.testing.expectEqual(StickerTypes.standard, sticker.value.type);
    try std.testing.expectEqual(@as(i32, 3), sticker.value.sort_value);

    try std.testing.expectError(
        error.InvalidStickerType,
        (StandardStickerResponse{
            .id = sticker.value.id,
            .name = "n",
            .tags = "t",
            .type = .guild,
            .format_type = .png,
            .description = null,
            .pack_id = sticker.value.pack_id,
            .sort_value = 0,
        }).validate(),
    );
}

pub const StickerPackResponse = struct {
    id: Snowflake,
    sku_id: Snowflake,
    name: []const u8,
    description: []const u8,
    stickers: []const StandardStickerResponse,
    banner_asset_id: ?Snowflake = null,
    cover_sticker_id: ?Snowflake = null,
};

pub const ExternalScheduledEventCreateRequest = struct {
    name: []const u8,
    scheduled_start_time: []const u8,
    privacy_level: i32,
    entity_type: i32,
    entity_metadata: shared.EntityMetadataExternal,
    channel_id: ?Snowflake = null,
    description: ?[]const u8 = null,
    image: ?[]const u8 = null,
    recurrence_rule: ?shared.RecurrenceRule = null,
    scheduled_end_time: ?[]const u8 = null,
};

pub const ExternalScheduledEventPatchRequestPartial = struct {
    channel_id: ?Snowflake = null,
    description: ?[]const u8 = null,
    entity_metadata: ?shared.EntityMetadataExternal = null,
    entity_type: ?i32 = null,
    image: ?[]const u8 = null,
    name: ?[]const u8 = null,
    privacy_level: ?i32 = null,
    recurrence_rule: ?shared.RecurrenceRule = null,
    scheduled_end_time: ?[]const u8 = null,
    scheduled_start_time: ?[]const u8 = null,
    status: ?i32 = null,
};

pub const StickerPackCollectionResponse = struct {
    sticker_packs: []const StickerPackResponse,
};

pub const EmojiResponse = struct {
    id: Snowflake,
    name: []const u8,
    roles: []const Snowflake,
    require_colons: bool,
    managed: bool,
    animated: bool,
    available: bool,
    user: ?users.UserResponse = null,
};

pub const FriendInviteResponse = struct {
    type: InboundInviteTypes,
    code: []const u8,
    expires_at: ?[]const u8,
    /// Raw map mapped to `channels.InviteChannelResponse`.
    channel: std.json.Value,
    created_at: ?[]const u8 = null,
    flags: ?i32 = null,
    friends_count: ?i32 = null,
    inviter: ?users.UserResponse = null,
    is_contact: ?bool = null,
    max_age: ?i32 = null,
    max_uses: ?i32 = null,
    uses: ?i32 = null,
};

pub const GroupDMInviteResponse = struct {
    type: InboundInviteTypes,
    code: []const u8,
    expires_at: ?[]const u8,
    /// Raw map mapped to `channels.InviteChannelResponse`.
    channel: std.json.Value,
    approximate_member_count: ?i32 = null,
    created_at: ?[]const u8 = null,
    inviter: ?users.UserResponse = null,
    max_age: ?i32 = null,
};

pub const ScheduledEventUserResponse = struct {
    guild_scheduled_event_id: Snowflake,
    user_id: Snowflake,
    /// 0 = interested, 1 = going (guilds GuildScheduledEventUserResponses).
    response: i32,
    guild_scheduled_event_exception_id: ?Snowflake = null,
    /// Raw map mapped to `guilds.GuildMemberResponse`.
    member: ?std.json.Value = null,
    user: ?users.UserResponse = null,
};

pub const ExternalScheduledEventResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: []const u8,
    description: ?[]const u8,
    channel_id: ?Snowflake,
    creator_id: ?Snowflake,
    image: ?[]const u8,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8,
    status: i32,
    entity_type: i32,
    entity_id: ?Snowflake,
    recurrence_rule: ?shared.RecurrenceRuleResponse,
    privacy_level: i32,
    /// Raw maps mapped to guilds.GuildScheduledEventExceptionResponse.
    guild_scheduled_event_exceptions: ?[]std.json.Value,
    entity_metadata: ?shared.EntityMetadataExternalResponse,
    creator: ?users.UserResponse = null,
    user_count: ?i32 = null,
    user_rsvp: ?ScheduledEventUserResponse = null,
};

pub const ScheduledEventResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: []const u8,
    description: ?[]const u8,
    channel_id: ?Snowflake,
    creator_id: ?Snowflake,
    image: ?[]const u8,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8,
    status: i32,
    entity_type: i32,
    entity_id: ?Snowflake,
    recurrence_rule: ?shared.RecurrenceRuleResponse,
    privacy_level: i32,
    /// Raw maps mapped to guilds.GuildScheduledEventExceptionResponse.
    guild_scheduled_event_exceptions: ?[]std.json.Value,
    creator: ?users.UserResponse = null,
    user_count: ?i32 = null,
    user_rsvp: ?ScheduledEventUserResponse = null,
};
