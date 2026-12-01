//! Shared Discord wire models, batch 1.
//!
//! String unions whose values are still evolving are mapped to `[]const u8`
//! wire fields rather than brittle enums. Numeric unions with stable values use
//! integer enums. Response arrays borrow the JSON parse arena.

const std = @import("std");
const permissions = @import("../permissions.zig");
const json = @import("../json.zig");

pub const ActionTypes = []const u8;
pub const AvailableLocalesEnum = []const u8;
pub const HasOption = []const u8;
pub const Int53Type = i64;

pub const AfkTimeouts = enum(i32) {
    one_minute = 60,
    five_minutes = 300,
    fifteen_minutes = 900,
    thirty_minutes = 1800,
    one_hour = 3600,
};

pub const AuthorType = enum {
    user,
    bot,
    webhook,
    no_user,
    no_bot,
    no_webhook,

    pub fn wireName(self: AuthorType) []const u8 {
        return switch (self) {
            .user => "user",
            .bot => "bot",
            .webhook => "webhook",
            .no_user => "-user",
            .no_bot => "-bot",
            .no_webhook => "-webhook",
        };
    }
};

pub const AutomodActionType = enum(i32) {
    block_message = 1,
    flag_to_channel = 2,
    user_communication_disabled = 3,
    quarantine_user = 4,
};

pub const AutomodEventType = enum(i32) {
    message_send = 1,
    guild_member_join_or_update = 2,
};

pub const AutomodKeywordPresetType = enum(i32) {
    profanity = 1,
    sexual_content = 2,
    slurs = 3,
};

pub const AutomodTriggerType = enum(i32) {
    keyword = 1,
    ml_spam = 3,
    default_keyword_list = 4,
    mention_spam = 5,
    user_profile = 6,
};

pub const ContentScanMetadataResponse = struct {
    flags: u64,
};

pub const EntityMetadataExternal = struct {
    location: []const u8,
};

pub const EntityMetadataExternalResponse = struct {
    location: []const u8,
};

pub const Error = struct {
    code: i32,
    message: []const u8,
};

pub const GatewayBotSessionStartLimitResponse = struct {
    max_concurrency: u32,
    remaining: u32,
    reset_after: u64,
    total: u32,
};

pub const GatewayResponse = struct {
    url: []const u8,
};

pub const GithubAuthor = struct {
    name: []const u8,
    username: ?[]const u8 = null,
};

pub const GithubCheckApp = struct {
    name: []const u8,
};

pub const GithubCheckPullRequest = struct {
    number: i64,
};

pub const GithubCheckRunOutput = struct {
    summary: ?[]const u8 = null,
    title: ?[]const u8 = null,
};

pub const GithubRepository = struct {
    id: u64,
    name: []const u8,
    full_name: []const u8,
    html_url: []const u8,
};

pub const KeywordTriggerMetadata = struct {
    allow_list: ?[]const []const u8 = null,
    keyword_filter: ?[]const []const u8 = null,
    regex_patterns: ?[]const []const u8 = null,
};

pub const KeywordTriggerMetadataResponse = struct {
    allow_list: []const []const u8,
    keyword_filter: []const []const u8,
    regex_patterns: []const []const u8,
};

pub const MLSpamTriggerMetadata = struct {};
pub const MLSpamTriggerMetadataResponse = struct {};
pub const TypingIndicatorResponse = struct {};

pub const MentionSpamTriggerMetadata = struct {
    mention_total_limit: ?u32 = null,
    mention_raid_protection_enabled: ?bool = null,
};

pub const MentionSpamTriggerMetadataResponse = struct {
    mention_total_limit: u32,
    mention_raid_protection_enabled: bool,
};

pub const MetadataItemTypes = enum(i32) {
    integer_less_than_equal = 1,
    integer_greater_than_equal = 2,
    integer_equal = 3,
    integer_not_equal = 4,
    datetime_less_than_equal = 5,
    datetime_greater_than_equal = 6,
    boolean_equal = 7,
    boolean_not_equal = 8,
};

pub const NameplatePalette = enum {
    crimson,
    berry,
    sky,
    teal,
    forest,
    bubble_gum,
    violet,
    cobalt,
    clover,
    lemon,
    white,
    black,

    pub fn wireName(self: NameplatePalette) []const u8 {
        return @tagName(self);
    }
};

