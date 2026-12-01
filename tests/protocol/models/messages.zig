//! Messages model batch 1 contracts.

const std = @import("std");
const diszig = @import("diszig");
const messages = diszig.protocol.models.messages;

test "every listed schema is exported" {
    _ = messages.AllowedMentionTypes;
    _ = messages.BlockMessageActionMetadata;
    _ = messages.BlockMessageActionMetadataResponse;
    _ = messages.EmbeddedActivityLocationKind;
    _ = messages.MessageEmbedAudioResponse;
    _ = messages.MessageEmbedAuthorResponse;
    _ = messages.MessageEmbedFieldResponse;
    _ = messages.MessageEmbedFooterResponse;
    _ = messages.MessageEmbedProviderResponse;
    _ = messages.MessageLobbyMemberResponse;
    _ = messages.MessageReactionCountDetailsResponse;
    _ = messages.MessageReferenceType;
    _ = messages.MessageShareCustomUserThemeBaseTheme;
    _ = messages.MessageType;
    _ = messages.PollLayoutTypes;
    _ = messages.PollResultsEntryResponse;
    _ = messages.ReactionTypes;
    _ = messages.RichEmbedAudio;
    _ = messages.RichEmbedAuthor;
    _ = messages.RichEmbedField;
    _ = messages.RichEmbedFooter;
    _ = messages.RichEmbedImage;
    _ = messages.RichEmbedProvider;
    _ = messages.RichEmbedThumbnail;
    _ = messages.RichEmbedVideo;
    _ = messages.SearchableEmbedType;
    _ = messages.WebhookSlackEmbedField;
}

test "enum values match the pinned schema" {
    try std.testing.expectEqual(@as(u8, 0), @backingInt(messages.MessageType.default));
    try std.testing.expectEqual(@as(u8, 19), @backingInt(messages.MessageType.reply));
    try std.testing.expectEqual(@as(u8, 55), @backingInt(messages.MessageType.hd_streaming_upgraded));
    try std.testing.expectEqual(@as(u8, 0), @backingInt(messages.MessageReferenceType.default));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(messages.PollLayoutTypes.default));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(messages.ReactionTypes.burst));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(messages.MessageShareCustomUserThemeBaseTheme.light));
    try std.testing.expectEqualStrings("everyone", @tagName(messages.AllowedMentionTypes.everyone));
    try std.testing.expectEqualStrings("gc", @tagName(messages.EmbeddedActivityLocationKind.gc));
}

test "rich embed validation bounds" {
    try (messages.RichEmbedAudio{ .url = "https://x", .description = "d" }).validate();
    try (messages.RichEmbedAuthor{ .name = "n", .url = "https://x" }).validate();
    try (messages.RichEmbedFooter{ .text = "t", .icon_url = "https://x" }).validate();
    try (messages.RichEmbedProvider{ .name = "p", .url = "https://x" }).validate();
    try (messages.RichEmbedImage{ .url = "https://x", .placeholder_version = 1 }).validate();
    try (messages.RichEmbedThumbnail{ .url = "https://x" }).validate();

    const long_text: [4097]u8 = @splat('t');
    try std.testing.expectError(
        error.TextTooLong,
        (messages.RichEmbedAudio{ .description = &long_text }).validate(),
    );
    try std.testing.expectError(
        error.InvalidPlaceholderVersion,
        (messages.RichEmbedImage{ .placeholder_version = 2_147_483_648 }).validate(),
    );
}

test "embed responses parse" {
    var field = try std.json.parseFromSlice(messages.MessageEmbedFieldResponse, std.testing.allocator,
        \\{"name":"n","value":"v","inline":true}
    , .{ .ignore_unknown_fields = true });
    defer field.deinit();
    try std.testing.expect(field.value.@"inline");

    var author = try std.json.parseFromSlice(messages.MessageEmbedAuthorResponse, std.testing.allocator,
        \\{"name":"author","url":"https://x"}
    , .{ .ignore_unknown_fields = true });
    defer author.deinit();
    try std.testing.expectEqualStrings("author", author.value.name);

    var counts = try std.json.parseFromSlice(messages.MessageReactionCountDetailsResponse, std.testing.allocator,
        \\{"burst":1,"normal":2}
    , .{ .ignore_unknown_fields = true });
    defer counts.deinit();
    try std.testing.expectEqual(@as(i32, 1), counts.value.burst);
}

test "video embed, searchable type and slack field validate" {
    try (messages.RichEmbedVideo{
        .url = "https://x/v.mp4",
        .placeholder = "p",
        .placeholder_version = 2_147_483_647,
        .description = "d",
    }).validate();
    const long_placeholder: [65]u8 = @splat('p');
    try std.testing.expectError(
        error.PlaceholderTooLong,
        (messages.RichEmbedVideo{ .placeholder = &long_placeholder }).validate(),
    );

    try std.testing.expectEqual(messages.SearchableEmbedType.article, messages.SearchableEmbedType.parseWire("article").?);
    try std.testing.expectEqual(@as(?messages.SearchableEmbedType, null), messages.SearchableEmbedType.parseWire("Article"));

    try (messages.WebhookSlackEmbedField{ .name = "n", .value = "v", .@"inline" = false }).validate();
    try std.testing.expectEqual(@as(usize, 152_133), messages.WebhookSlackEmbedField.max_text_len);
}

