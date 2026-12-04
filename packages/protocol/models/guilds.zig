//! Guilds wire contracts, dependency layer 0, batch 1.
//!
//! These models come from the pinned OpenAPI schema. Enums have strict outbound
//! types and tolerant inbound wrappers. Request types validate documented
//! bounds; response types preserve required-but-nullable fields with `Presence`.

const std = @import("std");
const json = @import("../json.zig");
const Timestamp = @import("../timestamp.zig").Timestamp;
const Snowflake = @import("../snowflake.zig").Snowflake;
const shared_models = @import("shared.zig");
const users = @import("users.zig");
const resources = @import("resources.zig");
const messages = @import("messages.zig");
const channels = @import("channels.zig");
const voice_control = @import("voice_control.zig");

pub const Error = error{
    MissingRequiredField,
    InvalidDeleteMessageSeconds,
    InvalidDeleteMessageDays,
    InvalidTimestamp,
    InvalidColor,
    PlatformNameTooLong,
    PlatformUsernameTooLong,
    TooManyMetadataEntries,
    InvalidMetadataValue,
};

pub const ApplicationIntegrationType = enum(u8) {
    guild_install = 0,
    user_install = 1,
};

pub const InboundApplicationIntegrationType = json.InboundEnum(ApplicationIntegrationType);

pub const AuditLogActionTypes = enum(u16) {
    guild_update = 1,
    channel_create = 10,
    channel_update = 11,
    channel_delete = 12,
    channel_overwrite_create = 13,
    channel_overwrite_update = 14,
    channel_overwrite_delete = 15,
    channel_position_update = 16,
    member_kick = 20,
    member_prune = 21,
    member_ban_add = 22,
    member_ban_remove = 23,
    member_update = 24,
    member_role_update = 25,
    member_move = 26,
    member_disconnect = 27,
    bot_add = 28,
    role_create = 30,
    role_update = 31,
    role_delete = 32,
    role_position_update = 33,
    invite_create = 40,
    invite_update = 41,
    invite_delete = 42,
    webhook_create = 50,
    webhook_update = 51,
    webhook_delete = 52,
    emoji_create = 60,
    emoji_update = 61,
    emoji_delete = 62,
    message_delete = 72,
    message_bulk_delete = 73,
    message_pin = 74,
    message_unpin = 75,
    integration_create = 80,
    integration_update = 81,
    integration_delete = 82,
    stage_instance_create = 83,
    stage_instance_update = 84,
    stage_instance_delete = 85,
    sticker_create = 90,
    sticker_update = 91,
    sticker_delete = 92,
    guild_scheduled_event_create = 100,
    guild_scheduled_event_update = 101,
    guild_scheduled_event_delete = 102,
    thread_create = 110,
    thread_update = 111,
    thread_delete = 112,
    application_command_permission_update = 121,
    soundboard_sound_create = 130,
    soundboard_sound_update = 131,
    soundboard_sound_delete = 132,
    auto_moderation_rule_create = 140,
    auto_moderation_rule_update = 141,
    auto_moderation_rule_delete = 142,
    auto_moderation_block_message = 143,
    auto_moderation_flag_to_channel = 144,
    auto_moderation_user_comm_disabled = 145,
    auto_moderation_quarantine_user = 146,
    creator_monetization_request_created = 150,
    creator_monetization_terms_accepted = 151,
    onboarding_prompt_create = 163,
    onboarding_prompt_update = 164,
    onboarding_prompt_delete = 165,
    onboarding_create = 166,
    onboarding_update = 167,
    guild_home_feature_item = 171,
    guild_home_remove_item = 172,
    harmful_links_blocked_message = 180,
    home_settings_create = 190,
    home_settings_update = 191,
    voice_channel_status_create = 192,
    voice_channel_status_delete = 193,
    guild_scheduled_event_exception_create = 200,
    guild_scheduled_event_exception_update = 201,
    guild_scheduled_event_exception_delete = 202,
    guild_profile_update = 211,
};

pub const InboundAuditLogActionTypes = json.InboundEnum(AuditLogActionTypes);

pub const GuildExplicitContentFilterTypes = enum(u8) {
    disabled = 0,
    members_without_roles = 1,
    all_members = 2,
};

pub const InboundGuildExplicitContentFilterTypes = json.InboundEnum(GuildExplicitContentFilterTypes);

pub const GuildFeatures = enum {
    ANIMATED_BANNER,
    ANIMATED_ICON,
    application_command_permissions_v2,
    AUTO_MODERATION,
    BANNER,
    COMMUNITY,
    CREATOR_MONETIZABLE_PROVISIONAL,
    CREATOR_STORE_PAGE,
    DEVELOPER_SUPPORT_SERVER,
    DISCOVERABLE,
    FEATURABLE,
    INVITES_DISABLED,
    INVITE_SPLASH,
    MEMBER_VERIFICATION_GATE_ENABLED,
    MORE_STICKERS,
    NEWS,
    PARTNERED,
    PREVIEW_ENABLED,
    RAID_ALERTS_DISABLED,
    PRUNE_REQUIRES_ADMIN,
    ROLE_ICONS,
    ROLE_SUBSCRIPTIONS_AVAILABLE_FOR_PURCHASE,
    ROLE_SUBSCRIPTIONS_ENABLED,
    TICKETED_EVENTS_ENABLED,
    VANITY_URL,
    VERIFIED,
    VIP_REGIONS,
    WELCOME_SCREEN_ENABLED,
    OFFICIAL_GAME_GUILD,
};

pub const InboundGuildFeatures = json.InboundStringEnum(GuildFeatures);

pub const GuildJoinRequestApplicationStatus = enum {
    STARTED,
    SUBMITTED,
    REJECTED,
    APPROVED,
};

pub const InboundGuildJoinRequestApplicationStatus = json.InboundStringEnum(GuildJoinRequestApplicationStatus);

pub const GuildMFALevel = enum(u8) {
    none = 0,
    elevated = 1,
};

pub const InboundGuildMFALevel = json.InboundEnum(GuildMFALevel);

pub const GuildMemberVerificationFormFieldType = enum {
    TERMS,
    TEXT_INPUT,
    PARAGRAPH,
    MULTIPLE_CHOICE,
};

pub const InboundGuildMemberVerificationFormFieldType = json.InboundStringEnum(GuildMemberVerificationFormFieldType);

pub const GuildNSFWContentLevel = enum(u8) {
    default = 0,
    explicit = 1,
    safe = 2,
    age_restricted = 3,
};

