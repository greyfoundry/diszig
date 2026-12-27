//! Resource managers backed by explicit bounded caches.
//!
//! Managers apply typed Gateway create/update/delete events. Reads are local
//! only: a miss never triggers a network request. Fetching is the caller's
//! explicit REST action. Values own their strings, so callbacks can retain a
//! snapshot after the event arena is released.

const std = @import("std");
const protocol = @import("protocol");
const gateway = @import("gateway");
const cache_mod = @import("cache.zig");

const Cache = cache_mod.Cache;
const Lookup = cache_mod.Lookup;
const State = cache_mod.State;
const Snowflake = protocol.Snowflake;

pub const Text = union(enum) {
    absent,
    null,
    value: []u8,

    fn fromPresence(allocator: std.mem.Allocator, presence: protocol.json.Presence([]const u8)) !Text {
        return switch (presence) {
            .absent => .absent,
            .null => .null,
            .value => |text| .{ .value = try allocator.dupe(u8, text) },
        };
    }

    fn merge(self: *Text, allocator: std.mem.Allocator, presence: protocol.json.Presence([]const u8)) !void {
        switch (presence) {
            .absent => return,
            .null => {
                self.deinit(allocator);
                self.* = .null;
            },
            .value => |text| {
                const copy = try allocator.dupe(u8, text);
                self.deinit(allocator);
                self.* = .{ .value = copy };
            },
        }
    }

    fn clone(self: Text, allocator: std.mem.Allocator) !Text {
        return switch (self) {
            .absent => .absent,
            .null => .null,
            .value => |text| .{ .value = try allocator.dupe(u8, text) },
        };
    }

    fn deinit(self: *Text, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .value => |text| allocator.free(text),
            else => {},
        }
        self.* = .absent;
    }

    pub fn get(self: Text) ?[]const u8 {
        return switch (self) {
            .value => |text| text,
            else => null,
        };
    }
};

fn cloneText(allocator: std.mem.Allocator, value: ?[]const u8) !?[]u8 {
    return if (value) |text| try allocator.dupe(u8, text) else null;
}

fn freeText(allocator: std.mem.Allocator, value: *?[]u8) void {
    if (value.*) |text| allocator.free(text);
    value.* = null;
}

pub const User = struct {
    id: Snowflake,
    username: ?[]u8 = null,
    global_name: ?[]u8 = null,
    bot: ?bool = null,

    pub fn clone(self: User, allocator: std.mem.Allocator) !User {
        var copy = User{ .id = self.id, .bot = self.bot };
        errdefer copy.deinit(allocator);
        copy.username = try cloneText(allocator, self.username);
        copy.global_name = try cloneText(allocator, self.global_name);
        return copy;
    }

    pub fn deinit(self: *User, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.username);
        freeText(allocator, &self.global_name);
        self.* = undefined;
    }
};

pub const Guild = struct {
    id: Snowflake,
    name: ?[]u8 = null,
    owner_id: ?Snowflake = null,

    pub fn clone(self: Guild, allocator: std.mem.Allocator) !Guild {
        return .{ .id = self.id, .name = try cloneText(allocator, self.name), .owner_id = self.owner_id };
    }

    pub fn deinit(self: *Guild, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        self.* = undefined;
    }
};

pub const Overwrite = struct {
    id: Snowflake,
    /// 0 = role, 1 = member. Unknown values are retained but never match a
    /// member or role lookup.
    kind: u8 = 0,
    allow: u64 = 0,
    deny: u64 = 0,
};

pub const ScheduledEvent = struct {
    id: Snowflake,
    guild_id: Snowflake,
    channel_id: ?Snowflake = null,
    name: ?[]u8 = null,
    description: ?[]u8 = null,
    scheduled_start_time: ?[]u8 = null,
    scheduled_end_time: ?[]u8 = null,
    status: ?u8 = null,
    entity_type: ?u8 = null,
    location: ?[]u8 = null,
    user_count: ?i32 = null,

    pub fn deinit(self: *ScheduledEvent, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        freeText(allocator, &self.description);
        freeText(allocator, &self.scheduled_start_time);
        freeText(allocator, &self.scheduled_end_time);
        freeText(allocator, &self.location);
        self.* = undefined;
    }
};

pub const Subscription = struct {
    id: Snowflake,
    user_id: ?Snowflake = null,
    sku_ids: ?[]Snowflake = null,
    entitlement_ids: ?[]Snowflake = null,
    current_period_end: ?[]u8 = null,
    canceled_at: ?[]u8 = null,
    status: ?u8 = null,

    pub fn deinit(self: *Subscription, allocator: std.mem.Allocator) void {
        if (self.sku_ids) |ids| allocator.free(ids);
        if (self.entitlement_ids) |ids| allocator.free(ids);
        freeText(allocator, &self.current_period_end);
        freeText(allocator, &self.canceled_at);
        self.* = undefined;
    }
};

pub const Entitlement = struct {
    id: Snowflake,
    sku_id: ?Snowflake = null,
    application_id: ?Snowflake = null,
    kind: ?u8 = null,
    deleted: bool = false,
    starts_at: ?[]u8 = null,
    ends_at: ?[]u8 = null,
    user_id: ?Snowflake = null,
    guild_id: ?Snowflake = null,

    pub fn deinit(self: *Entitlement, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.starts_at);
        freeText(allocator, &self.ends_at);
        self.* = undefined;
    }
};

/// Owned application SKU snapshot. `kind` is the raw SKU type integer so an
/// unknown wire type survives the projection.
pub const Sku = struct {
    id: Snowflake,
    application_id: Snowflake,
    name: []u8,
    slug: []u8,
    kind: ?u8 = null,
    flags: u64 = 0,

    pub fn deinit(self: *Sku, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.slug);
        self.* = undefined;
    }
};

