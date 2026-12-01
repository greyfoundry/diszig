//! Guilds model batch 1 contracts.

const std = @import("std");
const diszig = @import("diszig");
const guilds = diszig.protocol.models.guilds;

test "every listed schema is exported" {
    _ = guilds.ApplicationIntegrationType;
    _ = guilds.ApplicationUserRoleConnectionResponse;
    _ = guilds.AuditLogActionTypes;
    _ = guilds.AuditLogObjectChangeResponse;
    _ = guilds.BanUserFromGuildRequest;
    _ = guilds.GuildExplicitContentFilterTypes;
    _ = guilds.GuildFeatures;
    _ = guilds.GuildIncidentActionsRequest;
    _ = guilds.GuildIncidentsDataResponse;
    _ = guilds.GuildJoinRequestApplicationStatus;
    _ = guilds.GuildMFALevel;
    _ = guilds.GuildMemberVerificationFormFieldType;
    _ = guilds.GuildNSFWContentLevel;
    _ = guilds.GuildOnboardingMode;
    _ = guilds.GuildPruneResponse;
    _ = guilds.GuildRoleColorsResponse;
    _ = guilds.GuildScheduledEventEntityTypes;
    _ = guilds.GuildScheduledEventExceptionCreateRequest;
    _ = guilds.GuildScheduledEventExceptionPatchRequestPartial;
    _ = guilds.GuildScheduledEventPrivacyLevels;
    _ = guilds.GuildScheduledEventStatuses;
    _ = guilds.GuildScheduledEventUserResponses;
    _ = guilds.GuildTemplateRoleColorsResponse;
    _ = guilds.IntegrationExpireBehaviorTypes;
    _ = guilds.IntegrationExpireGracePeriodTypes;
    _ = guilds.IntegrationTypes;
    _ = guilds.LobbyGuildInviteResponse;
    _ = guilds.OnboardingPromptType;
    _ = guilds.PremiumGuildTiers;
    _ = guilds.RoleColors;
    _ = guilds.TeamMemberRoles;
    _ = guilds.UnbanUserFromGuildRequest;
    _ = guilds.UpdateApplicationUserRoleConnectionRequest;
}

test "enum values match the pinned schema" {
    try std.testing.expectEqual(@as(u8, 0), @backingInt(guilds.ApplicationIntegrationType.guild_install));
    try std.testing.expectEqual(@as(u16, 211), @backingInt(guilds.AuditLogActionTypes.guild_profile_update));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(guilds.GuildExplicitContentFilterTypes.all_members));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(guilds.GuildMFALevel.elevated));
    try std.testing.expectEqual(@as(u8, 3), @backingInt(guilds.GuildNSFWContentLevel.age_restricted));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(guilds.GuildOnboardingMode.onboarding_advanced));
    try std.testing.expectEqual(@as(u8, 3), @backingInt(guilds.GuildScheduledEventEntityTypes.external));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(guilds.GuildScheduledEventPrivacyLevels.guild_only));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(guilds.GuildScheduledEventStatuses.canceled));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(guilds.GuildScheduledEventUserResponses.interested));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(guilds.IntegrationExpireBehaviorTypes.kick));
    try std.testing.expectEqualStrings("COMMUNITY", @tagName(guilds.GuildFeatures.COMMUNITY));
    try std.testing.expectEqualStrings("TEXT_INPUT", @tagName(guilds.GuildMemberVerificationFormFieldType.TEXT_INPUT));
}

test "unknown inbound enums are retained" {
    var integer = try std.json.parseFromSlice(guilds.InboundGuildNSFWContentLevel, std.testing.allocator, "99", .{});
    defer integer.deinit();
    try std.testing.expectEqual(@as(?guilds.GuildNSFWContentLevel, null), integer.value.known());

    var string = try std.json.parseFromSlice(guilds.InboundGuildFeatures, std.testing.allocator, "\"FUTURE_FEATURE\"", .{});
    defer string.deinit();
    try std.testing.expectEqual(@as(?guilds.GuildFeatures, null), string.value.known());
    try std.testing.expectEqualStrings("FUTURE_FEATURE", string.value.raw);
}