pub const InboundGuildNSFWContentLevel = json.InboundEnum(GuildNSFWContentLevel);

pub const GuildOnboardingMode = enum(u8) {
    onboarding_default = 0,
    onboarding_advanced = 1,
};

pub const InboundGuildOnboardingMode = json.InboundEnum(GuildOnboardingMode);

pub const GuildScheduledEventEntityTypes = enum(u8) {
    none = 0,
    stage_instance = 1,
    voice = 2,
    external = 3,
};

pub const InboundGuildScheduledEventEntityTypes = json.InboundEnum(GuildScheduledEventEntityTypes);

pub const GuildScheduledEventPrivacyLevels = enum(u8) {
    guild_only = 2,
};

pub const InboundGuildScheduledEventPrivacyLevels = json.InboundEnum(GuildScheduledEventPrivacyLevels);

pub const GuildScheduledEventStatuses = enum(u8) {
    scheduled = 1,
    active = 2,
    completed = 3,
    canceled = 4,
};

pub const InboundGuildScheduledEventStatuses = json.InboundEnum(GuildScheduledEventStatuses);

pub const GuildScheduledEventUserResponses = enum(u8) {
    uninterested = 0,
    interested = 1,
};

pub const InboundGuildScheduledEventUserResponses = json.InboundEnum(GuildScheduledEventUserResponses);

pub const GuildScheduledEventEntityMetadata = struct {
    location: ?[]const u8 = null,
};

/// Documented scheduled-event object. `recurrence_rule` stays raw because the
/// pinned schema still evolves; unknown fields are ignored by the parser.
pub const GuildScheduledEventResponse = struct {
    id: Snowflake,
    guild_id: Snowflake,
    channel_id: ?Snowflake,
    creator_id: ?Snowflake = null,
    name: []const u8,
    description: ?[]const u8,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8,
    privacy_level: InboundGuildScheduledEventPrivacyLevels,
    status: InboundGuildScheduledEventStatuses,
    entity_type: InboundGuildScheduledEventEntityTypes,
    entity_id: ?Snowflake,
    entity_metadata: ?GuildScheduledEventEntityMetadata = null,
    creator: ?users.UserResponse = null,
    user_count: ?i32 = null,
    image: ?[]const u8 = null,
    recurrence_rule: ?std.json.Value = null,
};

pub const IntegrationExpireBehaviorTypes = enum(u8) {
    remove_role = 0,
    kick = 1,
};

pub const InboundIntegrationExpireBehaviorTypes = json.InboundEnum(IntegrationExpireBehaviorTypes);

pub const ApplicationUserRoleConnectionResponse = struct {
    platform_name: []const u8,
    platform_username: json.Presence([]const u8) = .absent,
    /// `additionalProperties: string`; retained raw for batch 1.
    metadata: ?std.json.Value = null,
};

pub const AuditLogObjectChangeResponse = struct {
    key: json.Presence([]const u8) = .absent,
    new_value: ?std.json.Value = null,
    old_value: ?std.json.Value = null,

    pub fn validate(self: AuditLogObjectChangeResponse) Error!void {
        if (self.key.isAbsent()) return error.MissingRequiredField;
    }
};

pub const BanUserFromGuildRequest = struct {
    delete_message_seconds: ?i64 = null,
    delete_message_days: ?i64 = null,

    pub fn validate(self: BanUserFromGuildRequest) Error!void {
        if (self.delete_message_seconds) |value| {
            if (value < 0 or value > 604_800) return error.InvalidDeleteMessageSeconds;
        }
        if (self.delete_message_days) |value| {
            if (value < 0 or value > 7) return error.InvalidDeleteMessageDays;
        }
    }
};

pub const GuildIncidentActionsRequest = struct {
    invites_disabled_until: ?[]const u8 = null,
    dms_disabled_until: ?[]const u8 = null,

    pub fn validate(self: GuildIncidentActionsRequest) Error!void {
        if (self.invites_disabled_until) |value| {
            _ = Timestamp.parse(value) catch return error.InvalidTimestamp;
        }
        if (self.dms_disabled_until) |value| {
            _ = Timestamp.parse(value) catch return error.InvalidTimestamp;
        }
    }
};

pub const GuildIncidentsDataResponse = struct {
    invites_disabled_until: json.Presence([]const u8) = .absent,
    dms_disabled_until: json.Presence([]const u8) = .absent,

    pub fn validate(self: GuildIncidentsDataResponse) Error!void {
        if (self.invites_disabled_until.isAbsent()) return error.MissingRequiredField;
        if (self.dms_disabled_until.isAbsent()) return error.MissingRequiredField;
    }
};

pub const GuildPruneResponse = struct {
    pruned: json.Presence(i64) = .absent,

    pub fn validate(self: GuildPruneResponse) Error!void {
        if (self.pruned.isAbsent()) return error.MissingRequiredField;
    }
};

pub const GuildRoleColorsResponse = struct {
    primary_color: i64,
    secondary_color: ?i64 = null,
    tertiary_color: ?i64 = null,
};

pub const GuildTemplateRoleColorsResponse = struct {
    primary_color: i64,
    secondary_color: ?i64 = null,
    tertiary_color: ?i64 = null,
};

pub const IntegrationExpireGracePeriodTypes = enum(u8) {
    one_day = 1,
    three_days = 3,
    seven_days = 7,
    fourteen_days = 14,
    thirty_days = 30,
};

pub const InboundIntegrationExpireGracePeriodTypes = json.InboundEnum(IntegrationExpireGracePeriodTypes);

pub const IntegrationTypes = enum {
    discord,
    twitch,
    youtube,
    guild_subscription,

    pub fn parseWire(text: []const u8) ?IntegrationTypes {
        inline for (@typeInfo(IntegrationTypes).@"enum".field_values) |enum_value| {
            const tag: IntegrationTypes = @fromBackingInt(@intCast(enum_value));
            if (std.mem.eql(u8, @tagName(tag), text)) return tag;
        }
        return null;
    }
};

pub const InboundIntegrationTypes = json.InboundStringEnum(IntegrationTypes);

pub const LobbyGuildInviteResponse = struct {
    code: []const u8,
};

pub const OnboardingPromptType = enum(u8) {
    multiple_choice = 0,
    dropdown = 1,
};

pub const InboundOnboardingPromptType = json.InboundEnum(OnboardingPromptType);

pub const PremiumGuildTiers = enum(u8) {
    none = 0,
    tier_1 = 1,
    tier_2 = 2,
    tier_3 = 3,
};

pub const InboundPremiumGuildTiers = json.InboundEnum(PremiumGuildTiers);

