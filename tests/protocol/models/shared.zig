const std = @import("std");
const diszig = @import("diszig");
const shared = diszig.protocol.models.shared;

test "public shared models decode and expose documented constants" {
    const bytes =
        \\{"max_concurrency":16,"remaining":1000,"reset_after":5000,"total":1000}
    ;
    var parsed = try std.json.parseFromSlice(
        diszig.protocol.models.shared.GatewayBotSessionStartLimitResponse,
        std.testing.allocator,
        bytes,
        .{},
    );
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u32, 16), parsed.value.max_concurrency);
    try std.testing.expectEqual(@as(u64, 5000), parsed.value.reset_after);
}

test "public shared enums and wire strings" {
    try std.testing.expectEqual(@as(i32, 900), @backingInt(diszig.protocol.models.shared.AfkTimeouts.fifteen_minutes));
    try std.testing.expectEqualStrings("bot", diszig.protocol.models.shared.AuthorType.bot.wireName());
    try std.testing.expectEqualStrings("banner4", diszig.protocol.models.shared.WidgetImageStyles.banner4.wireName());
    try std.testing.expectEqual(@as(i32, 3), @backingInt(diszig.protocol.models.shared.RecurrenceRuleFrequencies.daily));
}

test "public shared batch two structures decode" {
    const bytes =
        \\{"message":"Index not ready","code":110000,"documents_indexed":10,"retry_after":500}
    ;
    var parsed = try std.json.parseFromSlice(
        diszig.protocol.models.shared.SearchIndexNotReadyResponse,
        std.testing.allocator,
        bytes,
        .{},
    );
    defer parsed.deinit();
    try std.testing.expectEqual(@as(i32, 110000), parsed.value.code);
}

test "shared batch 3 gateway, github, form and error models" {
    var bot = try std.json.parseFromSlice(shared.GatewayBotResponse, std.testing.allocator,
        \\{"url":"wss://gateway","shards":1,"session_start_limit":{"max_concurrency":1,"remaining":10,"reset_after":1000,"total":1000}}
    , .{ .ignore_unknown_fields = true });
    defer bot.deinit();
    try std.testing.expectEqual(@as(i32, 1), bot.value.shards);

    var issue = try std.json.parseFromSlice(shared.GithubIssue, std.testing.allocator,
        \\{"id":1,"number":2,"html_url":"https://x","user":{"id":3,"username":"u"},"title":"bug"}
    , .{ .ignore_unknown_fields = true });
    defer issue.deinit();
    try std.testing.expectEqualStrings("bug", issue.value.title);

    var form = try std.json.parseFromSlice(shared.MultipleChoiceFormFieldResponse, std.testing.allocator,
        \\{"field_type":"MULTIPLE_CHOICE","choices":["a","b"],"response":1}
    , .{ .ignore_unknown_fields = true });
    defer form.deinit();
    try std.testing.expectEqual(@as(i32, 1), form.value.response.?);

    var rate = try std.json.parseFromSlice(shared.RatelimitedResponse, std.testing.allocator,
        \\{"code":0,"message":"rate limited","retry_after":1.5,"global":true}
    , .{ .ignore_unknown_fields = true });
    defer rate.deinit();
    try std.testing.expectEqual(@as(f64, 1.5), rate.value.retry_after);

    var vanity = try std.json.parseFromSlice(shared.VanityURLResponse, std.testing.allocator,
        \\{"code":"vanity","uses":2}
    , .{ .ignore_unknown_fields = true });
    defer vanity.deinit();
    try std.testing.expectEqual(@as(i32, 2), vanity.value.uses);
}

