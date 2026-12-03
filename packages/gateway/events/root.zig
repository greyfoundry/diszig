//! Gateway dispatch event surface.
//!
//! READY, RESUMED and the channel event batch are typed. Every other event is
//! delivered as `Raw` with the original gateway envelope. EVENT-* packages add
//! typed payloads without changing the queue or ordering contract.
//!
//! `decode` takes an arena allocator: typed slices borrow from that arena and
//! remain valid until the dispatcher ends the callback. `Raw` slices borrow the
//! dispatcher's payload copy for the same duration.

const std = @import("std");
const protocol = @import("protocol");

pub const channels = @import("channels.zig");
pub const commands = @import("commands.zig");
pub const guilds = @import("guilds.zig");
pub const integrations = @import("integrations.zig");
pub const interactions = @import("interactions.zig");
pub const invites = @import("invites.zig");
pub const members = @import("members.zig");
pub const messages = @import("messages.zig");
pub const reactions = @import("reactions.zig");
pub const polls = @import("polls.zig");
pub const users = @import("users.zig");
pub const webhooks = @import("webhooks.zig");
pub const scheduled = @import("scheduled.zig");
pub const soundboard = @import("soundboard.zig");
pub const moderation = @import("moderation.zig");
pub const monetization = @import("monetization.zig");
pub const voice = @import("voice.zig");
pub const guild_updates = @import("guild_updates.zig");
pub const roles = @import("roles.zig");
pub const threads = @import("threads.zig");

pub const Ready = struct {
    session_id: []const u8,
    resume_gateway_url: []const u8,
    sequence: ?i64,
    v: u8 = 0,
    user: ?protocol.events.shared.User = null,
    guilds: []protocol.events.session.UnavailableGuild = &.{},
    shard: ?[2]u16 = null,
    application: ?protocol.events.session.ReadyApplication = null,
};

pub const Raw = struct {
    name: []const u8,
    sequence: ?i64,
    /// The complete gateway payload, including `op`, `t`, `s` and `d`.
    payload: []const u8,
};