pub const max_role_color: i64 = 0xFF_FF_FF;

/// Tri-color role gradient. Every channel is nullable; present values must be
/// within the documented 24-bit RGB range.
pub const RoleColors = struct {
    primary_color: ?i64 = null,
    secondary_color: ?i64 = null,
    tertiary_color: ?i64 = null,

    pub fn validate(self: RoleColors) Error!void {
        try validateColor(self.primary_color);
        try validateColor(self.secondary_color);
        try validateColor(self.tertiary_color);
    }
};

fn validateColor(value: ?i64) Error!void {
    if (value) |color| {
        if (color < 0 or color > max_role_color) return error.InvalidColor;
    }
}

pub const TeamMemberRoles = enum {
    admin,
    developer,
    read_only,

    pub fn parseWire(text: []const u8) ?TeamMemberRoles {
        inline for (@typeInfo(TeamMemberRoles).@"enum".field_values) |enum_value| {
            const tag: TeamMemberRoles = @fromBackingInt(@intCast(enum_value));
            if (std.mem.eql(u8, @tagName(tag), text)) return tag;
        }
        return null;
    }
};

pub const InboundTeamMemberRoles = json.InboundStringEnum(TeamMemberRoles);

/// The pinned schema has no properties. The audit-log reason is still required
/// by the endpoint and travels separately.
pub const UnbanUserFromGuildRequest = struct {};

pub const UpdateApplicationUserRoleConnectionRequest = struct {
    platform_name: ?[]const u8 = null,
    platform_username: ?[]const u8 = null,
    /// At most five string values, each 1-100 characters. Kept as a JSON object
    /// because the schema puts no fixed key set on it.
    metadata: ?std.json.Value = null,

    pub fn validate(self: UpdateApplicationUserRoleConnectionRequest) Error!void {
        if (self.platform_name) |value| {
            if (value.len > 50) return error.PlatformNameTooLong;
        }
        if (self.platform_username) |value| {
            if (value.len > 100) return error.PlatformUsernameTooLong;
        }
        if (self.metadata) |metadata| {
            if (metadata != .object) return error.InvalidMetadataValue;
            const map = metadata.object;
            if (map.count() > 5) return error.TooManyMetadataEntries;
            var iterator = map.iterator();
            while (iterator.next()) |entry| {
                const value = entry.value_ptr.*;
                if (value != .string) return error.InvalidMetadataValue;
                if (value.string.len == 0 or value.string.len > 100) return error.InvalidMetadataValue;
            }
        }
    }
};

pub const GuildScheduledEventExceptionCreateRequest = struct {
    scheduled_start_time: ?[]const u8 = null,
    scheduled_end_time: ?[]const u8 = null,
    original_scheduled_start_time: []const u8,
    is_canceled: ?bool = null,

    pub fn validate(self: GuildScheduledEventExceptionCreateRequest) Error!void {
        _ = Timestamp.parse(self.original_scheduled_start_time) catch return error.InvalidTimestamp;
        if (self.scheduled_start_time) |value| {
            _ = Timestamp.parse(value) catch return error.InvalidTimestamp;
        }
        if (self.scheduled_end_time) |value| {
            _ = Timestamp.parse(value) catch return error.InvalidTimestamp;
        }
    }
};

pub const GuildScheduledEventExceptionPatchRequestPartial = struct {
    scheduled_start_time: ?[]const u8 = null,
    scheduled_end_time: ?[]const u8 = null,
    is_canceled: ?bool = null,

    pub fn validate(self: GuildScheduledEventExceptionPatchRequestPartial) Error!void {
        if (self.scheduled_start_time) |value| {
            _ = Timestamp.parse(value) catch return error.InvalidTimestamp;
        }
        if (self.scheduled_end_time) |value| {
            _ = Timestamp.parse(value) catch return error.InvalidTimestamp;
        }
    }
};

test "documented enum values and unknown retention" {
    try std.testing.expectEqual(@as(u16, 211), @backingInt(AuditLogActionTypes.guild_profile_update));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(GuildScheduledEventStatuses.active));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(GuildScheduledEventPrivacyLevels.guild_only));
    try std.testing.expectEqualStrings("OFFICIAL_GAME_GUILD", @tagName(GuildFeatures.OFFICIAL_GAME_GUILD));
    try std.testing.expectEqualStrings("TEXT_INPUT", @tagName(GuildMemberVerificationFormFieldType.TEXT_INPUT));

    var unknown = try std.json.parseFromSlice(InboundAuditLogActionTypes, std.testing.allocator, "9999", .{});
    defer unknown.deinit();
    try std.testing.expectEqual(@as(?AuditLogActionTypes, null), unknown.value.known());
    try std.testing.expectEqual(@as(i64, 9999), unknown.value.raw.integer);
}

test "required nullable response fields are validated" {
    var change = try std.json.parseFromSlice(AuditLogObjectChangeResponse, std.testing.allocator,
        \\{"key":null,"new_value":1}
    , .{ .ignore_unknown_fields = true });
    defer change.deinit();
    try change.value.validate();

    var prune = try std.json.parseFromSlice(GuildPruneResponse, std.testing.allocator,
        \\{"pruned":null}
    , .{ .ignore_unknown_fields = true });
    defer prune.deinit();
    try prune.value.validate();

    var missing = try std.json.parseFromSlice(GuildPruneResponse, std.testing.allocator,
        \\{}
    , .{ .ignore_unknown_fields = true });
    defer missing.deinit();
    try std.testing.expectError(error.MissingRequiredField, missing.value.validate());
}

test "request bounds and timestamps" {
    try (BanUserFromGuildRequest{ .delete_message_seconds = 604_800 }).validate();
    try std.testing.expectError(
        error.InvalidDeleteMessageSeconds,
        (BanUserFromGuildRequest{ .delete_message_seconds = 604_801 }).validate(),
    );
    try std.testing.expectError(
        error.InvalidDeleteMessageDays,
        (BanUserFromGuildRequest{ .delete_message_days = 8 }).validate(),
    );
    try (GuildScheduledEventExceptionCreateRequest{
        .original_scheduled_start_time = "2024-01-01T00:00:00+00:00",
    }).validate();
    try std.testing.expectError(
        error.InvalidTimestamp,
        (GuildScheduledEventExceptionCreateRequest{ .original_scheduled_start_time = "not a time" }).validate(),
    );
}

