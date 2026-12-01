//! Channels model batch 1 contracts.

const std = @import("std");
const diszig = @import("diszig");
const channels = diszig.protocol.models.channels;

test "every listed schema is exported" {
    _ = channels.ChannelPermissionOverwrites;
    _ = channels.ChannelTypes;
    _ = channels.ForumLayout;
    _ = channels.ThreadAutoArchiveDuration;
    _ = channels.ThreadSearchTagSetting;
    _ = channels.ThreadSortOrder;
    _ = channels.ThreadSortingMode;
}

test "enum values match the pinned schema" {
    try std.testing.expectEqual(@as(u8, 0), @backingInt(channels.ChannelPermissionOverwrites.role));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(channels.ChannelPermissionOverwrites.member));
    try std.testing.expectEqual(@as(u8, 0), @backingInt(channels.ChannelTypes.guild_text));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(channels.ChannelTypes.dm));
    try std.testing.expectEqual(@as(u8, 3), @backingInt(channels.ChannelTypes.group_dm));
    try std.testing.expectEqual(@as(u8, 10), @backingInt(channels.ChannelTypes.announcement_thread));
    try std.testing.expectEqual(@as(u8, 12), @backingInt(channels.ChannelTypes.private_thread));
    try std.testing.expectEqual(@as(u8, 15), @backingInt(channels.ChannelTypes.guild_forum));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(channels.ForumLayout.grid));
    try std.testing.expectEqual(@as(u16, 60), @backingInt(channels.ThreadAutoArchiveDuration.one_hour));
    try std.testing.expectEqual(@as(u16, 10080), @backingInt(channels.ThreadAutoArchiveDuration.seven_day));
    try std.testing.expectEqual(@as(u8, 0), @backingInt(channels.ThreadSortOrder.latest_activity));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(channels.ThreadSortOrder.creation_date));
    try std.testing.expectEqualStrings("match_all", @tagName(channels.ThreadSearchTagSetting.match_all));
    try std.testing.expectEqualStrings("creation_time", @tagName(channels.ThreadSortingMode.creation_time));
}

test "unknown inbound channel enums are retained" {
    var integer = try std.json.parseFromSlice(channels.InboundChannelTypes, std.testing.allocator, "99", .{});
    defer integer.deinit();
    try std.testing.expectEqual(@as(?channels.ChannelTypes, null), integer.value.known());
    try std.testing.expectEqual(@as(i64, 99), integer.value.raw.integer);

    var string = try std.json.parseFromSlice(channels.InboundThreadSearchTagSetting, std.testing.allocator, "\"future\"", .{});
    defer string.deinit();
    try std.testing.expectEqual(@as(?channels.ThreadSearchTagSetting, null), string.value.known());
    try std.testing.expectEqualStrings("future", string.value.raw);
}

test "channel batch 2 responses parse required, nullable and unknown fields" {
    var overwrite = try std.json.parseFromSlice(
        channels.ChannelPermissionOverwriteResponse,
        std.testing.allocator,
        "{\"id\":\"1\",\"type\":0,\"allow\":\"1024\",\"deny\":\"0\"}",
        .{ .ignore_unknown_fields = true },
    );
    defer overwrite.deinit();
    try std.testing.expectEqual(@as(u64, 1024), overwrite.value.allow.bits);
    try std.testing.expectEqual(channels.ChannelPermissionOverwrites.role, overwrite.value.type.known().?);

    var tag = try std.json.parseFromSlice(
        channels.ForumTagResponse,
        std.testing.allocator,
        "{\"id\":\"2\",\"name\":\"bug\",\"moderated\":false,\"emoji_id\":null,\"emoji_name\":null}",
        .{ .ignore_unknown_fields = true },
    );
    defer tag.deinit();
    try std.testing.expect(tag.value.emoji_id == null);
    try std.testing.expect(tag.value.emoji_name == null);

    var metadata = try std.json.parseFromSlice(
        channels.ThreadMetadataResponse,
        std.testing.allocator,
        "{\"archived\":true,\"archive_timestamp\":\"2024-01-01T00:00:00Z\",\"auto_archive_duration\":1440,\"locked\":false}",
        .{ .ignore_unknown_fields = true },
    );
    defer metadata.deinit();
    try std.testing.expectEqual(channels.ThreadAutoArchiveDuration.one_day, metadata.value.auto_archive_duration.known().?);
    try std.testing.expect(metadata.value.create_timestamp == null);

    var mention = try std.json.parseFromSlice(
        channels.MessageMentionChannelResponse,
        std.testing.allocator,
        "{\"id\":\"1\",\"name\":\"general\",\"type\":99,\"guild_id\":\"2\"}",
        .{ .ignore_unknown_fields = true },
    );
    defer mention.deinit();
    try std.testing.expectEqual(@as(?channels.ChannelTypes, null), mention.value.type.known());
}