pub const Skus = struct {
    items: []Sku,

    pub fn deinit(self: Skus, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

pub const Application = struct {
    id: Snowflake,
    name: ?[]u8 = null,
    description: ?[]u8 = null,
    flags: u64 = 0,
    bot_public: ?bool = null,
    bot_require_code_grant: ?bool = null,
    bot_id: ?Snowflake = null,
    /// Present when the application belongs to a team. Owned by this snapshot.
    team: ?Team = null,

    pub fn deinit(self: *Application, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        freeText(allocator, &self.description);
        if (self.team) |*team| team.deinit(allocator);
        self.* = undefined;
    }
};

/// One application team member. `membership_state` is the raw known value;
/// unknown inbound integers leave it null instead of inventing a state.
pub const TeamMember = struct {
    user_id: Snowflake,
    team_id: Snowflake,
    membership_state: ?u8 = null,
    role: []u8,
    permissions: [][]u8,

    pub fn deinit(self: *TeamMember, allocator: std.mem.Allocator) void {
        allocator.free(self.role);
        for (self.permissions) |permission| allocator.free(permission);
        allocator.free(self.permissions);
        self.* = undefined;
    }
};

/// Owned application team snapshot. Callers release it with `deinit`.
pub const Team = struct {
    id: Snowflake,
    name: []u8,
    owner_user_id: Snowflake,
    icon: ?[]u8 = null,
    members: []TeamMember,

    pub fn deinit(self: *Team, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        freeText(allocator, &self.icon);
        for (self.members) |*member| member.deinit(allocator);
        allocator.free(self.members);
        self.* = undefined;
    }
};

/// Owned auto-moderation rule snapshot. `event_kind` and `trigger_kind` keep
/// the raw wire integers so unknown future values survive the projection.
/// `trigger_metadata_json` and `actions_json` are owned serialized JSON: the
/// wire shape is a documented one-of selected by trigger/action type, so a
/// typed union would have to guess a branch.
pub const AutomodRule = struct {
    id: Snowflake,
    guild_id: Snowflake,
    creator_id: Snowflake,
    name: []u8,
    enabled: bool,
    event_kind: ?i32 = null,
    trigger_kind: ?i32 = null,
    trigger_metadata_json: ?[]u8 = null,
    actions_json: []u8,

    pub fn deinit(self: *AutomodRule, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        if (self.trigger_metadata_json) |text| allocator.free(text);
        allocator.free(self.actions_json);
        self.* = undefined;
    }
};

pub const AutomodRules = struct {
    items: []AutomodRule,

    pub fn deinit(self: AutomodRules, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

pub const GuildTemplate = struct {
    code: ?[]u8 = null,
    name: ?[]u8 = null,
    description: ?[]u8 = null,
    usage_count: i32 = 0,
    creator_id: ?Snowflake = null,
    created_at: ?[]u8 = null,
    updated_at: ?[]u8 = null,
    source_guild_id: ?Snowflake = null,

    pub fn clone(self: GuildTemplate, allocator: std.mem.Allocator) !GuildTemplate {
        var copy = GuildTemplate{
            .usage_count = self.usage_count,
            .creator_id = self.creator_id,
            .source_guild_id = self.source_guild_id,
        };
        errdefer copy.deinit(allocator);
        copy.code = try cloneText(allocator, self.code);
        copy.name = try cloneText(allocator, self.name);
        copy.description = try cloneText(allocator, self.description);
        copy.created_at = try cloneText(allocator, self.created_at);
        copy.updated_at = try cloneText(allocator, self.updated_at);
        return copy;
    }

    pub fn deinit(self: *GuildTemplate, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.code);
        freeText(allocator, &self.name);
        freeText(allocator, &self.description);
        freeText(allocator, &self.created_at);
        freeText(allocator, &self.updated_at);
        self.* = undefined;
    }
};

/// Owned guild vanity URL data. Callers own `code` and release it with
/// `deinit`; a guild without a vanity URL returns null rather than an empty
/// placeholder.
pub const Vanity = struct {
    code: []u8,
    uses: i32,

    pub fn deinit(self: *Vanity, allocator: std.mem.Allocator) void {
        allocator.free(self.code);
        self.* = undefined;
    }
};

/// Owned invite snapshot. Optional fields stay null when the response omits
/// them (group-DM and stripped invites); `code` and `channel_id` are always
/// present in a documented invite response.
pub const Invite = struct {
    code: []u8,
    channel_id: Snowflake,
    guild_id: ?Snowflake = null,
    inviter_id: ?Snowflake = null,
    uses: ?i64 = null,
    max_uses: ?i64 = null,
    max_age: ?i64 = null,
    temporary: ?bool = null,
    created_at: ?[]u8 = null,
    expires_at: ?[]u8 = null,

    pub fn deinit(self: *Invite, allocator: std.mem.Allocator) void {
        allocator.free(self.code);
        freeText(allocator, &self.created_at);
        freeText(allocator, &self.expires_at);
        self.* = undefined;
    }
};

pub const SoundboardSound = struct {
    sound_id: Snowflake,
    name: ?[]u8 = null,
    volume: f64 = 1.0,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]u8 = null,
    available: bool = false,
    guild_id: ?Snowflake = null,

    pub fn clone(self: SoundboardSound, allocator: std.mem.Allocator) !SoundboardSound {
        var copy = SoundboardSound{
            .sound_id = self.sound_id,
            .volume = self.volume,
            .emoji_id = self.emoji_id,
            .available = self.available,
            .guild_id = self.guild_id,
        };
        errdefer copy.deinit(allocator);
        copy.name = try cloneText(allocator, self.name);
        copy.emoji_name = try cloneText(allocator, self.emoji_name);
        return copy;
    }

    pub fn deinit(self: *SoundboardSound, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        freeText(allocator, &self.emoji_name);
        self.* = undefined;
    }
};

pub const SoundboardSounds = struct {
    items: []SoundboardSound,

    pub fn deinit(self: SoundboardSounds, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

/// Owned voice-region row from `GET /voice/regions`.
pub const VoiceRegion = struct {
    id: []u8,
    name: []u8,
    optimal: bool = false,
    custom: bool = false,
    deprecated: bool = false,

    pub fn deinit(self: *VoiceRegion, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.name);
        self.* = undefined;
    }
};

pub const VoiceRegions = struct {
    items: []VoiceRegion,

    pub fn deinit(self: VoiceRegions, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

/// A guild the current user belongs to, as returned by `GET /users/@me/guilds`.
/// `permissions` is the decimal permission bitfield parsed from the string.
/// Optional icon/banner/count fields remain available on `MyGuildResponse`.
pub const MyGuild = struct {
    id: Snowflake,
    name: []u8,
    owner: bool,
    permissions: u64,
    features: ?[][]u8 = null,

    pub fn deinit(self: *MyGuild, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        if (self.features) |features| {
            for (features) |feature| allocator.free(feature);
            allocator.free(features);
        }
        self.* = undefined;
    }
};

pub const MyGuilds = struct {
    items: []MyGuild,

    pub fn deinit(self: MyGuilds, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

/// One member of a thread. The nested guild-member object documented by
/// Discord is not flattened into this snapshot; callers that need it can use
/// the protocol model directly.
pub const ThreadMember = struct {
    thread_id: Snowflake,
    user_id: Snowflake,
    join_timestamp: []u8,
    flags: i32,

    pub fn deinit(self: *ThreadMember, allocator: std.mem.Allocator) void {
        allocator.free(self.join_timestamp);
        self.* = undefined;
    }
};

pub const ThreadMembers = struct {
    items: []ThreadMember,

    pub fn deinit(self: ThreadMembers, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

pub const Bans = struct {
    items: []Ban,

    pub fn deinit(self: Bans, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

pub const PollAnswer = struct {
    answer_id: i32,
    text: ?[]u8 = null,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]u8 = null,
    count: i32 = 0,
    me_voted: bool = false,

    pub fn deinit(self: *PollAnswer, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.text);
        freeText(allocator, &self.emoji_name);
        self.* = undefined;
    }
};

/// Owned snapshot returned after ending a poll. `answers` follows the wire
/// order; vote counts are joined from the poll results by answer id.
pub const Poll = struct {
    question: ?[]u8 = null,
    expiry: ?[]u8 = null,
    allow_multiselect: bool = false,
    is_finalized: bool = false,
    layout_type: ?u8 = null,
    answers: []PollAnswer,

    pub fn deinit(self: *Poll, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.question);
        freeText(allocator, &self.expiry);
        for (self.answers) |*answer| answer.deinit(allocator);
        allocator.free(self.answers);
        self.* = undefined;
    }
};

/// Owned stage-instance snapshot. `privacy_level` is the raw known value;
/// unknown inbound numbers leave it null instead of inventing a level.
pub const StageInstance = struct {
    id: Snowflake,
    guild_id: Snowflake,
    channel_id: Snowflake,
    topic: []u8,
    privacy_level: ?u8 = null,
    discoverable_disabled: bool = false,
    guild_scheduled_event_id: ?Snowflake = null,

    pub fn deinit(self: *StageInstance, allocator: std.mem.Allocator) void {
        allocator.free(self.topic);
        self.* = undefined;
    }
};

pub const Webhook = struct {
    id: Snowflake,
    guild_id: ?Snowflake = null,
    channel_id: ?Snowflake = null,
    name: ?[]u8 = null,
    kind: ?u8 = null,
    application_id: ?Snowflake = null,
    has_token: bool = false,

    pub fn deinit(self: *Webhook, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        self.* = undefined;
    }
};

pub const Emoji = struct {
    id: Snowflake,
    name: ?[]u8 = null,
    roles: ?[]Snowflake = null,
    animated: bool = false,
    managed: bool = false,
    require_colons: bool = false,
    available: bool = false,

    pub fn clone(self: Emoji, allocator: std.mem.Allocator) !Emoji {
        var copy = Emoji{
            .id = self.id,
            .animated = self.animated,
            .managed = self.managed,
            .require_colons = self.require_colons,
            .available = self.available,
        };
        errdefer copy.deinit(allocator);
        copy.name = try cloneText(allocator, self.name);
        if (self.roles) |roles| copy.roles = try allocator.dupe(Snowflake, roles);
        return copy;
    }

    pub fn deinit(self: *Emoji, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        if (self.roles) |roles| allocator.free(roles);
        self.* = undefined;
    }
};

pub const Emojis = struct {
    items: []Emoji,

    pub fn deinit(self: Emojis, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

pub const Sticker = struct {
    id: Snowflake,
    guild_id: ?Snowflake = null,
    name: ?[]u8 = null,
    tags: ?[]u8 = null,
    description: ?[]u8 = null,
    /// 1 = standard, 2 = guild. Unknown inbound numbers are retained.
    kind: ?u8 = null,
    /// 1 = png, 2 = apng, 3 = lottie, 4 = gif.
    format: ?u8 = null,
    available: bool = false,
    user_id: ?Snowflake = null,

    pub fn clone(self: Sticker, allocator: std.mem.Allocator) !Sticker {
        var copy = Sticker{
            .id = self.id,
            .guild_id = self.guild_id,
            .kind = self.kind,
            .format = self.format,
            .available = self.available,
            .user_id = self.user_id,
        };
        errdefer copy.deinit(allocator);
        copy.name = try cloneText(allocator, self.name);
        copy.tags = try cloneText(allocator, self.tags);
        copy.description = try cloneText(allocator, self.description);
        return copy;
    }

    pub fn deinit(self: *Sticker, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        freeText(allocator, &self.tags);
        freeText(allocator, &self.description);
        self.* = undefined;
    }
};

pub const Stickers = struct {
    items: []Sticker,

    pub fn deinit(self: Stickers, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

/// One sticker pack and its owned standard stickers. The nested rows reuse the
/// same `Sticker` snapshot as guild stickers so callers have one shape.
pub const StickerPack = struct {
    id: Snowflake,
    sku_id: Snowflake,
    name: []u8,
    description: []u8,
    cover_sticker_id: ?Snowflake = null,
    stickers: []Sticker,

    pub fn deinit(self: *StickerPack, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.description);
        for (self.stickers) |*sticker| sticker.deinit(allocator);
        allocator.free(self.stickers);
        self.* = undefined;
    }
};

pub const StickerPacks = struct {
    items: []StickerPack,

    pub fn deinit(self: StickerPacks, allocator: std.mem.Allocator) void {
        for (self.items) |*item| item.deinit(allocator);
        allocator.free(self.items);
    }
};

pub const Ban = struct {
    user_id: Snowflake,
    username: ?[]u8 = null,
    reason: ?[]u8 = null,

    pub fn clone(self: Ban, allocator: std.mem.Allocator) !Ban {
        var copy = Ban{ .user_id = self.user_id };
        errdefer copy.deinit(allocator);
        copy.username = try cloneText(allocator, self.username);
        copy.reason = try cloneText(allocator, self.reason);
        return copy;
    }

    pub fn deinit(self: *Ban, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.username);
        freeText(allocator, &self.reason);
        self.* = undefined;
    }
};

pub const ChannelKind = enum(u16) {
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
    guild_media = 16,
    unknown = 0xffff,
};

pub const ForumTag = struct {
    id: Snowflake,
    name: ?[]u8 = null,
    moderated: bool = false,
    emoji_id: ?Snowflake = null,
    emoji_name: ?[]u8 = null,

    pub fn clone(self: ForumTag, allocator: std.mem.Allocator) !ForumTag {
        var copy = ForumTag{
            .id = self.id,
            .moderated = self.moderated,
            .emoji_id = self.emoji_id,
        };
        errdefer copy.deinit(allocator);
        copy.name = try cloneText(allocator, self.name);
        copy.emoji_name = try cloneText(allocator, self.emoji_name);
        return copy;
    }

    pub fn deinit(self: *ForumTag, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        freeText(allocator, &self.emoji_name);
        self.* = undefined;
    }
};

pub const Channel = struct {
    id: Snowflake,
    guild_id: ?Snowflake = null,
    type: ?u16 = null,
    flags: u64 = 0,
    name: ?[]u8 = null,
    overwrites: ?[]Overwrite = null,
    tags: ?[]ForumTag = null,

    pub fn isObfuscated(self: Channel) bool {
        return self.flags & protocol.events.channels.channel_obfuscated != 0;
    }

    /// Documented channel capability kind. Unknown inbound numbers stay
    /// `.unknown` rather than being coerced into a text channel.
    pub fn kind(self: Channel) ChannelKind {
        const raw = self.type orelse return .unknown;
        return std.enums.fromInt(ChannelKind, raw) orelse .unknown;
    }

    pub fn isTextLike(self: Channel) bool {
        return switch (self.kind()) {
            .guild_text,
            .dm,
            .group_dm,
            .guild_announcement,
            .announcement_thread,
            .public_thread,
            .private_thread,
            .guild_forum,
            .guild_media,
            => true,
            else => false,
        };
    }

    pub fn clone(self: Channel, allocator: std.mem.Allocator) !Channel {
        var copy = Channel{
            .id = self.id,
            .guild_id = self.guild_id,
            .type = self.type,
            .flags = self.flags,
            .name = try cloneText(allocator, self.name),
        };
        errdefer copy.deinit(allocator);
        if (self.overwrites) |overwrites| copy.overwrites = try allocator.dupe(Overwrite, overwrites);
        if (self.tags) |tags| {
            const copies = try allocator.alloc(ForumTag, tags.len);
            var filled: usize = 0;
            errdefer {
                for (copies[0..filled]) |*tag| tag.deinit(allocator);
                allocator.free(copies);
            }
            for (tags, 0..) |tag, index| {
                copies[index] = try tag.clone(allocator);
                filled += 1;
            }
            copy.tags = copies;
        }
        return copy;
    }

    pub fn deinit(self: *Channel, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        if (self.overwrites) |overwrites| allocator.free(overwrites);
        if (self.tags) |tags| {
            for (tags) |*tag| tag.deinit(allocator);
            allocator.free(tags);
        }
        self.* = undefined;
    }
};

pub const Member = struct {
    guild_id: Snowflake,
    user_id: Snowflake,
    nick: Text = .absent,
    roles: ?[]Snowflake = null,

    pub fn clone(self: Member, allocator: std.mem.Allocator) !Member {
        var copy = Member{
            .guild_id = self.guild_id,
            .user_id = self.user_id,
            .nick = try self.nick.clone(allocator),
        };
        errdefer copy.deinit(allocator);
        if (self.roles) |roles| copy.roles = try allocator.dupe(Snowflake, roles);
        return copy;
    }

    pub fn deinit(self: *Member, allocator: std.mem.Allocator) void {
        self.nick.deinit(allocator);
        if (self.roles) |roles| allocator.free(roles);
        self.* = undefined;
    }
};

pub const Message = struct {
    id: Snowflake,
    channel_id: ?Snowflake = null,
    guild_id: ?Snowflake = null,
    author_id: ?Snowflake = null,
    content: Text = .absent,
    edited_timestamp: Text = .absent,
    pinned: ?bool = null,

    pub fn clone(self: Message, allocator: std.mem.Allocator) !Message {
        var copy = Message{
            .id = self.id,
            .channel_id = self.channel_id,
            .guild_id = self.guild_id,
            .author_id = self.author_id,
            .pinned = self.pinned,
        };
        errdefer copy.deinit(allocator);
        copy.content = try self.content.clone(allocator);
        copy.edited_timestamp = try self.edited_timestamp.clone(allocator);
        return copy;
    }

    pub fn deinit(self: *Message, allocator: std.mem.Allocator) void {
        self.content.deinit(allocator);
        self.edited_timestamp.deinit(allocator);
        self.* = undefined;
    }
};

pub const Role = struct {
    id: Snowflake,
    guild_id: Snowflake,
    name: ?[]u8 = null,
    color: ?i64 = null,
    position: ?i64 = null,
    permissions: u64 = 0,

    pub fn clone(self: Role, allocator: std.mem.Allocator) !Role {
        return .{
            .id = self.id,
            .guild_id = self.guild_id,
            .name = try cloneText(allocator, self.name),
            .color = self.color,
            .position = self.position,
            .permissions = self.permissions,
        };
    }

    pub fn deinit(self: *Role, allocator: std.mem.Allocator) void {
        freeText(allocator, &self.name);
        self.* = undefined;
    }
};

pub const Options = struct {
    users: usize = 1024,
    guilds: usize = 256,
    channels: usize = 2048,
    members: usize = 4096,
    messages: usize = 512,
    roles: usize = 1024,
    /// Null means entries never become stale; they still stay bounded.
    ttl_ms: ?u64 = null,
    /// False is the explicit cache-off recipe: Gateway events are ignored and
    /// no resource entries are allocated.
    cache_enabled: bool = true,
};

pub const Field = union(enum) {
    absent,
    clear,
    value: []const u8,
};

pub const BoolField = union(enum) {
    absent,
    clear,
    value: bool,
};

pub const MessagePatch = struct {
    content: Field = .absent,
    edited_timestamp: Field = .absent,
    pinned: BoolField = .absent,
};

pub const Managers = struct {
    allocator: std.mem.Allocator,
    ttl_ms: ?u64,
    cache_enabled: bool,
    users: Cache(User),
    guilds: Cache(Guild),
    channels: Cache(Channel),
    members: Cache(Member),
    messages: Cache(Message),
    roles: Cache(Role),

    pub fn init(allocator: std.mem.Allocator, options: Options) !Managers {
        var self: Managers = undefined;
        self.allocator = allocator;
        self.ttl_ms = options.ttl_ms;
        self.cache_enabled = options.cache_enabled;
        self.users = try Cache(User).init(allocator, options.users);
        errdefer self.users.deinit();
        self.guilds = try Cache(Guild).init(allocator, options.guilds);
        errdefer self.guilds.deinit();
        self.channels = try Cache(Channel).init(allocator, options.channels);
        errdefer self.channels.deinit();
        self.members = try Cache(Member).init(allocator, options.members);
        errdefer self.members.deinit();
        self.messages = try Cache(Message).init(allocator, options.messages);
        errdefer self.messages.deinit();
        self.roles = try Cache(Role).init(allocator, options.roles);
        return self;
    }

    pub fn deinit(self: *Managers) void {
        self.users.deinit();
        self.guilds.deinit();
        self.channels.deinit();
        self.members.deinit();
        self.messages.deinit();
        self.roles.deinit();
        self.* = undefined;
    }

    pub fn userStatus(self: *const Managers, id: Snowflake, now_ms: u64) Lookup {
        return self.users.status(id.toU64(), now_ms, self.ttl_ms);
    }

    pub fn guildStatus(self: *const Managers, id: Snowflake, now_ms: u64) Lookup {
        return self.guilds.status(id.toU64(), now_ms, self.ttl_ms);
    }

    pub fn channelStatus(self: *const Managers, id: Snowflake, now_ms: u64) Lookup {
        return self.channels.status(id.toU64(), now_ms, self.ttl_ms);
    }

    pub fn memberStatus(self: *const Managers, guild_id: Snowflake, user_id: Snowflake, now_ms: u64) Lookup {
        return self.members.status(memberKey(guild_id, user_id), now_ms, self.ttl_ms);
    }

    pub fn messageStatus(self: *const Managers, id: Snowflake, now_ms: u64) Lookup {
        return self.messages.status(id.toU64(), now_ms, self.ttl_ms);
    }

    pub fn roleStatus(self: *const Managers, id: Snowflake, now_ms: u64) Lookup {
        return self.roles.status(id.toU64(), now_ms, self.ttl_ms);
    }

    pub fn user(self: *Managers, id: Snowflake) ?*const User {
        return self.users.get(id.toU64());
    }

    pub fn guild(self: *Managers, id: Snowflake) ?*const Guild {
        return self.guilds.get(id.toU64());
    }

    pub fn channel(self: *Managers, id: Snowflake) ?*const Channel {
        return self.channels.get(id.toU64());
    }

    pub fn member(self: *Managers, guild_id: Snowflake, user_id: Snowflake) ?*const Member {
        return self.members.get(memberKey(guild_id, user_id));
    }

    /// Marks a guild deleted and drops its dependent rows. Used by guild
    /// deletion events and by an explicit leave-guild call.
    pub fn forgetGuild(self: *Managers, guild_id: Snowflake) void {
        _ = self.guilds.mark(guild_id.toU64(), .deleted);
        self.forgetGuildRows(guild_id.toU64());
    }

    fn forgetGuildRows(self: *Managers, guild_id: u64) void {
        _ = self.channels.removeWhere(&guild_id, channelGuildMatches);
        _ = self.members.removeWhere(&guild_id, memberGuildMatches);
        _ = self.roles.removeWhere(&guild_id, roleGuildMatches);
        _ = self.messages.removeWhere(&guild_id, messageGuildMatches);
    }

    /// Stores an authoritative member row. Callers own the value on the way in;
    /// the cache takes ownership of its allocations.
    pub fn storeMember(self: *Managers, value: Member, now_ms: u64) void {
        self.members.put(memberKey(value.guild_id, value.user_id), value, .present, now_ms);
    }

    /// Adds a role id to a cached member after a successful REST role grant.
    /// A missing member is a no-op: the cache never invents a row.
    pub fn addCachedRole(
        self: *Managers,
        guild_id: Snowflake,
        user_id: Snowflake,
        role_id: Snowflake,
        now_ms: u64,
    ) !void {
        const key = memberKey(guild_id, user_id);
        const current = self.members.get(key) orelse return;
        if (current.roles) |roles| {
            for (roles) |cached_role| if (cached_role.toU64() == role_id.toU64()) return;
        }

        var copy = try current.clone(self.allocator);
        errdefer copy.deinit(self.allocator);
        const existing = copy.roles orelse &.{};
        const roles = try self.allocator.alloc(Snowflake, existing.len + 1);
        @memcpy(roles[0..existing.len], existing);
        roles[existing.len] = role_id;
        if (copy.roles) |old| self.allocator.free(old);
        copy.roles = roles;
        self.members.put(key, copy, .present, now_ms);
    }

    /// Removes a role id from a cached member. A missing member or role is a
    /// no-op; the REST result is still authoritative.
    pub fn removeCachedRole(
        self: *Managers,
        guild_id: Snowflake,
        user_id: Snowflake,
        role_id: Snowflake,
        now_ms: u64,
    ) !void {
        const key = memberKey(guild_id, user_id);
        const current = self.members.get(key) orelse return;
        const existing = current.roles orelse return;

        var index: ?usize = null;
        for (existing, 0..) |cached_role, i| {
            if (cached_role.toU64() == role_id.toU64()) {
                index = i;
                break;
            }
        }
        const remove_at = index orelse return;

        var copy = try current.clone(self.allocator);
        errdefer copy.deinit(self.allocator);
        if (existing.len == 1) {
            self.allocator.free(copy.roles.?);
            copy.roles = null;
        } else {
            const roles = try self.allocator.alloc(Snowflake, existing.len - 1);
            @memcpy(roles[0..remove_at], existing[0..remove_at]);
            @memcpy(roles[remove_at..], existing[remove_at + 1 ..]);
            self.allocator.free(copy.roles.?);
            copy.roles = roles;
        }
        self.members.put(key, copy, .present, now_ms);
    }

    /// Computes the documented effective permissions for a cached member in a
    /// cached channel. Every role id on the member must resolve in the role
    /// cache; a partial role list returns `error.IncompleteMember` instead of
    /// an inferred set. Guild owners receive the known permission mask.
    pub fn effectivePermissions(
        self: *Managers,
        guild_id: Snowflake,
        channel_id: Snowflake,
        user_id: Snowflake,
        now_ms: u64,
    ) !protocol.permissions.Permissions {
        const guild_row = self.guilds.get(guild_id.toU64()) orelse return error.MissingGuild;
        if (self.guilds.status(guild_id.toU64(), now_ms, self.ttl_ms) != .present) return error.MissingGuild;
        const member_row = self.members.get(memberKey(guild_id, user_id)) orelse return error.MissingMember;
        if (self.members.status(memberKey(guild_id, user_id), now_ms, self.ttl_ms) != .present) return error.MissingMember;
        const channel_row = self.channels.get(channel_id.toU64()) orelse return error.MissingChannel;
        if (self.channels.status(channel_id.toU64(), now_ms, self.ttl_ms) != .present) return error.MissingChannel;

        if (guild_row.owner_id) |owner| {
            if (owner.toU64() == user_id.toU64()) {
                return .{ .bits = protocol.permissions.known_mask };
            }
        }

        const everyone_role = self.roles.get(guild_id.toU64()) orelse return error.IncompleteMember;
        var base = protocol.permissions.Permissions{ .bits = everyone_role.permissions };

        var role_overwrites: [256]protocol.permissions.Overwrite = undefined;
        var role_overwrite_count: usize = 0;

        if (member_row.roles) |role_ids| {
            for (role_ids) |role_id| {
                const role_row = self.roles.get(role_id.toU64()) orelse return error.IncompleteMember;
                base.add(role_row.permissions);
                if (channel_row.overwrites) |overwrites| {
                    for (overwrites) |overwrite| {
                        if (overwrite.kind != 0 or overwrite.id.toU64() != role_id.toU64()) continue;
                        if (role_overwrite_count == role_overwrites.len) return error.TooManyOverwrites;
                        role_overwrites[role_overwrite_count] = .{
                            .allow = .{ .bits = overwrite.allow },
                            .deny = .{ .bits = overwrite.deny },
                        };
                        role_overwrite_count += 1;
                    }
                }
            }
        }

        var everyone_overwrite: ?protocol.permissions.Overwrite = null;
        var member_overwrite: ?protocol.permissions.Overwrite = null;
        if (channel_row.overwrites) |overwrites| {
            for (overwrites) |overwrite| {
                switch (overwrite.kind) {
                    0 => if (overwrite.id.toU64() == guild_id.toU64()) {
                        everyone_overwrite = .{
                            .allow = .{ .bits = overwrite.allow },
                            .deny = .{ .bits = overwrite.deny },
                        };
                    },
                    1 => if (overwrite.id.toU64() == user_id.toU64()) {
                        member_overwrite = .{
                            .allow = .{ .bits = overwrite.allow },
                            .deny = .{ .bits = overwrite.deny },
                        };
                    },
                    else => {},
                }
            }
        }

        return protocol.permissions.compute(
            base,
            everyone_overwrite,
            role_overwrites[0..role_overwrite_count],
            member_overwrite,
            true,
        );
    }

    pub fn message(self: *Managers, id: Snowflake) ?*const Message {
        return self.messages.get(id.toU64());
    }

    pub fn role(self: *Managers, id: Snowflake) ?*const Role {
        return self.roles.get(id.toU64());
    }

    /// Applies every manager-relevant typed Gateway event. Other events are
    /// ignored; raw/unknown events never mutate state.
    pub fn applyGatewayEvent(self: *Managers, event: gateway.events.Event, now_ms: u64) !void {
        if (!self.cache_enabled) return;
        switch (event) {
            .guild_create, .guild_update => |event_guild| {
                const unavailable = event_guild.unavailable orelse false;
                const value = try guildFrom(event_guild, self.allocator);
                self.guilds.put(event_guild.id.toU64(), value, if (unavailable) .unavailable else .present, now_ms);
                if (!unavailable) {
                    if (event_guild.roles) |rows| {
                        for (rows) |row| {
                            const cached_role = try roleFrom(event_guild.id, row, self.allocator);
                            self.roles.put(row.id.toU64(), cached_role, .present, now_ms);
                        }
                    }
                    if (event_guild.channels) |rows| {
                        for (rows) |row| {
                            var cached_channel = try channelFrom(row, self.allocator);
                            cached_channel.guild_id = row.guild_id orelse event_guild.id;
                            self.channels.put(row.id.toU64(), cached_channel, if (cached_channel.isObfuscated()) .partial else .present, now_ms);
                        }
                    }
                    if (event_guild.members) |rows| {
                        for (rows) |row| try self.putMember(event_guild.id, row, now_ms, false);
                    }
                }
            },
            .guild_delete => |event_guild| {
                const value = try guildFrom(event_guild, self.allocator);
                if (event_guild.unavailable orelse false) {
                    self.guilds.put(event_guild.id.toU64(), value, .unavailable, now_ms);
                } else {
                    self.guilds.put(event_guild.id.toU64(), value, .deleted, now_ms);
                    self.forgetGuildRows(event_guild.id.toU64());
                }
            },
            .channel_create, .channel_update => |event_channel| {
                const value = try channelFrom(event_channel, self.allocator);
                self.channels.put(event_channel.id.toU64(), value, if (value.isObfuscated()) .partial else .present, now_ms);
            },
            .channel_delete => |event_channel| {
                self.channels.put(event_channel.id.toU64(), try channelFrom(event_channel, self.allocator), .deleted, now_ms);
                const channel_id = event_channel.id.toU64();
                _ = self.messages.removeWhere(&channel_id, messageChannelMatches);
            },
            .thread_create => |thread| {
                var value = Channel{
                    .id = thread.id,
                    .guild_id = thread.guild_id,
                    .type = knownChannelType(thread.type),
                };
                if (thread.name.get()) |name| value.name = try self.allocator.dupe(u8, name);
                self.channels.put(thread.id.toU64(), value, .present, now_ms);
            },
            .thread_delete => |thread| {
                const value = Channel{ .id = thread.id, .guild_id = thread.guild_id };
                self.channels.put(thread.id.toU64(), value, .deleted, now_ms);
            },
            .guild_member_add => |event_member| {
                try self.putMember(event_member.guild_id, event_member.member, now_ms, false);
            },
            .guild_member_update => |event_member| {
                try self.putMember(event_member.guild_id, event_member.member, now_ms, true);
            },
            .voice_state_update => |state| {
                const guild_id = state.guild_id orelse return;
                const voice_member = state.member orelse return;
                if (voice_member.user) |voice_user| {
                    if (voice_user.id.toU64() != state.user_id.toU64()) return error.InvalidVoiceMember;
                }
                try self.putVoiceMember(guild_id, state.user_id, voice_member, now_ms);
            },
            .guild_members_chunk => |chunk| {
                for (chunk.members) |event_member| {
                    try self.putMember(chunk.guild_id, event_member, now_ms, false);
                }
            },
            .guild_member_remove => |removed| {
                const value = Member{ .guild_id = removed.guild_id, .user_id = removed.user.id };
                self.members.put(memberKey(removed.guild_id, removed.user.id), value, .deleted, now_ms);
            },
            .message_create => |event_message| {
                self.messages.put(
                    event_message.id.toU64(),
                    try messageFrom(event_message, self.allocator),
                    .present,
                    now_ms,
                );
            },
            .message_update => |event_message| {
                try self.mergeMessage(event_message, now_ms);
            },
            .message_delete => |deleted| {
                const value = Message{ .id = deleted.id, .channel_id = deleted.channel_id };
                self.messages.put(deleted.id.toU64(), value, .deleted, now_ms);
            },
            .message_delete_bulk => |deleted| {
                for (deleted.ids) |id| {
                    self.messages.put(id.toU64(), Message{ .id = id }, .deleted, now_ms);
                }
            },
            .guild_role_create => |role_event| {
                self.roles.put(role_event.role.id.toU64(), try roleFrom(role_event.guild_id, role_event.role, self.allocator), .present, now_ms);
            },
            .guild_role_update => |role_event| {
                self.roles.put(role_event.role.id.toU64(), try roleFrom(role_event.guild_id, role_event.role, self.allocator), .present, now_ms);
            },
            .guild_role_delete => |role_deleted| {
                const value = Role{ .id = role_deleted.role_id, .guild_id = role_deleted.guild_id };
                self.roles.put(role_deleted.role_id.toU64(), value, .deleted, now_ms);
            },
            .user_update => |event_user| {
                self.users.put(event_user.id.toU64(), try userFrom(event_user, self.allocator), .present, now_ms);
            },
            else => {},
        }
    }

    /// Explicit null clears a field; absent fields are preserved.
    pub fn applyMessagePatch(self: *Managers, id: Snowflake, patch: MessagePatch, now_ms: u64) !void {
        if (!self.cache_enabled) return;
        const lookup = self.messages.status(id.toU64(), now_ms, self.ttl_ms);
        switch (lookup) {
            .miss, .stale => {
                var value = Message{ .id = id };
                errdefer value.deinit(self.allocator);
                try applyPatchTo(&value, patch, self.allocator);
                self.messages.put(id.toU64(), value, .partial, now_ms);
            },
            .present, .partial => {
                const current = self.messages.get(id.toU64()) orelse return;
                var value = try current.clone(self.allocator);
                errdefer value.deinit(self.allocator);
                try applyPatchTo(&value, patch, self.allocator);
                self.messages.put(id.toU64(), value, if (lookup == .present) .present else .partial, now_ms);
            },
            .deleted, .unavailable => return,
        }
    }

    fn putVoiceMember(self: *Managers, guild_id: Snowflake, user_id: Snowflake, voice_member: protocol.events.shared.Member, now_ms: u64) !void {
        const key = memberKey(guild_id, user_id);
        const status = self.members.status(key, now_ms, self.ttl_ms);
        if (status == .deleted or status == .unavailable) return;
        var value = if (self.members.get(key)) |previous| try previous.clone(self.allocator) else Member{ .guild_id = guild_id, .user_id = user_id };
        errdefer value.deinit(self.allocator);
        try value.nick.merge(self.allocator, voice_member.nick);
        // This shared wire model cannot distinguish omitted from empty roles.
        // Voice events therefore never clear roles; authoritative member
        // updates still can. New voice-only entries remain partial.
        if (voice_member.roles.len != 0) {
            const roles = try self.allocator.dupe(Snowflake, voice_member.roles);
            if (value.roles) |old| self.allocator.free(old);
            value.roles = roles;
        }
        var user_value: ?User = null;
        errdefer if (user_value) |*voice_user| voice_user.deinit(self.allocator);
        if (voice_member.user) |voice_user| {
            if (self.users.get(user_id.toU64())) |previous| {
                var copy = try previous.clone(self.allocator);
                errdefer copy.deinit(self.allocator);
                const username = try self.allocator.dupe(u8, voice_user.username);
                freeText(self.allocator, &copy.username);
                copy.username = username;
                if (voice_user.global_name) |name| {
                    const global_name = try self.allocator.dupe(u8, name);
                    freeText(self.allocator, &copy.global_name);
                    copy.global_name = global_name;
                }
                if (voice_user.bot) |bot| copy.bot = bot;
                user_value = copy;
            } else user_value = try userFrom(voice_user, self.allocator);
        }
        self.members.put(key, value, if (status == .present) .present else .partial, now_ms);
        if (user_value) |voice_user| self.users.put(user_id.toU64(), voice_user, if (self.users.status(user_id.toU64(), now_ms, self.ttl_ms) == .present) .present else .partial, now_ms);
    }

    fn putMember(self: *Managers, guild_id: Snowflake, event_member: protocol.events.shared.Member, now_ms: u64, update: bool) !void {
        const member_user = event_member.user orelse return;
        var value = Member{ .guild_id = guild_id, .user_id = member_user.id };
        errdefer value.deinit(self.allocator);
        // Optional update fields retain the previous value when omitted.
        if (update and event_member.nick.isAbsent()) {
            if (self.members.get(memberKey(guild_id, member_user.id))) |previous| {
                value.nick = try previous.nick.clone(self.allocator);
            }
        } else {
            value.nick = try Text.fromPresence(self.allocator, event_member.nick);
        }
        if (event_member.roles.len != 0) value.roles = try self.allocator.dupe(Snowflake, event_member.roles);
        self.members.put(memberKey(guild_id, member_user.id), value, .present, now_ms);
    }

    fn mergeMessage(self: *Managers, event_message: protocol.events.messages.Message, now_ms: u64) !void {
        const key = event_message.id.toU64();
        const lookup = self.messages.status(key, now_ms, self.ttl_ms);
        switch (lookup) {
            .miss, .stale => {
                const value = try messageFrom(event_message, self.allocator);
                self.messages.put(key, value, .partial, now_ms);
            },
            .present, .partial => {
                const current = self.messages.get(key) orelse return;
                var value = try current.clone(self.allocator);
                errdefer value.deinit(self.allocator);
                try value.content.merge(self.allocator, event_message.content);
                try value.edited_timestamp.merge(self.allocator, event_message.edited_timestamp);
                if (event_message.pinned) |pinned| value.pinned = pinned;
                if (event_message.channel_id) |channel_id| value.channel_id = channel_id;
                if (event_message.guild_id) |guild_id| value.guild_id = guild_id;
                if (event_message.author) |author| value.author_id = author.id;
                self.messages.put(key, value, if (lookup == .present) .present else .partial, now_ms);
            },
            .deleted, .unavailable => return,
        }
    }
};

fn memberKey(guild_id: Snowflake, user_id: Snowflake) u128 {
    return (@as(u128, guild_id.toU64()) << 64) | @as(u128, user_id.toU64());
}

/// Public form of the member cache key for callers that manage tombstones.
pub fn memberKeyFor(guild_id: Snowflake, user_id: Snowflake) u128 {
    return memberKey(guild_id, user_id);
}

fn channelGuildMatches(guild_id: *const u64, value: *const Channel) bool {
    const id = value.guild_id orelse return false;
    return id.toU64() == guild_id.*;
}

fn memberGuildMatches(guild_id: *const u64, value: *const Member) bool {
    return value.guild_id.toU64() == guild_id.*;
}

fn roleGuildMatches(guild_id: *const u64, value: *const Role) bool {
    return value.guild_id.toU64() == guild_id.*;
}

fn messageGuildMatches(guild_id: *const u64, value: *const Message) bool {
    const id = value.guild_id orelse return false;
    return id.toU64() == guild_id.*;
}

fn messageChannelMatches(channel_id: *const u64, value: *const Message) bool {
    const id = value.channel_id orelse return false;
    return id.toU64() == channel_id.*;
}

fn knownChannelType(value: anytype) ?u16 {
    const known = value.known() orelse return null;
    return @backingInt(known);
}

fn userFrom(user: protocol.events.shared.User, allocator: std.mem.Allocator) !User {
    var value = User{ .id = user.id, .bot = user.bot };
    errdefer value.deinit(allocator);
    value.username = try allocator.dupe(u8, user.username);
    value.global_name = try cloneText(allocator, user.global_name);
    return value;
}

fn guildFrom(guild: protocol.events.guilds.Guild, allocator: std.mem.Allocator) !Guild {
    var value = Guild{ .id = guild.id, .owner_id = guild.owner_id };
    if (guild.name.get()) |name| value.name = try allocator.dupe(u8, name);
    return value;
}

/// Public wrapper used by the REST facade so authoritative channel responses
/// keep overwrites, tags and kind data.
pub fn channelFromWire(channel: protocol.events.channels.Channel, allocator: std.mem.Allocator) !Channel {
    return channelFrom(channel, allocator);
}

fn channelFrom(channel: protocol.events.channels.Channel, allocator: std.mem.Allocator) !Channel {
    var value = Channel{
        .id = channel.id,
        .guild_id = channel.guild_id,
        .type = knownChannelType(channel.type),
        .flags = channel.flags orelse 0,
    };
    errdefer value.deinit(allocator);
    if (value.isObfuscated()) return value;
    if (channel.name.get()) |name| value.name = try allocator.dupe(u8, name);
    if (channel.permission_overwrites) |overwrites| {
        value.overwrites = try allocator.alloc(Overwrite, overwrites.len);
        for (overwrites, 0..) |overwrite, index| {
            value.overwrites.?[index] = .{
                .id = overwrite.id,
                .kind = if (overwrite.type.known()) |kind| @backingInt(kind) else 255,
                .allow = overwrite.allow.bits,
                .deny = overwrite.deny.bits,
            };
        }
    }
    if (channel.available_tags) |tags| {
        value.tags = try allocator.alloc(ForumTag, tags.len);
        var filled: usize = 0;
        errdefer {
            for (value.tags.?[0..filled]) |*tag| tag.deinit(allocator);
            allocator.free(value.tags.?);
            value.tags = null;
        }
        for (tags, 0..) |tag, index| {
            var copy = ForumTag{
                .id = tag.id,
                .moderated = tag.moderated,
                .emoji_id = tag.emoji_id,
            };
            errdefer copy.deinit(allocator);
            copy.name = try allocator.dupe(u8, tag.name);
            if (tag.emoji_name) |name| copy.emoji_name = try allocator.dupe(u8, name);
            value.tags.?[index] = copy;
            filled += 1;
        }
    }
    return value;
}

/// Public wrapper used by the REST facade to build an owned rule snapshot.
pub fn automodRuleFromWire(
    wire: protocol.models.automod.AutoModerationRuleResponse,
    allocator: std.mem.Allocator,
) !AutomodRule {
    const name = try allocator.dupe(u8, wire.name);
    errdefer allocator.free(name);
    const actions_json = try std.json.Stringify.valueAlloc(allocator, wire.actions, .{});
    errdefer allocator.free(actions_json);
    var trigger_metadata_json: ?[]u8 = null;
    errdefer if (trigger_metadata_json) |text| allocator.free(text);
    if (wire.trigger_metadata) |metadata| {
        trigger_metadata_json = try std.json.Stringify.valueAlloc(allocator, metadata, .{});
    }
    return .{
        .id = wire.id,
        .guild_id = wire.guild_id,
        .creator_id = wire.creator_id,
        .name = name,
        .enabled = wire.enabled,
        .event_kind = if (wire.event_type.known()) |kind| @backingInt(kind) else null,
        .trigger_kind = if (wire.trigger_type.known()) |kind| @backingInt(kind) else null,
        .trigger_metadata_json = trigger_metadata_json,
        .actions_json = actions_json,
    };
}

/// Public wrapper used by the REST facade to build an owned team snapshot.
pub fn teamFromWire(wire: protocol.models.applications.TeamResponse, allocator: std.mem.Allocator) !Team {
    const name = try allocator.dupe(u8, wire.name);
    errdefer allocator.free(name);
    var icon = try cloneText(allocator, wire.icon);
    errdefer freeText(allocator, &icon);

    const members = try allocator.alloc(TeamMember, wire.members.len);
    var filled: usize = 0;
    errdefer {
        for (members[0..filled]) |*member| member.deinit(allocator);
        allocator.free(members);
    }
    for (wire.members, 0..) |member, index| {
        members[index] = try teamMemberFromWire(member, allocator);
        filled += 1;
    }

    return .{
        .id = wire.id,
        .name = name,
        .owner_user_id = wire.owner_user_id,
        .icon = icon,
        .members = members,
    };
}

fn teamMemberFromWire(
    wire: protocol.models.applications.TeamMemberResponse,
    allocator: std.mem.Allocator,
) !TeamMember {
    const role = try allocator.dupe(u8, wire.role);
    errdefer allocator.free(role);
    const permissions = try allocator.alloc([]u8, wire.permissions.len);
    var filled: usize = 0;
    errdefer {
        for (permissions[0..filled]) |permission| allocator.free(permission);
        allocator.free(permissions);
    }
    for (wire.permissions, 0..) |permission, index| {
        permissions[index] = try allocator.dupe(u8, permission);
        filled += 1;
    }
    return .{
        .user_id = wire.user.id,
        .team_id = wire.team_id,
        .membership_state = if (wire.membership_state.known()) |state| @backingInt(state) else null,
        .role = role,
        .permissions = permissions,
    };
}

fn messageFrom(event_message: protocol.events.messages.Message, allocator: std.mem.Allocator) !Message {
    var value = Message{
        .id = event_message.id,
        .channel_id = event_message.channel_id,
        .guild_id = event_message.guild_id,
        .author_id = if (event_message.author) |author| author.id else null,
        .pinned = event_message.pinned,
    };
    errdefer value.deinit(allocator);
    value.content = try Text.fromPresence(allocator, event_message.content);
    value.edited_timestamp = try Text.fromPresence(allocator, event_message.edited_timestamp);
    return value;
}

/// Public wrapper used by the REST facade to cache an authoritative role row.
pub fn roleFromWire(guild_id: Snowflake, wire: protocol.events.roles.Role, allocator: std.mem.Allocator) !Role {
    return roleFrom(guild_id, wire, allocator);
}

fn roleFrom(guild_id: Snowflake, role: protocol.events.roles.Role, allocator: std.mem.Allocator) !Role {
    // Malformed permission text fails closed: the role is cached with no
    // grants rather than aborting the whole gateway event.
    var permissions: u64 = 0;
    if (protocol.permissions.Permissions.parseDecimal(role.permissions)) |parsed| {
        permissions = parsed.bits;
    } else |_| {}
    return .{
        .id = role.id,
        .guild_id = guild_id,
        .name = try allocator.dupe(u8, role.name),
        .color = role.color,
        .position = role.position,
        .permissions = permissions,
    };
}

fn applyPatchTo(value: *Message, patch: MessagePatch, allocator: std.mem.Allocator) !void {
    switch (patch.content) {
        .absent => {},
        .clear => {
            value.content.deinit(allocator);
            value.content = .null;
        },
        .value => |text| {
            const copy = try allocator.dupe(u8, text);
            value.content.deinit(allocator);
            value.content = .{ .value = copy };
        },
    }
    switch (patch.edited_timestamp) {
        .absent => {},
        .clear => {
            value.edited_timestamp.deinit(allocator);
            value.edited_timestamp = .null;
        },
        .value => |text| {
            const copy = try allocator.dupe(u8, text);
            value.edited_timestamp.deinit(allocator);
            value.edited_timestamp = .{ .value = copy };
        },
    }
    switch (patch.pinned) {
        .absent => {},
        .clear => value.pinned = null,
        .value => |pinned| value.pinned = pinned,
    }
}

test "message partial update preserves absent fields and clears explicit null" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const create = try std.json.parseFromSlice(
        protocol.events.messages.Message,
        std.testing.allocator,
        \\{"id":"1","channel_id":"2","content":"hello","edited_timestamp":null,"pinned":false}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer create.deinit();
    managers.messages.put(1, try messageFrom(create.value, std.testing.allocator), .present, 0);

    const update = try std.json.parseFromSlice(
        protocol.events.messages.Message,
        std.testing.allocator,
        \\{"id":"1","channel_id":"2","pinned":true}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer update.deinit();
    try managers.applyGatewayEvent(.{ .message_update = update.value }, 10);

    const cached = managers.message(try Snowflake.parse("1")).?;
    try std.testing.expectEqualStrings("hello", cached.content.get().?);
    try std.testing.expectEqual(true, cached.pinned.?);

    try managers.applyMessagePatch(try Snowflake.parse("1"), .{ .content = .clear }, 20);
    const cleared = managers.message(try Snowflake.parse("1")).?;
    try std.testing.expect(cleared.content.get() == null);
}

test "obfuscated Gateway channels invalidate complete cached metadata" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();
    const id = try Snowflake.parse("2");
    const visible = try std.json.parseFromSlice(protocol.events.channels.Channel, std.testing.allocator,
        \\{"id":"2","type":0,"guild_id":"1","name":"visible","flags":1099511627776,"permission_overwrites":[{"id":"1","type":0,"allow":"1024","deny":"0"}]}
    , .{ .ignore_unknown_fields = true });
    defer visible.deinit();
    try managers.applyGatewayEvent(.{ .channel_create = visible.value }, 0);
    try std.testing.expectEqual(Lookup.present, managers.channelStatus(id, 0));

    const hidden = try std.json.parseFromSlice(protocol.events.channels.Channel, std.testing.allocator,
        \\{"id":"2","type":0,"guild_id":"1","name":"___hidden___","flags":131072,"permission_overwrites":[{"id":"1","type":0,"allow":"0","deny":"1024"}]}
    , .{ .ignore_unknown_fields = true });
    defer hidden.deinit();
    try managers.applyGatewayEvent(.{ .channel_update = hidden.value }, 1);
    try std.testing.expectEqual(Lookup.partial, managers.channelStatus(id, 1));
    try std.testing.expectEqual(protocol.events.channels.channel_obfuscated, managers.channel(id).?.flags);
    var snapshot = (try managers.channels.snapshot(id.toU64(), std.testing.allocator)).?;
    defer snapshot.deinit(std.testing.allocator);
    try std.testing.expect(snapshot.isObfuscated());
    try std.testing.expect(managers.channel(id).?.name == null);
    try std.testing.expect(managers.channel(id).?.overwrites == null);

    try managers.applyGatewayEvent(.{ .channel_update = visible.value }, 2);
    try std.testing.expectEqual(Lookup.present, managers.channelStatus(id, 2));
    try std.testing.expectEqualStrings("visible", managers.channel(id).?.name.?);
    try std.testing.expectEqual(@as(u64, 1) << 40, managers.channel(id).?.flags);
    try std.testing.expect(!managers.channel(id).?.isObfuscated());
    try managers.applyGatewayEvent(.{ .channel_delete = hidden.value }, 3);
    try std.testing.expectEqual(Lookup.deleted, managers.channelStatus(id, 3));
}

test "obfuscated guild channels remain partial across interaction permissions" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();
    const guild_id = try Snowflake.parse("1");
    const channel_id = try Snowflake.parse("2");
    const user_id = try Snowflake.parse("11");
    const guild = try std.json.parseFromSlice(protocol.events.guilds.Guild, std.testing.allocator,
        \\{"id":"1","owner_id":"11","channels":[{"id":"2","type":0,"flags":131072,"name":"not-a-visibility-signal","available_tags":[{"id":"3","name":"redacted","moderated":false}]}]}
    , .{ .ignore_unknown_fields = true });
    defer guild.deinit();
    try managers.applyGatewayEvent(.{ .guild_create = guild.value }, 0);
    try std.testing.expectEqual(Lookup.partial, managers.channelStatus(channel_id, 0));
    try std.testing.expectEqual(guild_id, managers.channel(channel_id).?.guild_id.?);
    try std.testing.expect(managers.channel(channel_id).?.name == null);
    try std.testing.expect(managers.channel(channel_id).?.tags == null);
    managers.members.put(memberKey(guild_id, user_id), .{ .guild_id = guild_id, .user_id = user_id }, .present, 0);
    try std.testing.expectError(error.MissingChannel, managers.effectivePermissions(guild_id, channel_id, user_id, 0));

    const payloads = [_][]const u8{
        \\{"id":"3","application_id":"9","type":2,"token":"fixture","version":1,"app_permissions":"1024","user":{"id":"11","username":"one"},"channel":{"id":"2","type":0,"name":"interaction-visible","flags":0}}
        ,
        \\{"id":"4","application_id":"9","type":2,"token":"fixture","version":1,"app_permissions":"0","user":{"id":"12","username":"two"},"channel":{"id":"2","type":0,"name":"other-interaction","flags":0}}
        ,
    };
    for (payloads, [_]u64{ 1024, 0 }) |payload, expected_permissions| {
        const interaction = try std.json.parseFromSlice(protocol.events.interactions.Interaction, std.testing.allocator, payload, .{ .ignore_unknown_fields = true });
        defer interaction.deinit();
        try std.testing.expectEqual(expected_permissions, interaction.value.app_permissions.?.bits);
        try managers.applyGatewayEvent(.{ .interaction_create = interaction.value }, 1);
        try std.testing.expectEqual(Lookup.partial, managers.channelStatus(channel_id, 1));
        try std.testing.expect(managers.channel(channel_id).?.isObfuscated());
        try std.testing.expect(managers.channel(channel_id).?.name == null);
    }
}

test "guild unavailable is not deletion and cache misses do not fetch" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild = try Snowflake.parse("1");
    try std.testing.expectEqual(Lookup.miss, managers.guildStatus(guild, 0));
    try std.testing.expect(managers.guild(guild) == null);

    const unavailable = try std.json.parseFromSlice(
        protocol.events.guilds.Guild,
        std.testing.allocator,
        \\{"id":"1","unavailable":true}
    ,
        .{},
    );
    defer unavailable.deinit();
    try managers.applyGatewayEvent(.{ .guild_delete = unavailable.value }, 0);
    try std.testing.expectEqual(Lookup.unavailable, managers.guildStatus(guild, 0));
    try std.testing.expect(managers.guild(guild) == null);

    const deleted = try std.json.parseFromSlice(
        protocol.events.guilds.Guild,
        std.testing.allocator,
        \\{"id":"1"}
    ,
        .{},
    );
    defer deleted.deinit();
    try managers.applyGatewayEvent(.{ .guild_delete = deleted.value }, 1);
    try std.testing.expectEqual(Lookup.deleted, managers.guildStatus(guild, 1));
}

test "eviction is bounded and snapshots survive mutation" {
    var managers = try Managers.init(std.testing.allocator, .{ .users = 1, .messages = 1 });
    defer managers.deinit();

    const one = try Snowflake.parse("1");
    const two = try Snowflake.parse("2");
    managers.users.put(one.toU64(), .{ .id = one, .username = try std.testing.allocator.dupe(u8, "one") }, .present, 0);
    managers.users.put(two.toU64(), .{ .id = two, .username = try std.testing.allocator.dupe(u8, "two") }, .present, 0);

    const snapshot = (try managers.users.snapshot(one.toU64(), std.testing.allocator));
    try std.testing.expect(snapshot == null);
    try std.testing.expectEqual(@as(usize, 1), managers.users.count());
    try std.testing.expectEqualStrings("two", managers.user(two).?.username.?);
}

test "clone and conversion allocations roll back on failure" {
    const Fixture = struct {
        fn userClone(allocator: std.mem.Allocator) !void {
            var username = [_]u8{ 'u', 's', 'e', 'r' };
            var global_name = [_]u8{'g'};
            var copy = try (User{
                .id = try Snowflake.parse("1"),
                .username = &username,
                .global_name = &global_name,
            }).clone(allocator);
            copy.deinit(allocator);
        }

        fn messageClone(allocator: std.mem.Allocator) !void {
            var content = [_]u8{ 'h', 'i' };
            var edited = [_]u8{'t'};
            var copy = try (Message{
                .id = try Snowflake.parse("1"),
                .content = .{ .value = &content },
                .edited_timestamp = .{ .value = &edited },
            }).clone(allocator);
            copy.deinit(allocator);
        }

        fn userConvert(allocator: std.mem.Allocator) !void {
            var value = try userFrom(.{
                .id = try Snowflake.parse("1"),
                .username = "user",
                .global_name = "global",
            }, allocator);
            value.deinit(allocator);
        }

        fn messageConvert(allocator: std.mem.Allocator) !void {
            var value = try messageFrom(.{
                .id = try Snowflake.parse("1"),
                .content = .{ .value = "hi" },
                .edited_timestamp = .{ .value = "t" },
            }, allocator);
            value.deinit(allocator);
        }
    };

    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.userClone, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.messageClone, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.userConvert, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.messageConvert, .{});
}

test "rule and team conversions own ids, raw kinds and serialized branches" {
    var rule_wire = try std.json.parseFromSlice(
        protocol.models.automod.AutoModerationRuleResponse,
        std.testing.allocator,
        \\{"id":"20","guild_id":"1","name":"spam","creator_id":"2","event_type":99,
        \\"trigger_type":1,"trigger_metadata":{"keyword_filter":["bad"]},
        \\"actions":[{"type":1}],"enabled":true,"exempt_roles":[],"exempt_channels":[]}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer rule_wire.deinit();
    var rule = try automodRuleFromWire(rule_wire.value, std.testing.allocator);
    defer rule.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u64, 20), rule.id.toU64());
    try std.testing.expectEqual(@as(?i32, null), rule.event_kind);
    try std.testing.expectEqual(@as(?i32, 1), rule.trigger_kind);
    try std.testing.expectEqualStrings("{\"keyword_filter\":[\"bad\"]}", rule.trigger_metadata_json.?);
    try std.testing.expectEqualStrings("[{\"type\":1}]", rule.actions_json);

    var team_wire = try std.json.parseFromSlice(
        protocol.models.applications.TeamResponse,
        std.testing.allocator,
        \\{"id":"40","icon":null,"name":"team","owner_user_id":"41","members":[
        \\{"user":{"id":"41","username":"owner","avatar":null,"discriminator":"0",
        \\"public_flags":0,"flags":0,"global_name":null},"team_id":"40",
        \\"membership_state":2,"role":"admin","permissions":["administrator"]}]}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer team_wire.deinit();
    var team = try teamFromWire(team_wire.value, std.testing.allocator);
    defer team.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("team", team.name);
    try std.testing.expectEqual(@as(usize, 1), team.members.len);
    try std.testing.expectEqual(@as(?u8, 2), team.members[0].membership_state);
    try std.testing.expectEqualStrings("administrator", team.members[0].permissions[0]);
}

test "rule and team conversion allocation failure is leak free" {
    const Fixture = struct {
        fn rule(allocator: std.mem.Allocator) !void {
            var parsed = try std.json.parseFromSlice(
                protocol.models.automod.AutoModerationRuleResponse,
                allocator,
                \\{"id":"20","guild_id":"1","name":"spam","creator_id":"2",
                \\"event_type":1,"trigger_type":1,"trigger_metadata":{"keyword_filter":["bad"]},
                \\"actions":[{"type":1}],"enabled":true,"exempt_roles":[],"exempt_channels":[]}
            ,
                .{ .ignore_unknown_fields = true },
            );
            defer parsed.deinit();
            var value = try automodRuleFromWire(parsed.value, allocator);
            value.deinit(allocator);
        }

        fn team(allocator: std.mem.Allocator) !void {
            var parsed = try std.json.parseFromSlice(
                protocol.models.applications.TeamResponse,
                allocator,
                \\{"id":"40","icon":null,"name":"team","owner_user_id":"41","members":[
                \\{"user":{"id":"41","username":"owner","avatar":null,"discriminator":"0",
                \\"public_flags":0,"flags":0,"global_name":null},"team_id":"40",
                \\"membership_state":2,"role":"admin","permissions":["administrator"]}]}
            ,
                .{ .ignore_unknown_fields = true },
            );
            defer parsed.deinit();
            var value = try teamFromWire(parsed.value, allocator);
            value.deinit(allocator);
        }
    };
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.rule, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.team, .{});
}

test "partial messages remain partial until an authoritative create" {
    var managers = try Managers.init(std.testing.allocator, .{ .messages = 2 });
    defer managers.deinit();
    const id = try Snowflake.parse("1");

    try managers.applyMessagePatch(id, .{ .content = .{ .value = "first" } }, 0);
    try std.testing.expectEqual(Lookup.partial, managers.messageStatus(id, 0));

    try managers.applyMessagePatch(id, .{ .pinned = .{ .value = true } }, 1);
    try std.testing.expectEqual(Lookup.partial, managers.messageStatus(id, 1));
    try std.testing.expectEqualStrings("first", managers.message(id).?.content.get().?);

    const update = try std.json.parseFromSlice(
        protocol.events.messages.Message,
        std.testing.allocator,
        \\{"id":"1","pinned":false}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer update.deinit();
    try managers.applyGatewayEvent(.{ .message_update = update.value }, 2);
    try std.testing.expectEqual(Lookup.partial, managers.messageStatus(id, 2));

    const create = try std.json.parseFromSlice(
        protocol.events.messages.Message,
        std.testing.allocator,
        \\{"id":"1","channel_id":"2","content":"full","pinned":false}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer create.deinit();
    try managers.applyGatewayEvent(.{ .message_create = create.value }, 3);
    try std.testing.expectEqual(Lookup.present, managers.messageStatus(id, 3));
    try std.testing.expectEqualStrings("full", managers.message(id).?.content.get().?);

    managers.messages.put(id.toU64(), Message{ .id = id }, .deleted, 4);
    try managers.applyMessagePatch(id, .{ .content = .{ .value = "ignored" } }, 5);
    try std.testing.expectEqual(Lookup.deleted, managers.messageStatus(id, 5));
}

test "message patch allocation failure preserves the cached entry" {
    const Fixture = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var managers = try Managers.init(allocator, .{ .messages = 1 });
            defer managers.deinit();
            const id = try Snowflake.parse("1");

            const create = try std.json.parseFromSlice(
                protocol.events.messages.Message,
                allocator,
                \\{"id":"1","channel_id":"2","content":"old","pinned":false}
            ,
                .{ .ignore_unknown_fields = true },
            );
            defer create.deinit();
            try managers.applyGatewayEvent(.{ .message_create = create.value }, 0);

            managers.applyMessagePatch(id, .{ .content = .{ .value = "new" } }, 1) catch |err| {
                const cached = managers.message(id) orelse return err;
                try std.testing.expectEqualStrings("old", cached.content.get().?);
                try std.testing.expectEqual(Lookup.present, managers.messageStatus(id, 0));
                return err;
            };
            try std.testing.expectEqualStrings("new", managers.message(id).?.content.get().?);
        }
    };
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Fixture.run, .{});
}

test "cache-off mode ignores gateway events without allocating entries" {
    var managers = try Managers.init(std.testing.allocator, .{ .cache_enabled = false });
    defer managers.deinit();

    const create = try std.json.parseFromSlice(
        protocol.events.messages.Message,
        std.testing.allocator,
        \\{"id":"1","channel_id":"2","content":"hello"}
    ,
        .{ .ignore_unknown_fields = true },
    );
    defer create.deinit();
    try managers.applyGatewayEvent(.{ .message_create = create.value }, 0);

    const id = try Snowflake.parse("1");
    try std.testing.expectEqual(Lookup.miss, managers.messageStatus(id, 0));
    try std.testing.expect(managers.message(id) == null);
}

test "guild and channel deletion cascade to dependent caches" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild = try Snowflake.parse("1");
    const channel = try Snowflake.parse("10");
    const user = try Snowflake.parse("2");
    managers.channels.put(channel.toU64(), .{ .id = channel, .guild_id = guild }, .present, 0);
    managers.members.put(memberKey(guild, user), .{ .guild_id = guild, .user_id = user }, .present, 0);
    managers.roles.put(3, .{ .id = try Snowflake.parse("3"), .guild_id = guild }, .present, 0);
    managers.messages.put(4, .{ .id = try Snowflake.parse("4"), .channel_id = channel, .guild_id = guild }, .present, 0);

    const guild_deleted = try std.json.parseFromSlice(
        protocol.events.guilds.Guild,
        std.testing.allocator,
        \\{"id":"1"}
    ,
        .{},
    );
    defer guild_deleted.deinit();
    try managers.applyGatewayEvent(.{ .guild_delete = guild_deleted.value }, 1);
    try std.testing.expectEqual(Lookup.deleted, managers.guildStatus(guild, 1));
    try std.testing.expectEqual(Lookup.miss, managers.channelStatus(channel, 1));
    try std.testing.expectEqual(Lookup.miss, managers.memberStatus(guild, user, 1));
    try std.testing.expectEqual(Lookup.miss, managers.roleStatus(try Snowflake.parse("3"), 1));
    try std.testing.expectEqual(Lookup.miss, managers.messageStatus(try Snowflake.parse("4"), 1));

    managers.channels.put(channel.toU64(), .{ .id = channel, .guild_id = guild }, .present, 2);
    managers.messages.put(5, .{ .id = try Snowflake.parse("5"), .channel_id = channel }, .present, 2);
    const channel_deleted = try std.json.parseFromSlice(
        protocol.events.channels.Channel,
        std.testing.allocator,
        \\{"id":"10","guild_id":"1","type":0}
    ,
        .{},
    );
    defer channel_deleted.deinit();
    try managers.applyGatewayEvent(.{ .channel_delete = channel_deleted.value }, 3);
    try std.testing.expectEqual(Lookup.miss, managers.messageStatus(try Snowflake.parse("5"), 3));
}

test "partial member update retains omitted nickname and clears explicit null" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();
    const guild = Snowflake.fromU64(1);
    const user = protocol.events.shared.User{ .id = Snowflake.fromU64(2), .username = "user" };
    try managers.putMember(guild, .{ .user = user, .nick = .{ .value = "nickname" } }, 0, false);
    try managers.putMember(guild, .{ .user = user, .roles = &.{} }, 1, true);
    try std.testing.expectEqualStrings("nickname", managers.member(guild, user.id).?.nick.get().?);
    try managers.putMember(guild, .{ .user = user, .nick = .null }, 2, true);
    try std.testing.expect(managers.member(guild, user.id).?.nick == .null);
}

test "storeMember caches an authoritative member row" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild = try Snowflake.parse("1");
    const user = try Snowflake.parse("2");
    managers.storeMember(.{
        .guild_id = guild,
        .user_id = user,
        .nick = .{ .value = try std.testing.allocator.dupe(u8, "nick") },
    }, 0);

    try std.testing.expectEqual(Lookup.present, managers.memberStatus(guild, user, 0));
    try std.testing.expectEqualStrings("nick", managers.member(guild, user).?.nick.get().?);
}

test "effective permissions apply role and member overwrites" {
    const permissions = protocol.permissions;
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild_id = try Snowflake.parse("1");
    const role_id = try Snowflake.parse("3");
    const user_id = try Snowflake.parse("2");
    const channel_id = try Snowflake.parse("4");

    managers.guilds.put(guild_id.toU64(), .{ .id = guild_id, .owner_id = null }, .present, 0);
    managers.roles.put(guild_id.toU64(), .{
        .id = guild_id,
        .guild_id = guild_id,
        .permissions = permissions.VIEW_CHANNEL,
    }, .present, 0);
    managers.roles.put(role_id.toU64(), .{
        .id = role_id,
        .guild_id = guild_id,
        .permissions = permissions.SEND_MESSAGES,
    }, .present, 0);
    managers.members.put(memberKey(guild_id, user_id), .{
        .guild_id = guild_id,
        .user_id = user_id,
        .roles = try std.testing.allocator.dupe(Snowflake, &.{role_id}),
    }, .present, 0);
    managers.channels.put(channel_id.toU64(), .{
        .id = channel_id,
        .guild_id = guild_id,
        .overwrites = try std.testing.allocator.dupe(Overwrite, &.{
            .{ .id = guild_id, .kind = 0, .deny = permissions.VIEW_CHANNEL },
            .{ .id = role_id, .kind = 0, .allow = permissions.SEND_MESSAGES },
            .{ .id = user_id, .kind = 1, .allow = permissions.VIEW_CHANNEL },
            .{ .id = user_id, .kind = 9, .allow = permissions.ADMINISTRATOR },
        }),
    }, .present, 0);

    const effective = try managers.effectivePermissions(guild_id, channel_id, user_id, 0);
    try std.testing.expect(effective.has(permissions.VIEW_CHANNEL));
    try std.testing.expect(effective.has(permissions.SEND_MESSAGES));
    try std.testing.expect(!effective.has(permissions.ADMINISTRATOR));

    managers.roles.put(role_id.toU64(), .{ .id = role_id, .guild_id = guild_id }, .deleted, 0);
    try std.testing.expectError(
        error.IncompleteMember,
        managers.effectivePermissions(guild_id, channel_id, user_id, 0),
    );
}

test "guild owners receive the known permission mask" {
    const permissions = protocol.permissions;
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild_id = try Snowflake.parse("1");
    const user_id = try Snowflake.parse("2");
    managers.guilds.put(guild_id.toU64(), .{ .id = guild_id, .owner_id = user_id }, .present, 0);
    managers.members.put(memberKey(guild_id, user_id), .{ .guild_id = guild_id, .user_id = user_id }, .present, 0);
    managers.channels.put(9, .{ .id = try Snowflake.parse("9"), .guild_id = guild_id }, .present, 0);

    const effective = try managers.effectivePermissions(guild_id, try Snowflake.parse("9"), user_id, 0);
    try std.testing.expectEqual(permissions.known_mask, effective.bits);
}

test "cached role grants and revokes keep member rows owned" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const guild = try Snowflake.parse("1");
    const user = try Snowflake.parse("2");
    const role = try Snowflake.parse("3");

    try managers.addCachedRole(guild, user, role, 0);
    try std.testing.expect(managers.member(guild, user) == null);

    managers.storeMember(.{ .guild_id = guild, .user_id = user }, 0);
    try managers.addCachedRole(guild, user, role, 0);
    try managers.addCachedRole(guild, user, role, 0);
    try std.testing.expectEqual(@as(usize, 1), managers.member(guild, user).?.roles.?.len);
    try std.testing.expectEqual(role.toU64(), managers.member(guild, user).?.roles.?[0].toU64());

    try managers.removeCachedRole(guild, user, try Snowflake.parse("9"), 0);
    try std.testing.expect(managers.member(guild, user).?.roles != null);

    try managers.removeCachedRole(guild, user, role, 0);
    try std.testing.expect(managers.member(guild, user).?.roles == null);
    try managers.removeCachedRole(guild, user, role, 0);
    try std.testing.expect(managers.member(guild, user).?.roles == null);
}

test "channel kinds map known numbers and reject unknown ones" {
    const text = Channel{ .id = try Snowflake.parse("1"), .type = 0 };
    const forum = Channel{ .id = try Snowflake.parse("1"), .type = 15 };
    const voice = Channel{ .id = try Snowflake.parse("1"), .type = 2 };
    const future = Channel{ .id = try Snowflake.parse("1"), .type = 99 };
    const missing = Channel{ .id = try Snowflake.parse("1") };

    try std.testing.expectEqual(ChannelKind.guild_text, text.kind());
    try std.testing.expect(text.isTextLike());
    try std.testing.expectEqual(ChannelKind.guild_forum, forum.kind());
    try std.testing.expect(forum.isTextLike());
    try std.testing.expectEqual(ChannelKind.guild_voice, voice.kind());
    try std.testing.expect(!voice.isTextLike());
    try std.testing.expectEqual(ChannelKind.unknown, future.kind());
    try std.testing.expectEqual(ChannelKind.unknown, missing.kind());
}

test "guild create seeds roles, channels and members for permission checks" {
    const permissions = protocol.permissions;
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();

    const payload =
        \\{"id":"1","owner_id":"9","roles":[
        \\{"id":"1","name":"@everyone","color":0,"colors":{"primary_color":0},"hoist":false,"position":0,"permissions":"1024","managed":false,"mentionable":false,"flags":0},
        \\{"id":"3","name":"sender","color":0,"colors":{"primary_color":0},"hoist":false,"position":1,"permissions":"2048","managed":false,"mentionable":false,"flags":0}
        \\],"channels":[{"id":"4","type":0,"guild_id":"1","name":"general","permission_overwrites":[{"id":"3","type":0,"allow":"2048","deny":"1024"}]}],
        \\"members":[{"user":{"id":"2","username":"member"},"roles":["3"],"joined_at":"2026-01-01T00:00:00Z"}]}
    ;
    var parsed = try std.json.parseFromSlice(protocol.events.guilds.Guild, std.testing.allocator, payload, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();

    const guild_id = try Snowflake.parse("1");
    const user_id = try Snowflake.parse("2");
    const channel_id = try Snowflake.parse("4");
    try managers.applyGatewayEvent(.{ .guild_create = parsed.value }, 0);

    try std.testing.expectEqual(Lookup.present, managers.guildStatus(guild_id, 0));
    try std.testing.expectEqual(Lookup.present, managers.memberStatus(guild_id, user_id, 0));
    try std.testing.expectEqual(Lookup.present, managers.channelStatus(channel_id, 0));

    const effective = try managers.effectivePermissions(guild_id, channel_id, user_id, 0);
    try std.testing.expect(effective.has(permissions.SEND_MESSAGES));
    try std.testing.expect(!effective.has(permissions.VIEW_CHANNEL));
}
fn voiceMemberFixture(allocator: std.mem.Allocator) !void {
    var managers = try Managers.init(allocator, .{});
    defer managers.deinit();
    const guild = Snowflake.fromU64(1);
    const user_id = Snowflake.fromU64(2);
    const user = protocol.events.shared.User{ .id = user_id, .username = "voice-user" };
    try managers.applyGatewayEvent(.{ .user_update = .{ .id = user_id, .username = "original", .global_name = "Full name", .bot = true } }, 0);
    var roles = [_]Snowflake{Snowflake.fromU64(3)};
    try managers.putMember(guild, .{ .user = user, .nick = .{ .value = "retained" }, .roles = &roles }, 0, false);
    const state = protocol.events.voice.VoiceState{
        .guild_id = guild,
        .channel_id = null,
        .user_id = user_id,
        .member = .{ .user = user },
        .session_id = "session",
        .deaf = true,
        .mute = true,
        .self_deaf = false,
        .self_mute = false,
        .self_video = false,
        .suppress = false,
    };
    try managers.applyGatewayEvent(.{ .voice_state_update = state }, 1);
    try std.testing.expectEqualStrings("retained", managers.member(guild, user_id).?.nick.get().?);
    try std.testing.expectEqual(@as(usize, 1), managers.member(guild, user_id).?.roles.?.len);
    try std.testing.expectEqual(Lookup.present, managers.memberStatus(guild, user_id, 1));
    try std.testing.expectEqualStrings("voice-user", managers.user(user_id).?.username.?);
    try std.testing.expectEqualStrings("Full name", managers.user(user_id).?.global_name.?);
    try std.testing.expectEqual(Lookup.present, managers.userStatus(user_id, 1));
    try managers.applyGatewayEvent(.{ .voice_state_update = state }, 2);
    var clear = state;
    clear.member = .{ .nick = .null };
    try managers.applyGatewayEvent(.{ .voice_state_update = clear }, 2);
    try std.testing.expect(managers.member(guild, user_id).?.nick == .null);
    try std.testing.expectEqual(@as(usize, 1), managers.member(guild, user_id).?.roles.?.len);
}

test "voice enrichment preserves complete member state and allocation cleanup" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, voiceMemberFixture, .{});
}