test "role colors and connection response parse" {
    var colors = try std.json.parseFromSlice(GuildRoleColorsResponse, std.testing.allocator,
        \\{"primary_color":1,"secondary_color":null,"tertiary_color":3}
    , .{ .ignore_unknown_fields = true });
    defer colors.deinit();
    try std.testing.expectEqual(@as(i64, 1), colors.value.primary_color);
    try std.testing.expect(colors.value.secondary_color == null);

    var connection = try std.json.parseFromSlice(ApplicationUserRoleConnectionResponse, std.testing.allocator,
        \\{"platform_name":"steam","platform_username":"user","metadata":{"k":"v"}}
    , .{ .ignore_unknown_fields = true });
    defer connection.deinit();
    try std.testing.expectEqualStrings("steam", connection.value.platform_name);
}

test "guild batch 2 enums and wire strings" {
    try std.testing.expectEqual(@as(u8, 30), @backingInt(IntegrationExpireGracePeriodTypes.thirty_days));
    try std.testing.expectEqual(@as(u8, 0), @backingInt(OnboardingPromptType.multiple_choice));
    try std.testing.expectEqual(@as(u8, 3), @backingInt(PremiumGuildTiers.tier_3));
    try std.testing.expectEqualStrings("guild_subscription", @tagName(IntegrationTypes.guild_subscription));
    try std.testing.expectEqualStrings("read_only", @tagName(TeamMemberRoles.read_only));
    try std.testing.expectEqual(IntegrationTypes.youtube, IntegrationTypes.parseWire("youtube").?);
    try std.testing.expectEqual(TeamMemberRoles.admin, TeamMemberRoles.parseWire("admin").?);
    try std.testing.expectEqual(@as(?TeamMemberRoles, null), TeamMemberRoles.parseWire("Admin"));
}

test "role colors and role connection request validation" {
    try (RoleColors{ .primary_color = 0, .secondary_color = max_role_color }).validate();
    try std.testing.expectError(error.InvalidColor, (RoleColors{ .primary_color = -1 }).validate());
    try std.testing.expectError(error.InvalidColor, (RoleColors{ .tertiary_color = max_role_color + 1 }).validate());

    try (UpdateApplicationUserRoleConnectionRequest{
        .platform_name = "steam",
        .platform_username = "user",
    }).validate();
    const long_name: [51]u8 = @splat('n');
    try std.testing.expectError(
        error.PlatformNameTooLong,
        (UpdateApplicationUserRoleConnectionRequest{ .platform_name = &long_name }).validate(),
    );
    const long_username: [101]u8 = @splat('u');
    try std.testing.expectError(
        error.PlatformUsernameTooLong,
        (UpdateApplicationUserRoleConnectionRequest{ .platform_username = &long_username }).validate(),
    );
}

test "role connection metadata is bounded to five string values" {
    var ok = try std.json.parseFromSlice(UpdateApplicationUserRoleConnectionRequest, std.testing.allocator,
        \\{"platform_name":"steam","metadata":{"a":"1","b":"2","c":"3","d":"4","e":"5"}}
    , .{ .ignore_unknown_fields = true });
    defer ok.deinit();
    try ok.value.validate();

    var too_many = try std.json.parseFromSlice(UpdateApplicationUserRoleConnectionRequest, std.testing.allocator,
        \\{"metadata":{"a":"1","b":"2","c":"3","d":"4","e":"5","f":"6"}}
    , .{ .ignore_unknown_fields = true });
    defer too_many.deinit();
    try std.testing.expectError(error.TooManyMetadataEntries, too_many.value.validate());

    var empty_value = try std.json.parseFromSlice(UpdateApplicationUserRoleConnectionRequest, std.testing.allocator,
        \\{"metadata":{"a":""}}
    , .{ .ignore_unknown_fields = true });
    defer empty_value.deinit();
    try std.testing.expectError(error.InvalidMetadataValue, empty_value.value.validate());
}

// Batch 3 guild requests/responses (dependency layer 1).
pub const ApplicationRoleConnectionsMetadataItemRequest = struct {
    type: shared_models.MetadataItemTypes,
    key: []const u8,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
};

pub const ApplicationRoleConnectionsMetadataItemResponse = struct {
    type: json.InboundEnum(shared_models.MetadataItemTypes),
    key: []const u8,
    name: []const u8,
    description: []const u8,
    description_localizations: ?std.json.Value = null,
    name_localizations: ?std.json.Value = null,
};

pub const AuditLogEntryResponse = struct {
    id: Snowflake,
    action_type: InboundAuditLogActionTypes,
    user_id: ?Snowflake = null,
    target_id: ?Snowflake = null,
    changes: ?[]const AuditLogObjectChangeResponse = null,
    options: ?std.json.Value = null,
    reason: ?[]const u8 = null,
};

pub const BotAddGuildMemberRequest = struct {
    access_token: []const u8,
    deaf: ?bool = null,
    flags: ?i32 = null,
    mute: ?bool = null,
    nick: ?[]const u8 = null,
    roles: ?[]const Snowflake = null,
};

pub const BulkBanUsersRequest = struct {
    user_ids: []const Snowflake,
    delete_message_seconds: ?i32 = null,
};

pub const BulkBanUsersResponse = struct {
    banned_users: []const Snowflake,
    failed_users: []const Snowflake,
};

pub const ConnectedAccountGuildResponse = struct {
    id: Snowflake,
    name: []const u8,
    icon: ?[]const u8 = null,
};

pub const CreateGuildInviteRequest = struct {
    max_age: ?i32 = null,
    max_uses: ?i32 = null,
    role_ids: ?[]const Snowflake = null,
    target_application_id: ?Snowflake = null,
    target_type: ?resources.InviteTargetTypes = null,
    target_user_id: ?Snowflake = null,
    target_user_ids: ?[]const Snowflake = null,
    temporary: ?bool = null,
    unique: ?bool = null,
};

pub const CreateRoleRequest = struct {
    color: ?i64 = null,
    colors: ?RoleColors = null,
    hoist: ?bool = null,
    icon: ?[]const u8 = null,
    mentionable: ?bool = null,
    name: ?[]const u8 = null,
    permissions: ?[]const u8 = null,
    unicode_emoji: ?[]const u8 = null,
};

pub const GuildChannelLocation = struct {
    id: Snowflake,
    kind: messages.InboundEmbeddedActivityLocationKind,
    channel_id: Snowflake,
    guild_id: Snowflake,
};