test "required response fields are rejected when missing" {
    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(
            channels.ChannelFollowerResponse,
            std.testing.allocator,
            "{\"channel_id\":\"1\"}",
            .{ .ignore_unknown_fields = true },
        ),
    );
    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(
            channels.WidgetChannel,
            std.testing.allocator,
            "{\"id\":\"1\",\"name\":\"widget\"}",
            .{ .ignore_unknown_fields = true },
        ),
    );
}

test "partial update requests keep omitted fields separate" {
    var update = try std.json.parseFromSlice(
        channels.UpdateThreadRequestPartial,
        std.testing.allocator,
        "{\"archived\":true,\"name\":\"renamed\"}",
        .{ .ignore_unknown_fields = true },
    );
    defer update.deinit();
    try std.testing.expectEqual(true, update.value.archived.?);
    try std.testing.expect(update.value.locked == null);
    try std.testing.expect(update.value.rtc_region == null);

    const request = channels.CreateTextThreadWithoutMessageRequest{ .name = "thread" };
    try std.testing.expectEqualStrings("thread", request.name);
}

test "channels batch 3 invite, resource and flag action models" {
    var invite = try std.json.parseFromSlice(channels.InviteChannelResponse, std.testing.allocator,
        \\{"id":"1","type":0,"name":"general","recipients":[]}
    , .{ .ignore_unknown_fields = true });
    defer invite.deinit();
    try std.testing.expectEqual(channels.ChannelTypes.guild_text, invite.value.type.known().?);

    var resource = try std.json.parseFromSlice(channels.ResourceChannelResponse, std.testing.allocator,
        \\{"channel_id":"1","title":"Rules","description":"Read me"}
    , .{ .ignore_unknown_fields = true });
    defer resource.deinit();
    try std.testing.expectEqualStrings("Rules", resource.value.title);

    const action = channels.FlagToChannelAction{
        .type = .flag_to_channel,
        .metadata = .{ .channel_id = try diszig.Snowflake.parse("9") },
    };
    try std.testing.expectEqual(@as(u64, 9), action.metadata.channel_id.toU64());
}

test "channels batch 4 private and follower webhook models" {
    var private = try std.json.parseFromSlice(channels.PrivateChannelResponse, std.testing.allocator,
        \\{"id":"1","type":1,"flags":0,"recipients":[]}
    , .{ .ignore_unknown_fields = true });
    defer private.deinit();
    try std.testing.expectEqual(channels.ChannelTypes.dm, private.value.type.known().?);

    var group = try std.json.parseFromSlice(channels.PrivateGroupChannelResponse, std.testing.allocator,
        \\{"id":"1","type":3,"flags":0,"recipients":[],"name":"Group","icon":null,"owner_id":"2"}
    , .{ .ignore_unknown_fields = true });
    defer group.deinit();
    try std.testing.expectEqualStrings("Group", group.value.name.?);
}

test "channels batch 5 thread member" {
    var member = try std.json.parseFromSlice(channels.ThreadMemberResponse, std.testing.allocator,
        \\{"id":"1","user_id":"2","join_timestamp":"2024-01-01T00:00:00Z","flags":0}
    , .{ .ignore_unknown_fields = true });
    defer member.deinit();
    try std.testing.expectEqual(@as(u64, 2), member.value.user_id.toU64());
}

test "channels batch 6 created thread response" {
    var thread = try std.json.parseFromSlice(channels.ThreadResponse, std.testing.allocator,
        \\{"id":"1","type":11,"flags":0,"guild_id":"2","name":"thread","owner_id":"3","thread_metadata":{"archived":false,"auto_archive_duration":1440,"archive_timestamp":"2024-01-01T00:00:00Z","locked":false},"message_count":0,"member_count":1,"total_message_sent":0}
    , .{ .ignore_unknown_fields = true });
    defer thread.deinit();
    try std.testing.expectEqualStrings("thread", thread.value.name);
}

test "channels batch 7 forum thread request" {
    const request = channels.CreateForumThreadRequest{
        .name = "topic",
        .message = .{ .content = "first" },
        .auto_archive_duration = .one_day,
    };
    try std.testing.expectEqualStrings("topic", request.name);
}

test "channels batch 8 threads responses" {
    var threads = try std.json.parseFromSlice(channels.ThreadsResponse, std.testing.allocator,
        \\{"threads":[],"members":[],"has_more":false}
    , .{ .ignore_unknown_fields = true });
    defer threads.deinit();
    try std.testing.expectEqual(false, threads.value.has_more);
}