test "unknown inbound message enum is retained" {
    var parsed = try std.json.parseFromSlice(messages.InboundMessageType, std.testing.allocator, "250", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?messages.MessageType, null), parsed.value.known());
    try std.testing.expectEqual(@as(i64, 250), parsed.value.raw.integer);
}

fn parseAuthor(allocator: std.mem.Allocator, payload: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    _ = try std.json.parseFromSliceLeaky(messages.MessageEmbedAuthorResponse, arena.allocator(), payload, .{
        .ignore_unknown_fields = true,
    });
}

test "allocation failure while parsing embed author strings is leak free" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        parseAuthor,
        .{"{\"name\":\"author\",\"url\":\"https://x\",\"icon_url\":\"https://i\"}"},
    );
}

test "messages batch 3 reference, sticker and poll models" {
    var reference = try std.json.parseFromSlice(messages.MessageReferenceResponse, std.testing.allocator,
        \\{"type":0,"channel_id":"1","guild_id":null,"message_id":"2"}
    , .{ .ignore_unknown_fields = true });
    defer reference.deinit();
    try std.testing.expectEqual(messages.MessageReferenceType.default, reference.value.type.known().?);

    var sticker = try std.json.parseFromSlice(messages.MessageStickerItemResponse, std.testing.allocator,
        \\{"id":"1","name":"wave","format_type":1}
    , .{ .ignore_unknown_fields = true });
    defer sticker.deinit();
    try std.testing.expectEqualStrings("wave", sticker.value.name);

    var poll = try std.json.parseFromSlice(messages.PollResultsResponse, std.testing.allocator,
        \\{"answer_counts":[{"id":1,"count":2,"me_voted":true}],"is_finalized":false}
    , .{ .ignore_unknown_fields = true });
    defer poll.deinit();
    try std.testing.expectEqual(@as(usize, 1), poll.value.answer_counts.len);
}

test "messages batch 3 rich embed and slack embed parse" {
    var embed = try std.json.parseFromSlice(messages.RichEmbed, std.testing.allocator,
        \\{"title":"T","description":"D","color":1,"fields":[{"name":"n","value":"v","inline":true}]}
    , .{ .ignore_unknown_fields = true });
    defer embed.deinit();
    try std.testing.expectEqualStrings("T", embed.value.title.?);
    try std.testing.expectEqual(@as(usize, 1), embed.value.fields.?.len);

    var slack = try std.json.parseFromSlice(messages.WebhookSlackEmbed, std.testing.allocator,
        \\{"text":"hi","fields":[{"title":"t","value":"v","short":true}]}
    , .{ .ignore_unknown_fields = true });
    defer slack.deinit();
    try std.testing.expectEqualStrings("hi", slack.value.text.?);

    const attachment = messages.MessageAttachmentRequest{ .id = try diszig.Snowflake.parse("1"), .filename = "a.txt" };
    try std.testing.expectEqualStrings("a.txt", attachment.filename.?);
}

test "messages batch 4 reaction, poll media and activity models" {
    var reaction = try std.json.parseFromSlice(messages.MessageReactionResponse, std.testing.allocator,
        \\{"emoji":{"id":null,"name":"x"},"count":2,"count_details":{"burst":0,"normal":2},"burst_colors":[],"me_burst":false,"me":true}
    , .{ .ignore_unknown_fields = true });
    defer reaction.deinit();
    try std.testing.expectEqual(@as(i32, 2), reaction.value.count);

    var media = try std.json.parseFromSlice(messages.PollMediaResponse, std.testing.allocator,
        \\{"emoji":{"id":null,"name":"x"},"text":"choice"}
    , .{ .ignore_unknown_fields = true });
    defer media.deinit();
    try std.testing.expectEqualStrings("choice", media.value.text.?);

    const activity = messages.EmbeddedActivityInstance{
        .application_id = try diszig.Snowflake.parse("1"),
        .instance_id = try diszig.Snowflake.parse("2"),
        .launch_id = try diszig.Snowflake.parse("3"),
        .location = .{ .string = "lobby" },
        .users = &.{},
    };
    try std.testing.expectEqual(@as(u64, 2), activity.instance_id.toU64());
}

test "messages batch 5 poll answers" {
    const create = messages.PollAnswerCreateRequest{
        .poll_media = .{ .text = "yes" },
    };
    try std.testing.expectEqualStrings("yes", create.poll_media.text.?);

    var answer = try std.json.parseFromSlice(messages.PollAnswerResponse, std.testing.allocator,
        \\{"answer_id":1,"poll_media":{"text":"yes"}}
    , .{ .ignore_unknown_fields = true });
    defer answer.deinit();
    try std.testing.expectEqual(@as(i32, 1), answer.value.answer_id);
}

