//! Invite endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const invites = diszig.rest.endpoints.invites;

test "invite paths encode opaque codes" {
    const channel = try diszig.Snowflake.parse("1");
    const guild = try diszig.Snowflake.parse("2");
    const user = try diszig.Snowflake.parse("3");
    const event = try diszig.Snowflake.parse("4");
    const message = try diszig.Snowflake.parse("6");
    var buffer: [320]u8 = undefined;

    try std.testing.expectEqualStrings("/invites/abc", try invites.invitePath(&buffer, "abc"));
    try std.testing.expectEqualStrings("/invites/a%20b", try invites.invitePath(&buffer, "a b"));
    try std.testing.expectEqualStrings(
        "/invites/abc?with_counts=true&guild_scheduled_event_id=4&target_channel_id=1&target_message_id=6",
        try invites.inviteResolvePath(&buffer, "abc", .{
            .with_counts = true,
            .guild_scheduled_event_id = event,
            .target_channel_id = channel,
            .target_message_id = message,
        }),
    );
    try std.testing.expectEqualStrings(
        "/invites/abc/target-users/3",
        try invites.targetUserPath(&buffer, "abc", user),
    );
    try std.testing.expectEqualStrings("/channels/1/invites", try invites.channelInvitesPath(&buffer, channel));
    try std.testing.expectEqualStrings("/guilds/2/invites", try invites.guildInvitesPath(&buffer, guild));
}

test "invite routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.POST, invites.create_invite.method);
    try std.testing.expectEqual(std.http.Method.GET, invites.get_target_users_job.method);
    try std.testing.expectEqual(std.http.Method.DELETE, invites.delete_target_user.method);
}

test "target-user bulk paths" {
    const user = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/invites/abc/target-users/bulk-add",
        try invites.inviteNestedPath(&buffer, "abc", "target-users", "bulk-add"),
    );
    try std.testing.expectEqualStrings(
        "/invites/abc/target-users/bulk-delete",
        try invites.inviteNestedPath(&buffer, "abc", "target-users", "bulk-delete"),
    );
    try std.testing.expectEqualStrings(
        "/invites/abc/target-users/3",
        try invites.targetUserPath(&buffer, "abc", user),
    );
    try std.testing.expectEqual(std.http.Method.PUT, invites.put_target_users.method);
    try std.testing.expectEqual(std.http.Method.PUT, invites.put_target_user.method);
}