pub const GuildPatchRequestPartial = struct {
    afk_channel_id: ?Snowflake = null,
    afk_timeout: ?shared_models.AfkTimeouts = null,
    banner: ?[]const u8 = null,
    default_message_notifications: ?users.UserNotificationSettings = null,
    description: ?[]const u8 = null,
    discovery_splash: ?[]const u8 = null,
    explicit_content_filter: ?GuildExplicitContentFilterTypes = null,
    features: ?[]const GuildFeatures = null,
    home_header: ?[]const u8 = null,
    icon: ?[]const u8 = null,
    name: ?[]const u8 = null,
    preferred_locale: ?shared_models.AvailableLocalesEnum = null,
    premium_progress_bar_enabled: ?bool = null,
    public_updates_channel_id: ?Snowflake = null,
    region: ?[]const u8 = null,
    rules_channel_id: ?Snowflake = null,
    safety_alerts_channel_id: ?Snowflake = null,
    splash: ?[]const u8 = null,
    system_channel_flags: ?i32 = null,
    system_channel_id: ?Snowflake = null,
    verification_level: ?shared_models.VerificationLevels = null,
};

pub const GuildProductPurchaseResponse = struct {
    listing_id: Snowflake,
    product_name: []const u8,
};

pub const GuildRoleTagsResponse = struct {
    available_for_purchase: ?bool = null,
    bot_id: ?Snowflake = null,
    guild_connections: ?bool = null,
    integration_id: ?Snowflake = null,
    premium_subscriber: ?bool = null,
    subscription_listing_id: ?Snowflake = null,
};

pub const GuildScheduledEventExceptionResponse = struct {
    event_id: Snowflake,
    event_exception_id: Snowflake,
    scheduled_start_time: []const u8,
    scheduled_end_time: ?[]const u8,
    is_canceled: bool,
};

pub const GuildSubscriptionIntegrationResponse = struct {
    type: InboundIntegrationTypes,
    name: []const u8,
    account: users.AccountResponse,
    enabled: bool,
    id: Snowflake,
};

pub const GuildTemplateChannelTags = struct {
    id: Snowflake,
    name: []const u8,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    moderated: ?bool = null,
};

pub const GuildTemplateRoleResponse = struct {
    id: Snowflake,
    name: []const u8,
    permissions: []const u8,
    color: i64,
    colors: GuildTemplateRoleColorsResponse,
    hoist: bool,
    mentionable: bool,
    icon: ?[]const u8 = null,
    unicode_emoji: ?[]const u8 = null,
};

pub const GuildWelcomeChannel = struct {
    channel_id: Snowflake,
    description: []const u8,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
};

pub const GuildWelcomeScreenChannelResponse = struct {
    channel_id: Snowflake,
    description: []const u8,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
};

pub const InviteGuildResponse = struct {
    id: Snowflake,
    name: []const u8,
    splash: ?[]const u8 = null,
    banner: ?[]const u8 = null,
    description: ?[]const u8 = null,
    icon: ?[]const u8 = null,
    features: []const InboundGuildFeatures,
    verification_level: json.InboundEnum(shared_models.VerificationLevels),
    vanity_url_code: ?[]const u8 = null,
    nsfw_level: InboundGuildNSFWContentLevel,
    nsfw: bool,
    premium_subscription_count: i32,
};

pub const InviteGuildRoleResponse = struct {
    id: Snowflake,
    name: []const u8,
    position: i32,
    color: i64,
    colors: GuildRoleColorsResponse,
    icon: ?[]const u8 = null,
    unicode_emoji: ?[]const u8 = null,
    permissions: ?[]const u8 = null,
};

pub const MessageRoleSubscriptionDataResponse = struct {
    role_subscription_listing_id: Snowflake,
    tier_name: []const u8,
    total_months_subscribed: i32,
    is_renewal: bool,
};

pub const MyGuildResponse = struct {
    id: Snowflake,
    name: []const u8,
    icon: ?[]const u8 = null,
    banner: ?[]const u8 = null,
    owner: bool,
    permissions: []const u8,
    features: []const InboundGuildFeatures,
    approximate_member_count: ?i32 = null,
    approximate_presence_count: ?i32 = null,
};

pub const OnboardingPromptOptionRequest = struct {
    title: []const u8,
    channel_ids: ?[]const Snowflake = null,
    description: ?[]const u8 = null,
    emoji_animated: ?bool = null,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]const u8 = null,
    id: ?Snowflake = null,
    role_ids: ?[]const Snowflake = null,
};

pub const PartialDiscordIntegrationResponse = struct {
    id: Snowflake,
    type: InboundIntegrationTypes,
    name: []const u8,
    account: users.AccountResponse,
    application_id: Snowflake,
};

pub const PartialExternalConnectionIntegrationResponse = struct {
    id: Snowflake,
    type: InboundIntegrationTypes,
    name: []const u8,
    account: users.AccountResponse,
};

pub const PartialGuildSubscriptionIntegrationResponse = struct {
    id: Snowflake,
    type: InboundIntegrationTypes,
    name: []const u8,
    account: users.AccountResponse,
};

pub const PruneGuildRequest = struct {
    compute_prune_count: ?bool = null,
    days: ?i32 = null,
    include_roles: ?[]const Snowflake = null,
};

pub const UpdateRolePositionsRequest = struct {
    id: Snowflake,
    position: ?i32 = null,
};

pub const UpdateRoleRequestPartial = struct {
    color: ?i64 = null,
    colors: ?RoleColors = null,
    hoist: ?bool = null,
    icon: ?[]const u8 = null,
    mentionable: ?bool = null,
    name: ?[]const u8 = null,
    permissions: ?[]const u8 = null,
    unicode_emoji: ?[]const u8 = null,
};

pub const UserPrimaryGuildResponse = struct {
    identity_guild_id: ?Snowflake,
    identity_enabled: ?bool,
    tag: ?[]const u8,
    badge: ?[]const u8,
};

pub const WebhookSourceGuildResponse = struct {
    id: Snowflake,
    icon: ?[]const u8,
    name: []const u8,
};

pub const WelcomeMessageResponse = struct {
    author_ids: []const Snowflake,
    message: []const u8,
};

pub const ApplicationIntegrationTypeConfiguration = struct {
    /// Raw map mapped to `applications.ApplicationOAuth2InstallParams`.
    oauth2_install_params: ?std.json.Value = null,
};

pub const ApplicationIntegrationTypeConfigurationResponse = struct {
    /// Raw map mapped to `applications.ApplicationOAuth2InstallParamsResponse`.
    oauth2_install_params: ?std.json.Value = null,
};

pub const ConnectedAccountIntegrationResponse = struct {
    id: []const u8,
    type: InboundIntegrationTypes,
    account: users.AccountResponse,
    guild: ConnectedAccountGuildResponse,
};