pub const Event = union(enum) {
    ready: Ready,
    resumed: void,
    channel_create: channels.Channel,
    channel_update: channels.Channel,
    channel_delete: channels.Channel,
    channel_info: channels.ChannelInfo,
    channel_pins_update: channels.ChannelPinsUpdate,
    application_command_permissions_update: commands.GuildApplicationCommandPermissions,
    guild_create: guilds.Guild,
    guild_update: guilds.Guild,
    guild_delete: guilds.Guild,
    guild_audit_log_entry_create: guilds.AuditLogEntry,
    guild_ban_add: guilds.GuildBan,
    guild_ban_remove: guilds.GuildBan,
    integration_create: integrations.Integration,
    integration_update: integrations.Integration,
    integration_delete: integrations.IntegrationDelete,
    interaction_create: interactions.Interaction,
    invite_create: invites.InviteCreate,
    invite_delete: invites.InviteDelete,
    guild_member_add: members.MemberEvent,
    guild_member_update: members.MemberEvent,
    guild_member_remove: members.MemberRemove,
    guild_members_chunk: members.MembersChunk,
    message_create: messages.Message,
    message_update: messages.Message,
    message_delete: messages.MessageDelete,
    message_delete_bulk: messages.MessageDeleteBulk,
    guild_role_create: roles.RoleCreate,
    guild_role_update: roles.RoleUpdate,
    guild_role_delete: roles.RoleDelete,
    thread_create: threads.ThreadCreate,
    thread_update: threads.ThreadUpdate,
    thread_delete: threads.ThreadDelete,
    thread_list_sync: threads.ThreadListSync,
    thread_member_update: threads.ThreadMemberUpdate,
    thread_members_update: threads.ThreadMembersUpdate,
    message_reaction_add: reactions.ReactionAdd,
    message_reaction_remove: reactions.ReactionRemove,
    message_reaction_remove_all: reactions.ReactionRemoveAll,
    message_reaction_remove_emoji: reactions.ReactionRemoveEmoji,
    poll_vote_add: polls.PollVoteAdd,
    poll_vote_remove: polls.PollVoteRemove,
    presence_update: users.PresenceUpdate,
    typing_start: users.TypingStart,
    user_update: users.UserUpdate,
    webhooks_update: webhooks.WebhooksUpdate,
    guild_scheduled_event_create: scheduled.ScheduledEvent,
    guild_scheduled_event_update: scheduled.ScheduledEvent,
    guild_scheduled_event_delete: scheduled.ScheduledEvent,
    guild_scheduled_event_user_add: scheduled.UserAdd,
    guild_scheduled_event_user_remove: scheduled.UserRemove,
    guild_soundboard_sound_create: soundboard.SoundboardSound,
    guild_soundboard_sound_update: soundboard.SoundboardSound,
    guild_soundboard_sound_delete: soundboard.SoundDelete,
    guild_soundboard_sounds_update: soundboard.SoundsUpdate,
    soundboard_sounds: soundboard.SoundsUpdate,
    auto_moderation_rule_create: moderation.Rule,
    auto_moderation_rule_update: moderation.Rule,
    auto_moderation_rule_delete: moderation.Rule,
    auto_moderation_action_execution: moderation.ActionExecution,
    entitlement_create: monetization.Entitlement,
    entitlement_update: monetization.Entitlement,
    entitlement_delete: monetization.Entitlement,
    subscription_create: monetization.Subscription,
    subscription_update: monetization.Subscription,
    subscription_delete: monetization.Subscription,
    stage_instance_create: voice.StageInstance,
    stage_instance_update: voice.StageInstance,
    stage_instance_delete: voice.StageInstance,
    voice_channel_status_update: voice.ChannelStatusUpdate,
    voice_channel_start_time_update: voice.ChannelStartTimeUpdate,
    voice_channel_effect_send: voice.ChannelEffectSend,
    voice_state_update: voice.VoiceState,
    voice_server_update: voice.VoiceServerUpdate,
    guild_emojis_update: guild_updates.EmojisUpdate,
    guild_stickers_update: guild_updates.StickersUpdate,
    guild_integrations_update: guild_updates.IntegrationsUpdate,
    raw: Raw,
};