pub const PermissionsResponse = struct {
    permissions: []const u8,

    pub fn value(self: PermissionsResponse) !permissions.Permissions {
        return permissions.Permissions.parseDecimal(self.permissions);
    }
};

pub const PurchaseType = enum(i32) {
    guild_product = 0,
};

pub const RecurrenceRuleFrequencies = enum(i32) {
    yearly = 0,
    monthly = 1,
    weekly = 2,
    daily = 3,
};

pub const RecurrenceRuleMonths = enum(i32) {
    january = 1,
    february = 2,
    march = 3,
    april = 4,
    may = 5,
    june = 6,
    july = 7,
    august = 8,
    september = 9,
    october = 10,
    november = 11,
    december = 12,
};

pub const RecurrenceRuleWeekdays = enum(i32) {
    monday = 0,
    tuesday = 1,
    wednesday = 2,
    thursday = 3,
    friday = 4,
    saturday = 5,
    sunday = 6,
};

pub const SearchIndexNotReadyResponse = struct {
    message: []const u8,
    code: i32,
    documents_indexed: i32,
    retry_after: i32,
};

pub const SnowflakeType = @import("../snowflake.zig").Snowflake;
pub const UInt32Type = u32;

pub const SortingMode = enum {
    relevance,
    timestamp,

    pub fn wireName(self: SortingMode) []const u8 {
        return @tagName(self);
    }
};

pub const SortingOrder = enum {
    asc,
    desc,

    pub fn wireName(self: SortingOrder) []const u8 {
        return @tagName(self);
    }
};

pub const UpdateDMRequestPartial = struct {
    name: ?[]const u8 = null,
};

pub const UpdateGroupDMRequestPartial = struct {
    name: ?[]const u8 = null,
    icon: ?[]const u8 = null,
};

pub const VanityURLErrorResponse = struct {
    message: []const u8,
    code: i32,
};

pub const VerificationLevels = enum(i32) {
    none = 0,
    low = 1,
    medium = 2,
    high = 3,
    very_high = 4,
};

pub const VideoQualityModes = enum(i32) {
    auto = 1,
    full = 2,
};

pub const WebhookTypes = enum(i32) {
    guild_incoming = 1,
    channel_follower = 2,
    application_incoming = 3,
};

pub const WidgetImageStyles = enum {
    shield,
    banner1,
    banner2,
    banner3,
    banner4,

    pub fn wireName(self: WidgetImageStyles) []const u8 {
        return @tagName(self);
    }
};

test "shared enums use documented numeric values" {
    try std.testing.expectEqual(@as(i32, 60), @backingInt(AfkTimeouts.one_minute));
    try std.testing.expectEqual(@as(i32, 4), @backingInt(AutomodActionType.quarantine_user));
    try std.testing.expectEqualStrings("-webhook", AuthorType.no_webhook.wireName());
}

test "shared response structures decode representative JSON" {
    const bytes =
        \\{"code":50035,"message":"Invalid Form Body"}
    ;
    var parsed = try std.json.parseFromSlice(Error, std.testing.allocator, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(i32, 50035), parsed.value.code);
    try std.testing.expectEqualStrings("Invalid Form Body", parsed.value.message);

    const gateway =
        \\{"url":"wss://gateway.discord.gg"}
    ;
    var gateway_parsed = try std.json.parseFromSlice(GatewayResponse, std.testing.allocator, gateway, .{});
    defer gateway_parsed.deinit();
    try std.testing.expectEqualStrings("wss://gateway.discord.gg", gateway_parsed.value.url);
}

test "mention spam and search-index responses decode" {
    const mention =
        \\{"mention_total_limit":5,"mention_raid_protection_enabled":true}
    ;
    var parsed_mention = try std.json.parseFromSlice(MentionSpamTriggerMetadataResponse, std.testing.allocator, mention, .{});
    defer parsed_mention.deinit();
    try std.testing.expectEqual(@as(u32, 5), parsed_mention.value.mention_total_limit);
    try std.testing.expect(parsed_mention.value.mention_raid_protection_enabled);

    const search =
        \\{"message":"Index not ready","code":110000,"documents_indexed":10,"retry_after":500}
    ;
    var parsed_search = try std.json.parseFromSlice(SearchIndexNotReadyResponse, std.testing.allocator, search, .{});
    defer parsed_search.deinit();
    try std.testing.expectEqual(@as(i32, 110000), parsed_search.value.code);
}