pub const CreateGuildChannelRequest = struct {
    name: []const u8,
    available_tags: ?[]const channels.CreateOrUpdateThreadTagRequest = null,
    bitrate: ?i32 = null,
    default_auto_archive_duration: ?channels.ThreadAutoArchiveDuration = null,
    default_forum_layout: ?channels.ForumLayout = null,
    default_reaction_emoji: ?messages.UpdateDefaultReactionEmojiRequest = null,
    default_sort_order: ?channels.ThreadSortOrder = null,
    default_tag_setting: ?channels.ThreadSearchTagSetting = null,
    default_thread_rate_limit_per_user: ?i32 = null,
    nsfw: ?bool = null,
    parent_id: ?Snowflake = null,
    permission_overwrites: ?[]const channels.ChannelPermissionOverwriteRequest = null,
    position: ?i32 = null,
    rate_limit_per_user: ?i32 = null,
    rtc_region: ?[]const u8 = null,
    topic: ?[]const u8 = null,
    type: ?channels.ChannelTypes = null,
    user_limit: ?i32 = null,
    video_quality_mode: ?shared_models.VideoQualityModes = null,
};

pub const GuildChannelResponse = struct {
    id: Snowflake,
    type: channels.InboundChannelTypes,
    flags: u64,
    guild_id: Snowflake,
    name: []const u8,
    position: i32,
    available_tags: ?[]const channels.ForumTagResponse = null,
    bitrate: ?i32 = null,
    default_auto_archive_duration: ?channels.InboundThreadAutoArchiveDuration = null,
    default_forum_layout: ?channels.InboundForumLayout = null,
    default_reaction_emoji: ?messages.DefaultReactionEmojiResponse = null,
    default_sort_order: ?channels.InboundThreadSortOrder = null,
    default_tag_setting: ?channels.InboundThreadSearchTagSetting = null,
    default_thread_rate_limit_per_user: ?i32 = null,
    last_message_id: ?Snowflake = null,
    last_pin_timestamp: ?[]const u8 = null,
    nsfw: ?bool = null,
    parent_id: ?Snowflake = null,
    permission_overwrites: ?[]const channels.ChannelPermissionOverwriteResponse = null,
    permissions: ?[]const u8 = null,
    rate_limit_per_user: ?i32 = null,
    rtc_region: ?[]const u8 = null,
    topic: ?[]const u8 = null,
    user_limit: ?i32 = null,
    video_quality_mode: ?shared_models.VideoQualityModes = null,
};

pub const GuildRoleResponse = struct {
    id: Snowflake,
    name: []const u8,
    permissions: []const u8,
    position: i32,
    color: i64,
    colors: GuildRoleColorsResponse,
    hoist: bool,
    managed: bool,
    mentionable: bool,
    icon: ?[]const u8,
    unicode_emoji: ?[]const u8,
    flags: i32,
    tags: ?GuildRoleTagsResponse = null,
};

pub const GuildTemplateChannelResponse = struct {
    id: Snowflake,
    type: channels.InboundChannelTypes,
    name: []const u8,
    position: i32,
    topic: ?[]const u8,
    bitrate: i32,
    user_limit: i32,
    nsfw: bool,
    rate_limit_per_user: i32,
    parent_id: ?Snowflake,
    default_auto_archive_duration: channels.InboundThreadAutoArchiveDuration,
    permission_overwrites: []const channels.ChannelPermissionOverwriteResponse,
    available_tags: []const GuildTemplateChannelTags,
    template: []const u8,
    default_reaction_emoji: ?messages.DefaultReactionEmojiResponse,
    default_thread_rate_limit_per_user: i32,
    default_sort_order: channels.InboundThreadSortOrder,
    default_forum_layout: channels.InboundForumLayout,
    default_tag_setting: channels.InboundThreadSearchTagSetting,
    theme_color: ?i32 = null,
};

pub const GuildWelcomeScreenResponse = struct {
    description: ?[]const u8,
    welcome_channels: []const GuildWelcomeScreenChannelResponse,
};

pub const OnboardingPromptOptionResponse = struct {
    id: Snowflake,
    title: []const u8,
    description: ?[]const u8,
    emoji: ?resources.SettingsEmojiResponse,
    role_ids: []const Snowflake,
    channel_ids: []const Snowflake,
};

pub const UpdateGuildChannelRequestPartial = struct {
    available_tags: ?[]const channels.UpdateThreadTagRequest = null,
    bitrate: ?i32 = null,
    default_auto_archive_duration: ?channels.ThreadAutoArchiveDuration = null,
    default_forum_layout: ?channels.ForumLayout = null,
    default_reaction_emoji: ?messages.UpdateDefaultReactionEmojiRequest = null,
    default_sort_order: ?channels.ThreadSortOrder = null,
    default_tag_setting: ?channels.ThreadSearchTagSetting = null,
    default_thread_rate_limit_per_user: ?i32 = null,
    flags: ?u64 = null,
    name: ?[]const u8 = null,
    nsfw: ?bool = null,
    parent_id: ?Snowflake = null,
    permission_overwrites: ?[]const channels.ChannelPermissionOverwriteRequest = null,
    position: ?i32 = null,
    rate_limit_per_user: ?i32 = null,
    rtc_region: ?[]const u8 = null,
    topic: ?[]const u8 = null,
    type: ?channels.ChannelTypes = null,
    user_limit: ?i32 = null,
    video_quality_mode: ?shared_models.VideoQualityModes = null,
};

pub const UpdateOnboardingPromptRequest = struct {
    id: Snowflake,
    title: []const u8,
    options: []const OnboardingPromptOptionRequest,
    in_onboarding: ?bool = null,
    required: ?bool = null,
    single_select: ?bool = null,
    type: ?OnboardingPromptType = null,
};

pub const WelcomeScreenPatchRequestPartial = struct {
    description: ?[]const u8 = null,
    enabled: ?bool = null,
    welcome_channels: ?[]const GuildWelcomeChannel = null,
};

pub const BasicGuildMemberResponse = struct {
    avatar: ?[]const u8,
    banner: ?[]const u8,
    communication_disabled_until: ?[]const u8,
    flags: i32,
    joined_at: []const u8,
    nick: ?[]const u8,
    pending: bool,
    premium_since: ?[]const u8,
    roles: []const Snowflake,
    avatar_decoration_data: ?users.UserAvatarDecorationResponse = null,
    collectibles: ?users.UserCollectiblesResponse = null,
};