test "required nullable response fields are validated" {
    var change = try std.json.parseFromSlice(guilds.AuditLogObjectChangeResponse, std.testing.allocator,
        \\{"key":null}
    , .{ .ignore_unknown_fields = true });
    defer change.deinit();
    try change.value.validate();

    var incidents = try std.json.parseFromSlice(guilds.GuildIncidentsDataResponse, std.testing.allocator,
        \\{"invites_disabled_until":"2024-01-01T00:00:00+00:00","dms_disabled_until":null}
    , .{ .ignore_unknown_fields = true });
    defer incidents.deinit();
    try incidents.value.validate();

    var missing = try std.json.parseFromSlice(guilds.GuildIncidentsDataResponse, std.testing.allocator,
        \\{}
    , .{ .ignore_unknown_fields = true });
    defer missing.deinit();
    try std.testing.expectError(error.MissingRequiredField, missing.value.validate());
}

test "request bounds and timestamps" {
    try (guilds.BanUserFromGuildRequest{ .delete_message_seconds = 604_800 }).validate();
    try std.testing.expectError(
        error.InvalidDeleteMessageSeconds,
        (guilds.BanUserFromGuildRequest{ .delete_message_seconds = 604_801 }).validate(),
    );
    try std.testing.expectError(
        error.InvalidDeleteMessageDays,
        (guilds.BanUserFromGuildRequest{ .delete_message_days = 8 }).validate(),
    );
    try (guilds.GuildScheduledEventExceptionCreateRequest{
        .original_scheduled_start_time = "2024-01-01T00:00:00+00:00",
        .scheduled_start_time = "2024-01-02T00:00:00+00:00",
    }).validate();
    try std.testing.expectError(
        error.InvalidTimestamp,
        (guilds.GuildScheduledEventExceptionCreateRequest{ .original_scheduled_start_time = "bad" }).validate(),
    );
}

fn parseChange(allocator: std.mem.Allocator, payload: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const value = try std.json.parseFromSliceLeaky(guilds.AuditLogObjectChangeResponse, arena.allocator(), payload, .{
        .ignore_unknown_fields = true,
    });
    try value.validate();
}

test "allocation failure while parsing owned change fields is leak free" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        parseChange,
        .{"{\"key\":\"name\",\"new_value\":\"x\",\"old_value\":\"y\"}"},
    );
}

test "guild batch 2 exports validate" {
    try std.testing.expectEqual(@as(u8, 14), @backingInt(guilds.IntegrationExpireGracePeriodTypes.fourteen_days));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(guilds.OnboardingPromptType.dropdown));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(guilds.PremiumGuildTiers.tier_2));
    try std.testing.expectEqual(guilds.IntegrationTypes.discord, guilds.IntegrationTypes.parseWire("discord").?);
    try std.testing.expectEqual(guilds.TeamMemberRoles.developer, guilds.TeamMemberRoles.parseWire("developer").?);

    try (guilds.RoleColors{ .primary_color = guilds.max_role_color }).validate();
    try std.testing.expectError(
        error.InvalidColor,
        (guilds.RoleColors{ .secondary_color = guilds.max_role_color + 1 }).validate(),
    );

    var invite = try std.json.parseFromSlice(guilds.LobbyGuildInviteResponse, std.testing.allocator,
        \\{"code":"abc"}
    , .{ .ignore_unknown_fields = true });
    defer invite.deinit();
    try std.testing.expectEqualStrings("abc", invite.value.code);

    try (guilds.UpdateApplicationUserRoleConnectionRequest{
        .platform_name = "steam",
        .platform_username = "player",
    }).validate();
}

fn parseRoleConnection(allocator: std.mem.Allocator, payload: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const value = try std.json.parseFromSliceLeaky(guilds.UpdateApplicationUserRoleConnectionRequest, arena.allocator(), payload, .{
        .ignore_unknown_fields = true,
    });
    try value.validate();
}

test "allocation failure while parsing role connection metadata is leak free" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        parseRoleConnection,
        .{"{\"platform_name\":\"steam\",\"platform_username\":\"player\",\"metadata\":{\"a\":\"1\",\"b\":\"2\"}}"},
    );
}

