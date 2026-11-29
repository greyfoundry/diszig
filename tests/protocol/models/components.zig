//! Components model batch 1 contracts.

const std = @import("std");
const diszig = @import("diszig");
const components = diszig.protocol.models.components;

test "every listed schema is exported" {
    _ = components.ButtonStyleTypes;
    _ = components.CheckboxGroupOptionForRequest;
    _ = components.MessageComponentSeparatorSpacingSize;
    _ = components.MessageComponentTypes;
    _ = components.RadioGroupOptionForRequest;
    _ = components.SnowflakeSelectDefaultValueTypes;
    _ = components.TextInputStyleTypes;
    _ = components.UnfurledMediaRequest;
    _ = components.UnfurledMediaRequestWithAttachmentReferenceRequired;
}

test "enum values match the pinned schema" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(components.ButtonStyleTypes.primary));
    try std.testing.expectEqual(@as(u8, 5), @backingInt(components.ButtonStyleTypes.link));
    try std.testing.expectEqual(@as(u8, 6), @backingInt(components.ButtonStyleTypes.premium));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(components.MessageComponentSeparatorSpacingSize.small));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(components.MessageComponentTypes.action_row));
    try std.testing.expectEqual(@as(u8, 21), @backingInt(components.MessageComponentTypes.radio_group));
    try std.testing.expectEqual(@as(u8, 23), @backingInt(components.MessageComponentTypes.checkbox));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(components.TextInputStyleTypes.short));
    try std.testing.expectEqualStrings("user", @tagName(components.SnowflakeSelectDefaultValueTypes.user));
}

test "option and media validation" {
    try (components.CheckboxGroupOptionForRequest{
        .label = "label",
        .value = "value",
        .description = "desc",
        .default = true,
    }).validate();
    try std.testing.expectError(
        error.InvalidValue,
        (components.RadioGroupOptionForRequest{ .label = "l", .value = "" }).validate(),
    );
    const long_url: [2049]u8 = @splat('h');
    try std.testing.expectError(
        error.UrlTooLong,
        (components.UnfurledMediaRequest{ .url = &long_url }).validate(),
    );
    try (components.UnfurledMediaRequestWithAttachmentReferenceRequired{ .url = "attachment://file.png" }).validate();
    try std.testing.expectError(
        error.MissingAttachmentReference,
        (components.UnfurledMediaRequestWithAttachmentReferenceRequired{ .url = "attachment://" }).validate(),
    );
}

test "unknown inbound enums are retained" {
    var button = try std.json.parseFromSlice(components.InboundButtonStyleTypes, std.testing.allocator, "99", .{});
    defer button.deinit();
    try std.testing.expectEqual(@as(?components.ButtonStyleTypes, null), button.value.known());

    var select = try std.json.parseFromSlice(components.InboundSnowflakeSelectDefaultValueTypes, std.testing.allocator, "\"future\"", .{});
    defer select.deinit();
    try std.testing.expectEqual(@as(?components.SnowflakeSelectDefaultValueTypes, null), select.value.known());
}

fn parseOption(allocator: std.mem.Allocator, payload: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const value = try std.json.parseFromSliceLeaky(components.CheckboxGroupOptionForRequest, arena.allocator(), payload, .{
        .ignore_unknown_fields = true,
    });
    try value.validate();
}

test "allocation failure while parsing option strings is leak free" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        parseOption,
        .{"{\"label\":\"label\",\"value\":\"value\",\"description\":\"desc\"}"},
    );
}

test "batches 2-7 responses parse nested media and select fields" {
    var button = try std.json.parseFromSlice(components.ButtonComponentResponse, std.testing.allocator,
        \\{"type":2,"id":1,"style":1,"label":"Go","emoji":{"name":"x","animated":false}}
    , .{ .ignore_unknown_fields = true });
    defer button.deinit();
    try std.testing.expectEqual(components.ButtonStyleTypes.primary, button.value.style.known().?);
    try std.testing.expectEqualStrings("x", button.value.emoji.?.name);

    var media = try std.json.parseFromSlice(components.UnfurledMediaResponse, std.testing.allocator,
        \\{"id":"1","url":"https://x/a.png","width":10,"content_scan_metadata":{"flags":1}}
    , .{ .ignore_unknown_fields = true });
    defer media.deinit();
    try std.testing.expectEqual(@as(i32, 10), media.value.width.?);
    try std.testing.expectEqual(@as(u64, 1), media.value.content_scan_metadata.?.flags);

    var channel = try std.json.parseFromSlice(components.ChannelSelectComponentResponse, std.testing.allocator,
        \\{"type":8,"id":1,"custom_id":"c","min_values":1,"max_values":2,"channel_types":[0,99]}
    , .{ .ignore_unknown_fields = true });
    defer channel.deinit();
    try std.testing.expectEqual(@as(usize, 2), channel.value.channel_types.?.len);
    try std.testing.expectEqual(@as(?@import("diszig").protocol.models.channels.ChannelTypes, null), channel.value.channel_types.?[1].known());
}

test "batches 2-7 required fields and modal forms are explicit" {
    try std.testing.expectError(
        error.MissingField,
        std.json.parseFromSlice(components.ButtonComponentResponse, std.testing.allocator,
            \\{"type":2,"id":1}
        , .{ .ignore_unknown_fields = true }),
    );

    var text = try std.json.parseFromSlice(components.TextInputComponentResponse, std.testing.allocator,
        \\{"type":4,"id":2,"custom_id":"name","style":1,"label":"Name","min_length":0,"max_length":100}
    , .{ .ignore_unknown_fields = true });
    defer text.deinit();
    try std.testing.expectEqual(components.TextInputStyleTypes.short, text.value.style.known().?);

    var metadata = try std.json.parseFromSlice(components.MessageComponentInteractionMetadataResponse, std.testing.allocator,
        \\{"id":"1","type":3,"interacted_message_id":"2","authorizing_integration_owners":{"0":"3"}}
    , .{ .ignore_unknown_fields = true });
    defer metadata.deinit();
    try std.testing.expectEqual(@as(u64, 2), metadata.value.interacted_message_id.toU64());

    const modal_data = components.ModalInteractionCallbackRequestData{
        .custom_id = "form",
        .title = "Form",
        .components = &.{},
    };
    try std.testing.expectEqualStrings("form", modal_data.custom_id);
}