test "voice enrichment tolerates absent members users disabled caches and leaves" {
    var managers = try Managers.init(std.testing.allocator, .{});
    defer managers.deinit();
    const guild = Snowflake.fromU64(1);
    const user_id = Snowflake.fromU64(2);
    var state = protocol.events.voice.VoiceState{
        .guild_id = guild,
        .channel_id = null,
        .user_id = user_id,
        .session_id = "session",
        .deaf = false,
        .mute = false,
        .self_deaf = false,
        .self_mute = false,
        .self_video = false,
        .suppress = false,
    };
    try managers.applyGatewayEvent(.{ .voice_state_update = state }, 0);
    try std.testing.expectEqual(Lookup.miss, managers.memberStatus(guild, user_id, 0));
    state.member = .{ .nick = .{ .value = "partial" } };
    try managers.applyGatewayEvent(.{ .voice_state_update = state }, 1);
    try std.testing.expectEqual(Lookup.partial, managers.memberStatus(guild, user_id, 1));
    try std.testing.expectEqual(Lookup.miss, managers.userStatus(user_id, 1));
    try std.testing.expectEqualStrings("partial", managers.member(guild, user_id).?.nick.get().?);
    managers.cache_enabled = false;
    state.member = .{ .nick = .null };
    try managers.applyGatewayEvent(.{ .voice_state_update = state }, 2);
    try std.testing.expectEqualStrings("partial", managers.member(guild, user_id).?.nick.get().?);
    managers.cache_enabled = true;
    state.member = .{ .user = .{ .id = Snowflake.fromU64(9), .username = "mismatch" } };
    try std.testing.expectError(error.InvalidVoiceMember, managers.applyGatewayEvent(.{ .voice_state_update = state }, 3));
    state.guild_id = null;
    try managers.applyGatewayEvent(.{ .voice_state_update = state }, 4);
    try std.testing.expectEqual(Lookup.miss, managers.userStatus(Snowflake.fromU64(9), 4));
}