test "messages batch 6 lobby and poll models" {
    const poll = messages.PollCreateRequest{
        .question = .{ .text = "Q" },
        .answers = &.{.{ .poll_media = .{ .text = "A" } }},
        .duration = 24,
    };
    try std.testing.expectEqual(@as(usize, 1), poll.answers.len);

    var response = try std.json.parseFromSlice(messages.PollResponse, std.testing.allocator,
        \\{"question":{"text":"Q"},"answers":[],"expiry":"2024-01-01T00:00:00Z","allow_multiselect":false,"layout_type":1,"results":{"answer_counts":[],"is_finalized":false}}
    , .{ .ignore_unknown_fields = true });
    defer response.deinit();
    try std.testing.expectEqual(false, response.value.allow_multiselect);
}

test "messages batch 7 attachment response" {
    var attachment = try std.json.parseFromSlice(messages.AttachmentResponse, std.testing.allocator,
        \\{"id":"1","filename":"a.txt","size":3,"url":"https://x/a","proxy_url":"https://p/a"}
    , .{ .ignore_unknown_fields = true });
    defer attachment.deinit();
    try std.testing.expectEqualStrings("a.txt", attachment.value.filename);
}

test "messages batch 8 create/edit and embed responses" {
    var create = try std.json.parseFromSlice(messages.MessageCreateRequest, std.testing.allocator,
        \\{"content":"hi","tts":false,"components":[]}
    , .{ .ignore_unknown_fields = true });
    defer create.deinit();
    try std.testing.expectEqualStrings("hi", create.value.content.?);

    var embed = try std.json.parseFromSlice(messages.MessageEmbedResponse, std.testing.allocator,
        \\{"type":"rich","title":"T","fields":[]}
    , .{ .ignore_unknown_fields = true });
    defer embed.deinit();
    try std.testing.expectEqualStrings("T", embed.value.title.?);
}

test "messages batch 9 minimal content message" {
    var message = try std.json.parseFromSlice(messages.MinimalContentMessageResponse, std.testing.allocator,
        \\{"type":0,"content":"hi","mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"timestamp":"2024-01-01T00:00:00Z","edited_timestamp":null,"flags":0,"components":[],"sticker_items":null}
    , .{ .ignore_unknown_fields = true });
    defer message.deinit();
    try std.testing.expectEqualStrings("hi", message.value.content);
}

test "messages batch 10 message snapshot" {
    var snapshot = try std.json.parseFromSlice(messages.MessageSnapshotResponse, std.testing.allocator,
        \\{"message":{"type":0,"content":"forwarded","mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"timestamp":"2024-01-01T00:00:00Z","edited_timestamp":null,"flags":0,"components":[]}}
    , .{ .ignore_unknown_fields = true });
    defer snapshot.deinit();
    try std.testing.expectEqualStrings("forwarded", snapshot.value.message.content);
}

test "messages batch 11 basic message response" {
    var message = try std.json.parseFromSlice(messages.BasicMessageResponse, std.testing.allocator,
        \\{"id":"1","channel_id":"2","author":{"id":"3","username":"u","avatar":null,"discriminator":"0","public_flags":0,"flags":0,"global_name":null,"primary_guild":null},"content":"hi","timestamp":"2024-01-01T00:00:00Z","edited_timestamp":null,"flags":0,"components":[],"mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"pinned":false,"mention_everyone":false,"tts":false,"type":0}
    , .{ .ignore_unknown_fields = true });
    defer message.deinit();
    try std.testing.expectEqualStrings("hi", message.value.content);
}

test "messages batch 12 message and search responses" {
    var message = try std.json.parseFromSlice(messages.MessageResponse, std.testing.allocator,
        \\{"id":"1","channel_id":"2","author":{"id":"3","username":"u","avatar":null,"discriminator":"0","public_flags":0,"flags":0,"global_name":null,"primary_guild":null},"content":"hi","timestamp":"2024-01-01T00:00:00Z","edited_timestamp":null,"flags":0,"components":[],"mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"pinned":false,"mention_everyone":false,"tts":false,"type":0,"reactions":[]}
    , .{ .ignore_unknown_fields = true });
    defer message.deinit();
    try std.testing.expectEqual(@as(usize, 0), message.value.reactions.?.len);

    var search = try std.json.parseFromSlice(messages.SearchMessageResponse, std.testing.allocator,
        \\{"id":"1","channel_id":"2","author":{"id":"3","username":"u","avatar":null,"discriminator":"0","public_flags":0,"flags":0,"global_name":null,"primary_guild":null},"content":"hi","timestamp":"2024-01-01T00:00:00Z","edited_timestamp":null,"flags":0,"components":[],"mentions":[],"mention_roles":[],"attachments":[],"embeds":[],"pinned":false,"mention_everyone":false,"tts":false,"type":0,"hit":true}
    , .{ .ignore_unknown_fields = true });
    defer search.deinit();
    try std.testing.expectEqual(true, search.value.hit);
}

test "messages batch 13/14 pinned messages" {
    var pinned = try std.json.parseFromSlice(messages.PinnedMessagesResponse, std.testing.allocator,
        \\{"items":[],"has_more":false}
    , .{ .ignore_unknown_fields = true });
    defer pinned.deinit();
    try std.testing.expectEqual(@as(usize, 0), pinned.value.items.len);
}
