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