/// Classifies one dispatch. `allocator` should be an arena that the caller
/// resets after the callback. An unknown or not-yet-typed event never fails:
/// it becomes `.raw`.
pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    sequence: ?i64,
    payload: []const u8,
    max_bytes: usize,
) !Event {
    if (std.mem.eql(u8, name, "RESUMED")) return .resumed;
    if (!std.mem.eql(u8, name, "READY")) {
        if (try channels.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |channel| .{ .channel_create = channel },
                .update => |channel| .{ .channel_update = channel },
                .delete => |channel| .{ .channel_delete = channel },
                .info => |info| .{ .channel_info = info },
                .pins_update => |pins| .{ .channel_pins_update = pins },
            };
        }
        if (try commands.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .permissions_update => |permissions| .{
                    .application_command_permissions_update = permissions,
                },
            };
        }
        if (try guilds.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |guild| .{ .guild_create = guild },
                .update => |guild| .{ .guild_update = guild },
                .delete => |guild| .{ .guild_delete = guild },
                .audit_log_entry_create => |entry| .{ .guild_audit_log_entry_create = entry },
                .ban_add => |ban| .{ .guild_ban_add = ban },
                .ban_remove => |ban| .{ .guild_ban_remove = ban },
            };
        }
        if (try integrations.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |integration| .{ .integration_create = integration },
                .update => |integration| .{ .integration_update = integration },
                .delete => |deleted| .{ .integration_delete = deleted },
            };
        }
        if (try interactions.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |interaction| .{ .interaction_create = interaction },
            };
        }
        if (try invites.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |invite| .{ .invite_create = invite },
                .delete => |deleted| .{ .invite_delete = deleted },
            };
        }
        if (try members.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .add => |member| .{ .guild_member_add = member },
                .update => |member| .{ .guild_member_update = member },
                .remove => |removed| .{ .guild_member_remove = removed },
                .chunk => |chunk| .{ .guild_members_chunk = chunk },
            };
        }
        if (try messages.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |message| .{ .message_create = message },
                .update => |message| .{ .message_update = message },
                .delete => |deleted| .{ .message_delete = deleted },
                .delete_bulk => |bulk| .{ .message_delete_bulk = bulk },
            };
        }
        if (try roles.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |role| .{ .guild_role_create = role },
                .update => |role| .{ .guild_role_update = role },
                .delete => |deleted| .{ .guild_role_delete = deleted },
            };
        }
        if (try threads.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |thread| .{ .thread_create = thread },
                .update => |thread| .{ .thread_update = thread },
                .delete => |deleted| .{ .thread_delete = deleted },
                .list_sync => |sync| .{ .thread_list_sync = sync },
                .member_update => |member| .{ .thread_member_update = member },
                .members_update => |updated_members| .{ .thread_members_update = updated_members },
            };
        }
        if (try guild_updates.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .emojis => |update| .{ .guild_emojis_update = update },
                .stickers => |update| .{ .guild_stickers_update = update },
                .integrations => |update| .{ .guild_integrations_update = update },
            };
        }
        if (try voice.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .stage_create => |stage| .{ .stage_instance_create = stage },
                .stage_update => |stage| .{ .stage_instance_update = stage },
                .stage_delete => |stage| .{ .stage_instance_delete = stage },
                .status_update => |status| .{ .voice_channel_status_update = status },
                .start_time_update => |start| .{ .voice_channel_start_time_update = start },
                .effect_send => |effect| .{ .voice_channel_effect_send = effect },
                .state_update => |state| .{ .voice_state_update = state },
                .server_update => |server| .{ .voice_server_update = server },
            };
        }
        if (try monetization.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .entitlement_create => |entitlement| .{ .entitlement_create = entitlement },
                .entitlement_update => |entitlement| .{ .entitlement_update = entitlement },
                .entitlement_delete => |entitlement| .{ .entitlement_delete = entitlement },
                .subscription_create => |subscription| .{ .subscription_create = subscription },
                .subscription_update => |subscription| .{ .subscription_update = subscription },
                .subscription_delete => |subscription| .{ .subscription_delete = subscription },
            };
        }
        if (try moderation.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .rule_create => |rule| .{ .auto_moderation_rule_create = rule },
                .rule_update => |rule| .{ .auto_moderation_rule_update = rule },
                .rule_delete => |rule| .{ .auto_moderation_rule_delete = rule },
                .action_execution => |execution| .{ .auto_moderation_action_execution = execution },
            };
        }
        if (try soundboard.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |sound| .{ .guild_soundboard_sound_create = sound },
                .update => |sound| .{ .guild_soundboard_sound_update = sound },
                .delete => |deleted| .{ .guild_soundboard_sound_delete = deleted },
                .sounds_update => |sounds| .{ .guild_soundboard_sounds_update = sounds },
                .sounds => |sounds| .{ .soundboard_sounds = sounds },
            };
        }
        if (try scheduled.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .create => |scheduled_event| .{ .guild_scheduled_event_create = scheduled_event },
                .update => |scheduled_event| .{ .guild_scheduled_event_update = scheduled_event },
                .delete => |scheduled_event| .{ .guild_scheduled_event_delete = scheduled_event },
                .user_add => |added| .{ .guild_scheduled_event_user_add = added },
                .user_remove => |removed| .{ .guild_scheduled_event_user_remove = removed },
            };
        }
        if (try webhooks.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .update => |update| .{ .webhooks_update = update },
            };
        }
        if (try users.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .presence => |presence| .{ .presence_update = presence },
                .typing => |typing| .{ .typing_start = typing },
                .user_update => |user| .{ .user_update = user },
            };
        }
        if (try polls.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .vote_add => |vote| .{ .poll_vote_add = vote },
                .vote_remove => |vote| .{ .poll_vote_remove = vote },
            };
        }
        if (try reactions.decode(allocator, name, payload, max_bytes)) |event| {
            return switch (event) {
                .add => |reaction| .{ .message_reaction_add = reaction },
                .remove => |reaction| .{ .message_reaction_remove = reaction },
                .remove_all => |removed| .{ .message_reaction_remove_all = removed },
                .remove_emoji => |removed| .{ .message_reaction_remove_emoji = removed },
            };
        }
        return .{ .raw = .{ .name = name, .sequence = sequence, .payload = payload } };
    }

    if (payload.len > max_bytes) return error.InputTooLarge;
    try protocol.json.checkDepth(payload, 128);
    const Wire = struct {
        d: struct {
            v: u8 = 0,
            user: ?protocol.events.shared.User = null,
            guilds: []protocol.events.session.UnavailableGuild = &.{},
            session_id: []const u8,
            resume_gateway_url: []const u8,
            shard: ?[2]u16 = null,
            application: ?protocol.events.session.ReadyApplication = null,
        },
    };
    const wire = try std.json.parseFromSliceLeaky(Wire, allocator, payload, .{
        .ignore_unknown_fields = true,
    });
    const ready = Ready{
        .session_id = wire.d.session_id,
        .resume_gateway_url = wire.d.resume_gateway_url,
        .sequence = sequence,
        .v = wire.d.v,
        .user = wire.d.user,
        .guilds = wire.d.guilds,
        .shard = wire.d.shard,
        .application = wire.d.application,
    };
    if (wire.d.shard) |shard| {
        if (shard[1] == 0 or shard[0] >= shard[1]) return error.InvalidShard;
    }
    return .{ .ready = ready };
}