test "permissions response parses its decimal bitfield" {
    var parsed = try std.json.parseFromSlice(PermissionsResponse, std.testing.allocator, "{\"permissions\":\"8\"}", .{});
    defer parsed.deinit();
    const value = try parsed.value.value();
    try std.testing.expect(value.has(permissions.ADMINISTRATOR));
}

test "SnowflakeType decodes a JSON string only" {
    var parsed = try std.json.parseFromSlice(SnowflakeType, std.testing.allocator, "\"18446744073709551615\"", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(std.math.maxInt(u64), parsed.value.toU64());
}

test "keyword metadata arrays decode with ownership by the parse arena" {
    const bytes =
        \\{"keyword_filter":["one","two"],"regex_patterns":["^a"],"allow_list":[]}
    ;
    var parsed = try std.json.parseFromSlice(KeywordTriggerMetadataResponse, std.testing.allocator, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 2), parsed.value.keyword_filter.len);
    try std.testing.expectEqualStrings("two", parsed.value.keyword_filter[1]);
    try std.testing.expectEqual(@as(usize, 0), parsed.value.allow_list.len);
}

// Batch 3 shared objects. Cross-layer enums are represented as strings/raw to
// avoid import cycles; mappings are recorded in evidence.
pub const ByNWeekday = struct {
    n: i32,
    day: json.InboundEnum(RecurrenceRuleWeekdays),
};

pub const ByNWeekdayResponse = ByNWeekday;

pub const CustomClientThemeResponse = struct {
    colors: []const []const u8,
    gradient_angle: i32,
    base_mix: i32,
    base_theme: []const u8,
};

pub const CustomClientThemeShareRequest = struct {
    colors: []const []const u8,
    gradient_angle: i32,
    base_mix: i32,
    base_theme: ?[]const u8 = null,
};

pub const DefaultKeywordListTriggerMetadata = struct {
    allow_list: ?[]const []const u8 = null,
    presets: ?[]const json.InboundEnum(AutomodKeywordPresetType) = null,
};

pub const DefaultKeywordListTriggerMetadataResponse = struct {
    allow_list: []const []const u8,
    presets: []const json.InboundEnum(AutomodKeywordPresetType),
};

pub const GatewayBotResponse = struct {
    url: []const u8,
    session_start_limit: GatewayBotSessionStartLimitResponse,
    shards: i32,
};

pub const GithubUser = struct {
    id: i64,
    username: []const u8,
    avatar_url: ?[]const u8 = null,
    html_url: ?[]const u8 = null,
};

pub const GithubCheckSuite = struct {
    head_sha: []const u8,
    app: GithubCheckApp,
    conclusion: ?[]const u8 = null,
    head_branch: ?[]const u8 = null,
    pull_requests: ?[]const GithubCheckPullRequest = null,
};

pub const GithubComment = struct {
    id: i64,
    html_url: []const u8,
    user: GithubUser,
    body: []const u8,
    commit_id: ?[]const u8 = null,
};

pub const GithubCommit = struct {
    id: []const u8,
    url: []const u8,
    message: []const u8,
    author: GithubAuthor,
};

pub const GithubDiscussion = struct {
    title: []const u8,
    number: i32,
    html_url: []const u8,
    user: GithubUser,
    answer_html_url: ?[]const u8 = null,
    body: ?[]const u8 = null,
};

pub const GithubIssue = struct {
    id: i64,
    number: i32,
    html_url: []const u8,
    user: GithubUser,
    title: []const u8,
    body: ?[]const u8 = null,
    pull_request: ?std.json.Value = null,
};

pub const GithubRelease = struct {
    id: i64,
    tag_name: []const u8,
    html_url: []const u8,
    author: GithubUser,
};

pub const GithubReview = struct {
    user: GithubUser,
    html_url: []const u8,
    state: []const u8,
    body: ?[]const u8 = null,
};

pub const InnerErrors = struct {
    _errors: []const Error,
};

pub const MultipleChoiceFormFieldResponse = struct {
    field_type: []const u8,
    choices: []const []const u8,
    description: ?[]const u8 = null,
    label: ?[]const u8 = null,
    required: ?bool = null,
    response: ?i32 = null,
};