test "guilds batch 3 audit, invite and my-guild models" {
    var entry = try std.json.parseFromSlice(guilds.AuditLogEntryResponse, std.testing.allocator,
        \\{"id":"1","action_type":10,"user_id":"2","target_id":"3","changes":[],"reason":"why"}
    , .{ .ignore_unknown_fields = true });
    defer entry.deinit();
    try std.testing.expectEqualStrings("why", entry.value.reason.?);

    var invite_guild = try std.json.parseFromSlice(guilds.InviteGuildResponse, std.testing.allocator,
        \\{"id":"1","name":"Guild","splash":null,"banner":null,"description":null,"icon":null,"features":[],"verification_level":0,"vanity_url_code":null,"nsfw_level":0,"nsfw":false,"premium_subscription_count":0}
    , .{ .ignore_unknown_fields = true });
    defer invite_guild.deinit();
    try std.testing.expectEqualStrings("Guild", invite_guild.value.name);

    var mine = try std.json.parseFromSlice(guilds.MyGuildResponse, std.testing.allocator,
        \\{"id":"1","name":"Mine","icon":null,"banner":null,"owner":true,"permissions":"8","features":[]}
    , .{ .ignore_unknown_fields = true });
    defer mine.deinit();
    try std.testing.expectEqual(true, mine.value.owner);
}

test "guilds batch 3 requests and templates" {
    const invite = guilds.CreateGuildInviteRequest{ .max_age = 60, .temporary = true };
    try std.testing.expectEqual(@as(i32, 60), invite.max_age.?);

    const ban = guilds.BulkBanUsersRequest{ .user_ids = &.{}, .delete_message_seconds = 0 };
    try std.testing.expectEqual(@as(usize, 0), ban.user_ids.len);

    var role = try std.json.parseFromSlice(guilds.GuildTemplateRoleResponse, std.testing.allocator,
        \\{"id":"1","name":"Mod","permissions":"8","color":0,"colors":{"primary_color":0,"secondary_color":null,"tertiary_color":null},"hoist":false,"mentionable":true,"icon":null,"unicode_emoji":null}
    , .{ .ignore_unknown_fields = true });
    defer role.deinit();
    try std.testing.expectEqualStrings("Mod", role.value.name);
}

test "guilds batch 4 integrations, role updates and welcome models" {
    var integration = try std.json.parseFromSlice(guilds.PartialExternalConnectionIntegrationResponse, std.testing.allocator,
        \\{"id":"1","type":"twitch","name":"twitch","account":{"id":"2","name":"acct"}}
    , .{ .ignore_unknown_fields = true });
    defer integration.deinit();
    try std.testing.expectEqualStrings("twitch", integration.value.name);

    const prune = guilds.PruneGuildRequest{ .days = 7, .compute_prune_count = true };
    try std.testing.expectEqual(@as(i32, 7), prune.days.?);

    const positions = [_]guilds.UpdateRolePositionsRequest{.{ .id = try diszig.Snowflake.parse("1"), .position = 2 }};
    try std.testing.expectEqual(@as(i32, 2), positions[0].position.?);

    const role_update = guilds.UpdateRoleRequestPartial{ .name = "New", .mentionable = true };
    try std.testing.expectEqualStrings("New", role_update.name.?);

    var welcome = try std.json.parseFromSlice(guilds.WelcomeMessageResponse, std.testing.allocator,
        \\{"author_ids":["1","2"],"message":"hi"}
    , .{ .ignore_unknown_fields = true });
    defer welcome.deinit();
    try std.testing.expectEqual(@as(usize, 2), welcome.value.author_ids.len);
}

test "guilds batch 5 channel, role and onboarding models" {
    var channel = try std.json.parseFromSlice(guilds.GuildChannelResponse, std.testing.allocator,
        \\{"id":"1","type":0,"flags":0,"guild_id":"2","name":"general","position":0}
    , .{ .ignore_unknown_fields = true });
    defer channel.deinit();
    try std.testing.expectEqualStrings("general", channel.value.name);

    var role = try std.json.parseFromSlice(guilds.GuildRoleResponse, std.testing.allocator,
        \\{"id":"1","name":"Mod","permissions":"8","position":1,"color":0,"colors":{"primary_color":0,"secondary_color":null,"tertiary_color":null},"hoist":false,"managed":false,"mentionable":true,"icon":null,"unicode_emoji":null,"flags":0}
    , .{ .ignore_unknown_fields = true });
    defer role.deinit();
    try std.testing.expectEqualStrings("Mod", role.value.name);

    const create = guilds.CreateGuildChannelRequest{ .name = "new", .type = .guild_text };
    try std.testing.expectEqualStrings("new", create.name);

    const prompt = guilds.UpdateOnboardingPromptRequest{
        .id = try diszig.Snowflake.parse("1"),
        .title = "Pick",
        .options = &.{},
    };
    try std.testing.expectEqualStrings("Pick", prompt.title);
}