pub const GuildHomeSettingsResponse = struct {
    guild_id: Snowflake,
    enabled: bool,
    new_member_actions: []const users.NewMemberActionResponse,
    resource_channels: []const channels.ResourceChannelResponse,
    welcome_message: ?WelcomeMessageResponse = null,
};

pub const GuildTemplateSnapshotResponse = struct {
    name: []const u8,
    description: ?[]const u8,
    region: ?[]const u8,
    verification_level: json.InboundEnum(shared_models.VerificationLevels),
    default_message_notifications: users.InboundUserNotificationSettings,
    explicit_content_filter: InboundGuildExplicitContentFilterTypes,
    preferred_locale: shared_models.AvailableLocalesEnum,
    afk_channel_id: ?Snowflake,
    afk_timeout: json.InboundEnum(shared_models.AfkTimeouts),
    system_channel_id: ?Snowflake,
    system_channel_flags: i32,
    roles: []const GuildTemplateRoleResponse,
    channels: []const GuildTemplateChannelResponse,
};

pub const OnboardingPromptResponse = struct {
    id: Snowflake,
    title: []const u8,
    options: []const OnboardingPromptOptionResponse,
    single_select: bool,
    required: bool,
    in_onboarding: bool,
    type: OnboardingPromptType,
};

pub const UpdateGuildOnboardingRequest = struct {
    default_channel_ids: ?[]const Snowflake = null,
    enabled: ?bool = null,
    mode: ?GuildOnboardingMode = null,
    prompts: ?[]const UpdateOnboardingPromptRequest = null,
};

pub const ExternalConnectionIntegrationResponse = struct {
    id: Snowflake,
    type: InboundIntegrationTypes,
    name: []const u8,
    account: users.AccountResponse,
    enabled: bool,
    user: users.UserResponse,
    enable_emoticons: ?bool = null,
    expire_behavior: ?json.InboundEnum(IntegrationExpireBehaviorTypes) = null,
    expire_grace_period: ?json.InboundEnum(IntegrationExpireGracePeriodTypes) = null,
    revoked: ?bool = null,
    role_id: ?Snowflake = null,
    subscriber_count: ?i32 = null,
    synced_at: ?[]const u8 = null,
    syncing: ?bool = null,
};

pub const GuildBanResponse = struct {
    user: users.UserResponse,
    reason: ?[]const u8,
};

/// A guild's vanity URL invitation. Discord returns 404 when the guild has no
/// vanity URL or the bot cannot view it; an empty `code` is not fabricated.
pub const VanityURLResponse = struct {
    code: []const u8,
    uses: i32,
};

pub const GuildIncomingWebhookResponse = struct {
    application_id: ?Snowflake,
    avatar: ?[]const u8,
    channel_id: Snowflake,
    id: Snowflake,
    name: ?[]const u8,
    type: json.InboundEnum(shared_models.WebhookTypes),
    guild_id: ?Snowflake = null,
    token: ?[]const u8 = null,
    url: ?[]const u8 = null,
    user: ?users.UserResponse = null,
};

pub const GuildJoinRequestResponse = struct {
    id: Snowflake,
    created_at: []const u8,
    reviewed_at: ?[]const u8,
    application_status: InboundGuildJoinRequestApplicationStatus,
    rejection_reason: ?[]const u8,
    guild_id: Snowflake,
    user_id: Snowflake,
    actioned_by_user: ?users.UserResponse = null,
    /// Raw maps mapped to shared verification form field models.
    form_responses: ?[]std.json.Value = null,
    user: ?users.UserResponse = null,
};

pub const GuildMemberResponse = struct {
    avatar: ?[]const u8,
    banner: ?[]const u8,
    communication_disabled_until: ?[]const u8,
    flags: i32,
    joined_at: []const u8,
    nick: ?[]const u8,
    pending: bool,
    premium_since: ?[]const u8,
    roles: []const Snowflake,
    user: users.UserResponse,
    mute: bool,
    deaf: bool,
    avatar_decoration_data: ?users.UserAvatarDecorationResponse = null,
    collectibles: ?users.UserCollectiblesResponse = null,
};

pub const GuildOnboardingResponse = struct {
    guild_id: Snowflake,
    prompts: []const OnboardingPromptResponse,
    default_channel_ids: []const Snowflake,
    enabled: bool,
    mode: GuildOnboardingMode,
};

pub const GuildStickerResponse = struct {
    id: Snowflake,
    name: []const u8,
    tags: []const u8,
    type: resources.StickerTypes,
    format_type: resources.StickerFormatTypes,
    description: ?[]const u8,
    available: bool,
    guild_id: Snowflake,
    user: ?users.UserResponse = null,
};

pub const GuildTemplateResponse = struct {
    code: []const u8,
    name: []const u8,
    description: ?[]const u8,
    usage_count: i32,
    creator_id: Snowflake,
    creator: users.UserResponse,
    created_at: []const u8,
    updated_at: []const u8,
    source_guild_id: Snowflake,
    serialized_source_guild: GuildTemplateSnapshotResponse,
    is_dirty: ?bool,
};

pub const IntegrationApplicationResponse = struct {
    id: Snowflake,
    name: []const u8,
    icon: ?[]const u8,
    description: []const u8,
    type: InboundApplicationIntegrationType,
    flags: u64,
    flags_new: u64,
    bot: ?users.UserResponse = null,
    cover_image: ?[]const u8 = null,
    primary_sku_id: ?Snowflake = null,
};

pub const PrivateGuildMemberResponse = struct {
    avatar: ?[]const u8,
    banner: ?[]const u8,
    communication_disabled_until: ?[]const u8,
    flags: i32,
    joined_at: []const u8,
    nick: ?[]const u8,
    pending: bool,
    premium_since: ?[]const u8,
    roles: []const Snowflake,
    user: users.UserResponse,
    mute: bool,
    deaf: bool,
    avatar_decoration_data: ?users.UserAvatarDecorationResponse = null,
    collectibles: ?users.UserCollectiblesResponse = null,
    permissions: ?[]const u8 = null,
};

pub const UserGuildOnboardingResponse = GuildOnboardingResponse;

pub const DiscordIntegrationResponse = struct {
    type: InboundIntegrationTypes,
    name: []const u8,
    account: users.AccountResponse,
    enabled: bool,
    id: Snowflake,
    application: IntegrationApplicationResponse,
    scopes: []const []const u8,
    user: ?users.UserResponse = null,
};

pub const GuildJoinRequestsListResponse = struct {
    guild_join_requests: []const GuildJoinRequestResponse,
    total: i32,
};