pub const ParagraphFormFieldResponse = struct {
    field_type: []const u8,
    description: ?[]const u8 = null,
    label: ?[]const u8 = null,
    placeholder: ?[]const u8 = null,
    required: ?bool = null,
    response: ?[]const u8 = null,
};

pub const RatelimitedResponse = struct {
    code: i32,
    message: []const u8,
    retry_after: f64,
    global: bool,
};

pub const TermsFormFieldResponse = struct {
    field_type: []const u8,
    values: []const []const u8,
    description: ?[]const u8 = null,
    label: ?[]const u8 = null,
    required: ?bool = null,
    response: ?bool = null,
};

pub const VanityURLResponse = struct {
    uses: i32,
    code: ?[]const u8 = null,
    @"error": ?VanityURLErrorResponse = null,
};

pub const WidgetSettingsResponse = struct {
    enabled: bool,
    channel_id: ?SnowflakeType = null,
};

// Batch 4 shared objects. Cross-layer object refs that would create import
// cycles are retained raw; evidence records their owning types.
pub const ErrorDetails = std.json.Value;

pub const GithubCheckRun = struct {
    name: []const u8,
    html_url: []const u8,
    check_suite: GithubCheckSuite,
    conclusion: ?[]const u8 = null,
    details_url: ?[]const u8 = null,
    output: ?GithubCheckRunOutput = null,
    pull_requests: ?[]const GithubCheckPullRequest = null,
};

pub const MediaGalleryItemResponse = struct {
    /// Raw map mapped to `components.UnfurledMediaResponse`.
    media: std.json.Value,
    description: []const u8,
    spoiler: bool,
};

pub const PurchaseNotificationResponse = struct {
    type: json.InboundEnum(PurchaseType),
    /// Raw map mapped to `guilds.GuildProductPurchaseResponse`.
    guild_product_purchase: ?std.json.Value = null,
};

pub const RecurrenceRule = struct {
    start: []const u8,
    frequency: json.InboundEnum(RecurrenceRuleFrequencies),
    by_month: ?[]const json.InboundEnum(RecurrenceRuleMonths) = null,
    by_month_day: ?[]const i32 = null,
    by_n_weekday: ?[]const ByNWeekday = null,
    by_weekday: ?[]const json.InboundEnum(RecurrenceRuleWeekdays) = null,
    by_year_day: ?[]const i32 = null,
    count: ?i32 = null,
    end: ?[]const u8 = null,
    interval: ?i32 = null,
};

pub const RecurrenceRuleResponse = struct {
    start: []const u8,
    frequency: json.InboundEnum(RecurrenceRuleFrequencies),
    interval: i32,
    by_weekday: []const json.InboundEnum(RecurrenceRuleWeekdays),
    by_n_weekday: []const ByNWeekdayResponse,
    by_month: []const json.InboundEnum(RecurrenceRuleMonths),
    by_month_day: []const i32,
    by_year_day: ?[]const i32 = null,
    count: ?i32 = null,
    end: ?[]const u8 = null,
};

pub const SlackWebhook = struct {
    /// Raw attachment maps mapped to `messages.WebhookSlackEmbed`.
    attachments: ?[]std.json.Value = null,
    icon_url: ?[]const u8 = null,
    text: ?[]const u8 = null,
    username: ?[]const u8 = null,
};

pub const WidgetResponse = struct {
    id: SnowflakeType,
    name: []const u8,
    instant_invite: ?[]const u8 = null,
    /// Raw maps mapped to `channels.WidgetChannel`.
    channels: []std.json.Value,
    /// Raw widget member maps; no owned member model is assigned here.
    members: []std.json.Value,
    presence_count: i32,
};

pub const ErrorResponse = struct {
    code: i32,
    message: []const u8,
    errors: ?ErrorDetails = null,
};

pub const GithubWebhook = struct {
    sender: GithubUser,
    action: ?[]const u8 = null,
    check_run: ?GithubCheckRun = null,
    check_suite: ?GithubCheckSuite = null,
    comment: ?GithubComment = null,
    commits: ?[]const GithubCommit = null,
    compare: ?[]const u8 = null,
    discussion: ?GithubDiscussion = null,
    forced: ?bool = null,
    forkee: ?std.json.Value = null,
    head_commit: ?GithubCommit = null,
    issue: ?GithubIssue = null,
    member: ?std.json.Value = null,
    pull_request: ?std.json.Value = null,
    ref: ?[]const u8 = null,
    ref_type: ?[]const u8 = null,
    release: ?GithubRelease = null,
    repository: ?std.json.Value = null,
    review: ?GithubReview = null,
};