test {
    std.testing.refAllDecls(@This());
}

test "channel events are typed through the shared dispatcher" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const event = try decode(
        arena.allocator(),
        "CHANNEL_CREATE",
        1,
        "{\"op\":0,\"t\":\"CHANNEL_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"type\":0}}",
        1024,
    );
    try std.testing.expect(event == .channel_create);
    try std.testing.expectEqual(@as(u64, 1), event.channel_create.id.toU64());
}

test "ready is typed and borrows from the arena" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const event = try decode(
        arena.allocator(),
        "READY",
        3,
        "{\"op\":0,\"t\":\"READY\",\"s\":3,\"d\":{\"session_id\":\"s-1\",\"resume_gateway_url\":\"wss://r\"}}",
        1024,
    );
    try std.testing.expect(event == .ready);
    try std.testing.expectEqualStrings("s-1", event.ready.session_id);
    try std.testing.expectEqualStrings("wss://r", event.ready.resume_gateway_url);
    try std.testing.expectEqual(@as(?i64, 3), event.ready.sequence);
}

test "unknown events fall back to raw without parsing d" {
    const payload = "{\"op\":0,\"t\":\"FUTURE_EVENT\",\"s\":9,\"d\":{\"x\":[1,2,3]}}";
    const event = try decode(std.testing.allocator, "FUTURE_EVENT", 9, payload, 1024);
    try std.testing.expect(event == .raw);
    try std.testing.expectEqualStrings("FUTURE_EVENT", event.raw.name);
    try std.testing.expectEqualStrings(payload, event.raw.payload);
    try std.testing.expectEqual(@as(?i64, 9), event.raw.sequence);
}

test "resumed is typed" {
    const event = try decode(std.testing.allocator, "RESUMED", 10, "{\"op\":0,\"t\":\"RESUMED\"}", 1024);
    try std.testing.expect(event == .resumed);
}