test "shared batch 4 check run, recurrence, slack and widget models" {
    var run = try std.json.parseFromSlice(shared.GithubCheckRun, std.testing.allocator,
        \\{"name":"ci","html_url":"https://x","check_suite":{"head_sha":"abc","app":{"name":"app"}}}
    , .{ .ignore_unknown_fields = true });
    defer run.deinit();
    try std.testing.expectEqualStrings("abc", run.value.check_suite.head_sha);

    var rule = try std.json.parseFromSlice(shared.RecurrenceRuleResponse, std.testing.allocator,
        \\{"start":"2024-01-01T00:00:00Z","frequency":2,"interval":1,"by_weekday":[0],"by_n_weekday":[],"by_month":[],"by_month_day":[]}
    , .{ .ignore_unknown_fields = true });
    defer rule.deinit();
    try std.testing.expectEqual(@as(i32, 1), rule.value.interval);

    var slack = try std.json.parseFromSlice(shared.SlackWebhook, std.testing.allocator,
        \\{"text":"hi","username":"bot","attachments":[{"text":"a"}]}
    , .{ .ignore_unknown_fields = true });
    defer slack.deinit();
    try std.testing.expectEqual(@as(usize, 1), slack.value.attachments.?.len);

    var widget = try std.json.parseFromSlice(shared.WidgetResponse, std.testing.allocator,
        \\{"id":"1","name":"Guild","instant_invite":null,"channels":[],"members":[],"presence_count":3}
    , .{ .ignore_unknown_fields = true });
    defer widget.deinit();
    try std.testing.expectEqual(@as(i32, 3), widget.value.presence_count);
}

test "shared batch 5 automod rules, errors and github webhook" {
    var rule = try std.json.parseFromSlice(shared.KeywordRuleResponse, std.testing.allocator,
        \\{"id":"1","guild_id":"2","creator_id":"3","name":"rule","event_type":1,"actions":[],"trigger_type":1,"enabled":true,"exempt_roles":[],"exempt_channels":[],"trigger_metadata":{"keyword_filter":["bad"],"regex_patterns":[],"allow_list":[]}}
    , .{ .ignore_unknown_fields = true });
    defer rule.deinit();
    try std.testing.expectEqual(@as(usize, 1), rule.value.trigger_metadata.keyword_filter.len);

    const upsert = shared.KeywordUpsertRequest{
        .name = "rule",
        .event_type = .message_send,
        .trigger_type = .keyword,
        .trigger_metadata = .{ .keyword_filter = &.{"bad"} },
    };
    try std.testing.expectEqualStrings("rule", upsert.name);

    var error_response = try std.json.parseFromSlice(shared.ErrorResponse, std.testing.allocator,
        \\{"code":50035,"message":"invalid","errors":{"field":{"_errors":[{"code":1,"message":"bad"}]}}}
    , .{ .ignore_unknown_fields = true });
    defer error_response.deinit();
    try std.testing.expectEqual(@as(i32, 50035), error_response.value.code);

    var hook = try std.json.parseFromSlice(shared.GithubWebhook, std.testing.allocator,
        \\{"sender":{"id":1,"username":"u"},"action":"opened","issue":{"id":2,"number":3,"html_url":"https://x","user":{"id":1,"username":"u"},"title":"bug"}}
    , .{ .ignore_unknown_fields = true });
    defer hook.deinit();
    try std.testing.expectEqualStrings("opened", hook.value.action.?);
}

test "shared batch 6 team response" {
    var team = try std.json.parseFromSlice(shared.TeamResponse, std.testing.allocator,
        \\{"id":"1","icon":null,"name":"Team","owner_user_id":"2","members":[{"user":{"id":"2","username":"u"},"team_id":"1","membership_state":2,"role":"admin","permissions":[]}]}
    , .{ .ignore_unknown_fields = true });
    defer team.deinit();
    try std.testing.expectEqual(@as(usize, 1), team.value.members.len);
}

test "shared batch 7 incoming webhook requests" {
    var request = try std.json.parseFromSlice(shared.IncomingWebhookRequestPartial, std.testing.allocator,
        \\{"content":"hi","username":"bot","components":[]}
    , .{ .ignore_unknown_fields = true });
    defer request.deinit();
    try std.testing.expectEqualStrings("hi", request.value.content.?);
}