pub const GuildPreviewResponse = struct {
    id: Snowflake,
    name: []const u8,
    icon: ?[]const u8,
    description: ?[]const u8,
    home_header: ?[]const u8,
    splash: ?[]const u8,
    discovery_splash: ?[]const u8,
    features: []const InboundGuildFeatures,
    approximate_member_count: i32,
    approximate_presence_count: i32,
    emojis: []const resources.EmojiResponse,
    stickers: []const GuildStickerResponse,
};

pub const GuildResponse = struct {
    id: Snowflake,
    name: []const u8,
    icon: ?[]const u8,
    description: ?[]const u8,
    home_header: ?[]const u8,
    splash: ?[]const u8,
    discovery_splash: ?[]const u8,
    features: []const InboundGuildFeatures,
    banner: ?[]const u8,
    owner_id: ?Snowflake,
    application_id: ?Snowflake,
    region: ?[]const u8,
    afk_channel_id: ?Snowflake,
    afk_timeout: json.InboundEnum(shared_models.AfkTimeouts),
    system_channel_id: ?Snowflake,
    system_channel_flags: i32,
    widget_enabled: bool,
    widget_channel_id: ?Snowflake,
    verification_level: json.InboundEnum(shared_models.VerificationLevels),
    roles: []const GuildRoleResponse,
    default_message_notifications: users.InboundUserNotificationSettings,
    mfa_level: InboundGuildMFALevel,
    explicit_content_filter: InboundGuildExplicitContentFilterTypes,
    max_presences: ?i32,
    max_members: ?i32,
    max_stage_video_channel_users: ?i32,
    max_video_channel_users: ?i32,
    vanity_url_code: ?[]const u8,
    premium_tier: InboundPremiumGuildTiers,
    premium_subscription_count: i32,
    preferred_locale: shared_models.AvailableLocalesEnum,
    rules_channel_id: ?Snowflake,
    safety_alerts_channel_id: ?Snowflake,
    public_updates_channel_id: ?Snowflake,
    premium_progress_bar_enabled: bool,
    premium_progress_bar_enabled_user_updated_at: ?[]const u8 = null,
    nsfw: bool,
    nsfw_level: InboundGuildNSFWContentLevel,
    emojis: []const resources.EmojiResponse,
    stickers: []const GuildStickerResponse,
    incidents_data: ?GuildIncidentsDataResponse,
};

pub const GuildWithCountsResponse = struct {
    id: Snowflake,
    name: []const u8,
    icon: ?[]const u8,
    description: ?[]const u8,
    home_header: ?[]const u8,
    splash: ?[]const u8,
    discovery_splash: ?[]const u8,
    features: []const InboundGuildFeatures,
    banner: ?[]const u8,
    owner_id: ?Snowflake,
    application_id: ?Snowflake,
    region: ?[]const u8,
    afk_channel_id: ?Snowflake,
    afk_timeout: json.InboundEnum(shared_models.AfkTimeouts),
    system_channel_id: ?Snowflake,
    system_channel_flags: i32,
    widget_enabled: bool,
    widget_channel_id: ?Snowflake,
    verification_level: json.InboundEnum(shared_models.VerificationLevels),
    roles: []const GuildRoleResponse,
    default_message_notifications: users.InboundUserNotificationSettings,
    mfa_level: InboundGuildMFALevel,
    explicit_content_filter: InboundGuildExplicitContentFilterTypes,
    max_presences: ?i32,
    max_members: ?i32,
    max_stage_video_channel_users: ?i32,
    max_video_channel_users: ?i32,
    vanity_url_code: ?[]const u8,
    premium_tier: InboundPremiumGuildTiers,
    premium_subscription_count: i32,
    preferred_locale: shared_models.AvailableLocalesEnum,
    rules_channel_id: ?Snowflake,
    safety_alerts_channel_id: ?Snowflake,
    public_updates_channel_id: ?Snowflake,
    premium_progress_bar_enabled: bool,
    premium_progress_bar_enabled_user_updated_at: ?[]const u8 = null,
    nsfw: bool,
    nsfw_level: InboundGuildNSFWContentLevel,
    emojis: []const resources.EmojiResponse,
    stickers: []const GuildStickerResponse,
    incidents_data: ?GuildIncidentsDataResponse,
    approximate_member_count: ?i32 = null,
    approximate_presence_count: ?i32 = null,
};

pub const ListGuildSoundboardSoundsResponse = struct {
    items: []const voice_control.SoundboardSoundResponse,
};

pub const GuildAuditLogResponse = struct {
    audit_log_entries: []const AuditLogEntryResponse,
    users: []const users.UserResponse,
    /// Raw integration maps mapped to the partial integration response types.
    integrations: []std.json.Value,
    /// Raw webhook maps mapped to guild/channel/application webhook responses.
    webhooks: []std.json.Value,
    /// Raw scheduled-event maps mapped to resources/voice response types.
    guild_scheduled_events: []std.json.Value,
    threads: []const channels.ThreadResponse,
    /// Raw command maps mapped to commands.ApplicationCommandResponse.
    application_commands: []std.json.Value,
    /// Raw automod rule maps mapped to shared/users rule responses.
    auto_moderation_rules: []std.json.Value,
};

pub const GuildInviteResponse = struct {
    type: resources.InboundInviteTypes,
    code: []const u8,
    expires_at: ?[]const u8,
    guild: InviteGuildResponse,
    guild_id: Snowflake,
    channel: channels.InviteChannelResponse,
    approximate_member_count: ?i32 = null,
    approximate_presence_count: ?i32 = null,
    created_at: ?[]const u8 = null,
    flags: ?i32 = null,
    guild_scheduled_event: ?resources.ScheduledEventResponse = null,
    inviter: ?users.UserResponse = null,
    is_contact: ?bool = null,
    is_nickname_changeable: ?bool = null,
    max_age: ?i32 = null,
    max_uses: ?i32 = null,
    roles: ?[]const InviteGuildRoleResponse = null,
    /// Raw map mapped to applications.InviteApplicationResponse.
    target_application: ?std.json.Value = null,
    target_channel_id: ?Snowflake = null,
    target_message_id: ?Snowflake = null,
    target_type: ?resources.InviteTargetTypes = null,
    target_user: ?users.UserResponse = null,
    temporary: ?bool = null,
    uses: ?i32 = null,
};

pub const GuildSearchResponse = struct {
    messages: []const messages.SearchMessageResponse,
    doing_deep_historical_index: bool,
    total_results: i32,
    documents_indexed: ?i32 = null,
    members: ?[]const users.UserResponse = null,
    threads: ?[]const channels.ThreadResponse = null,
};
