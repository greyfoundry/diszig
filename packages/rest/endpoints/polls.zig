//! Poll answer-detail and expiry endpoints.

const std = @import("std");
const client_mod = @import("../client.zig");
const request = @import("../request.zig");
const routes = @import("../routes.zig");
const protocol = @import("protocol");

const Snowflake = protocol.Snowflake;

pub const get_answer = routes.Route{
    .method = .GET,
    .template = "/channels/{}/polls/{}/answers/{}",
    .major = .channel,
};
pub const expire_poll = routes.Route{
    .method = .POST,
    .template = "/channels/{}/polls/{}/expire",
    .major = .channel,
};

pub const AnswerQuery = struct {
    after: ?Snowflake = null,
    limit: ?u16 = null,
};

fn appendId(path: *request.PathBuilder, buffer: []u8, value: Snowflake) !void {
    try path.segment(std.fmt.bufPrint(buffer, "{d}", .{value.toU64()}) catch return error.PathTooLong);
}

pub fn answerPath(
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    answer_id: i32,
    query: AnswerQuery,
) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("polls");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("answers");
    try path.segment(std.fmt.bufPrint(&id_buffer, "{d}", .{answer_id}) catch return error.PathTooLong);
    var query_builder = request.QueryBuilder{ .writer = &writer };
    if (query.after) |after| {
        try query_builder.add("after", std.fmt.bufPrint(&id_buffer, "{d}", .{after.toU64()}) catch return error.PathTooLong);
    }
    if (query.limit) |limit| {
        try query_builder.add("limit", std.fmt.bufPrint(&id_buffer, "{d}", .{limit}) catch return error.PathTooLong);
    }
    return path.done();
}

pub fn expirePath(buffer: []u8, channel_id: Snowflake, message_id: Snowflake) ![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    var path = request.PathBuilder{ .writer = &writer };
    var id_buffer: [20]u8 = undefined;
    try path.segment("channels");
    try appendId(&path, &id_buffer, channel_id);
    try path.segment("polls");
    try appendId(&path, &id_buffer, message_id);
    try path.segment("expire");
    return path.done();
}

pub fn getAnswer(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
    answer_id: i32,
    query: AnswerQuery,
) !client_mod.Response {
    return client.sendRetry(.GET, try answerPath(buffer, channel_id, message_id, answer_id, query), .{}, .safe, .{});
}

pub fn expirePoll(
    client: *client_mod.Client,
    buffer: []u8,
    channel_id: Snowflake,
    message_id: Snowflake,
) !client_mod.Response {
    return client.sendRetry(.POST, try expirePath(buffer, channel_id, message_id), .{}, .idempotent, .{});
}