fn RuleResponse(comptime Trigger: type) type {
    return struct {
        id: SnowflakeType,
        guild_id: SnowflakeType,
        creator_id: SnowflakeType,
        name: []const u8,
        event_type: json.InboundEnum(AutomodEventType),
        /// Raw action maps mapped to messages/channels action models.
        actions: []std.json.Value,
        trigger_type: json.InboundEnum(AutomodTriggerType),
        enabled: bool,
        exempt_roles: []SnowflakeType,
        exempt_channels: []SnowflakeType,
        trigger_metadata: Trigger,
    };
}

fn RuleUpsert(comptime Trigger: type) type {
    return struct {
        name: []const u8,
        event_type: AutomodEventType,
        trigger_type: AutomodTriggerType,
        trigger_metadata: Trigger,
        actions: ?[]std.json.Value = null,
        enabled: ?bool = null,
        exempt_channels: ?[]SnowflakeType = null,
        exempt_roles: ?[]SnowflakeType = null,
    };
}

fn RuleUpsertPartial(comptime Trigger: type) type {
    return struct {
        actions: ?[]std.json.Value = null,
        enabled: ?bool = null,
        event_type: ?AutomodEventType = null,
        exempt_channels: ?[]SnowflakeType = null,
        exempt_roles: ?[]SnowflakeType = null,
        name: ?[]const u8 = null,
        trigger_metadata: ?Trigger = null,
        trigger_type: ?AutomodTriggerType = null,
    };
}

pub const DefaultKeywordRuleResponse = RuleResponse(DefaultKeywordListTriggerMetadataResponse);
pub const KeywordRuleResponse = RuleResponse(KeywordTriggerMetadataResponse);
pub const MLSpamRuleResponse = RuleResponse(MLSpamTriggerMetadataResponse);
pub const MentionSpamRuleResponse = RuleResponse(MentionSpamTriggerMetadataResponse);

pub const DefaultKeywordListUpsertRequest = RuleUpsert(DefaultKeywordListTriggerMetadata);
pub const DefaultKeywordListUpsertRequestPartial = RuleUpsertPartial(DefaultKeywordListTriggerMetadata);
pub const KeywordUpsertRequest = RuleUpsert(KeywordTriggerMetadata);
pub const KeywordUpsertRequestPartial = RuleUpsertPartial(KeywordTriggerMetadata);
pub const MLSpamUpsertRequest = RuleUpsert(MLSpamTriggerMetadata);
pub const MLSpamUpsertRequestPartial = RuleUpsertPartial(MLSpamTriggerMetadata);
pub const MentionSpamUpsertRequest = RuleUpsert(MentionSpamTriggerMetadata);
pub const MentionSpamUpsertRequestPartial = RuleUpsertPartial(MentionSpamTriggerMetadata);

pub const TeamResponse = struct {
    id: SnowflakeType,
    icon: ?[]const u8,
    name: []const u8,
    owner_user_id: SnowflakeType,
    /// Raw maps mapped to `users.TeamMemberResponse`.
    members: []std.json.Value,
};

pub const IncomingWebhookRequestPartial = struct {
    allowed_mentions: ?std.json.Value = null,
    applied_tags: ?[]const SnowflakeType = null,
    attachments: ?[]std.json.Value = null,
    avatar_url: ?[]const u8 = null,
    components: ?[]std.json.Value = null,
    content: ?[]const u8 = null,
    embeds: ?[]std.json.Value = null,
    flags: ?u64 = null,
    poll: ?std.json.Value = null,
    thread_name: ?[]const u8 = null,
    tts: ?bool = null,
    username: ?[]const u8 = null,
};

pub const IncomingWebhookUpdateRequestPartial = struct {
    allowed_mentions: ?std.json.Value = null,
    attachments: ?[]std.json.Value = null,
    components: ?[]std.json.Value = null,
    content: ?[]const u8 = null,
    embeds: ?[]std.json.Value = null,
    flags: ?u64 = null,
    poll: ?std.json.Value = null,
};