test "guilds batch 6 member, home, template and onboarding models" {
    var member = try std.json.parseFromSlice(guilds.BasicGuildMemberResponse, std.testing.allocator,
        \\{"avatar":null,"banner":null,"communication_disabled_until":null,"flags":0,"joined_at":"2024-01-01T00:00:00Z","nick":null,"pending":false,"premium_since":null,"roles":[]}
    , .{ .ignore_unknown_fields = true });
    defer member.deinit();
    try std.testing.expectEqual(@as(usize, 0), member.value.roles.len);

    const onboarding = guilds.UpdateGuildOnboardingRequest{ .enabled = true, .mode = .onboarding_default };
    try std.testing.expectEqual(true, onboarding.enabled.?);
}

test "guilds batch 7 member, ban, sticker and template models" {
    var member = try std.json.parseFromSlice(guilds.GuildMemberResponse, std.testing.allocator,
        \\{"avatar":null,"banner":null,"communication_disabled_until":null,"flags":0,"joined_at":"2024-01-01T00:00:00Z","nick":null,"pending":false,"premium_since":null,"roles":[],"user":{"id":"1","username":"u","avatar":null,"discriminator":"0","public_flags":0,"flags":0,"global_name":null,"primary_guild":null},"mute":false,"deaf":false}
    , .{ .ignore_unknown_fields = true });
    defer member.deinit();
    try std.testing.expectEqualStrings("u", member.value.user.username);

    var ban = try std.json.parseFromSlice(guilds.GuildBanResponse, std.testing.allocator,
        \\{"user":{"id":"1","username":"u","avatar":null,"discriminator":"0","public_flags":0,"flags":0,"global_name":null,"primary_guild":null},"reason":"spam"}
    , .{ .ignore_unknown_fields = true });
    defer ban.deinit();
    try std.testing.expectEqualStrings("spam", ban.value.reason.?);

    const onboarding = guilds.GuildOnboardingResponse{
        .guild_id = try diszig.Snowflake.parse("1"),
        .prompts = &.{},
        .default_channel_ids = &.{},
        .enabled = true,
        .mode = .onboarding_default,
    };
    try std.testing.expectEqual(true, onboarding.enabled);
}

test "guilds batch 8 preview, integration and soundboard models" {
    var preview = try std.json.parseFromSlice(guilds.GuildPreviewResponse, std.testing.allocator,
        \\{"id":"1","name":"Guild","icon":null,"description":null,"home_header":null,"splash":null,"discovery_splash":null,"features":[],"approximate_member_count":1,"approximate_presence_count":1,"emojis":[],"stickers":[]}
    , .{ .ignore_unknown_fields = true });
    defer preview.deinit();
    try std.testing.expectEqualStrings("Guild", preview.value.name);

    var list = try std.json.parseFromSlice(guilds.GuildJoinRequestsListResponse, std.testing.allocator,
        \\{"guild_join_requests":[],"total":0}
    , .{ .ignore_unknown_fields = true });
    defer list.deinit();
    try std.testing.expectEqual(@as(i32, 0), list.value.total);
}

test "guilds batch 9 audit log response" {
    var log = try std.json.parseFromSlice(guilds.GuildAuditLogResponse, std.testing.allocator,
        \\{"audit_log_entries":[],"users":[],"integrations":[],"webhooks":[],"guild_scheduled_events":[],"threads":[],"application_commands":[],"auto_moderation_rules":[]}
    , .{ .ignore_unknown_fields = true });
    defer log.deinit();
    try std.testing.expectEqual(@as(usize, 0), log.value.audit_log_entries.len);
}

test "guilds batch 10 guild search response" {
    var search = try std.json.parseFromSlice(guilds.GuildSearchResponse, std.testing.allocator,
        \\{"messages":[],"doing_deep_historical_index":false,"total_results":0}
    , .{ .ignore_unknown_fields = true });
    defer search.deinit();
    try std.testing.expectEqual(@as(i32, 0), search.value.total_results);
}
