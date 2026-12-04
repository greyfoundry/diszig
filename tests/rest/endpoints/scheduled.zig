//! Scheduled-event endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const scheduled = diszig.rest.endpoints.scheduled;

test "scheduled event, exception and user paths" {
    const guild = try diszig.Snowflake.parse("1");
    const event = try diszig.Snowflake.parse("2");
    const exception = try diszig.Snowflake.parse("3");
    var buffer: [320]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events?with_user_count=true",
        try scheduled.eventsPath(&buffer, guild, .{ .with_user_count = true }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2?with_user_count=false",
        try scheduled.eventQueryPath(&buffer, guild, event, .{ .with_user_count = false }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/exceptions/3",
        try scheduled.exceptionPath(&buffer, guild, event, exception),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/users?limit=5&with_member=true&after=3",
        try scheduled.usersPath(&buffer, guild, event, .{ .limit = 5, .with_member = true, .after = exception }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/users/counts",
        try scheduled.countsPath(&buffer, guild, event, .{}),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/users/counts?guild_scheduled_event_exception_ids=2%2C3",
        try scheduled.countsPath(&buffer, guild, event, .{ .guild_scheduled_event_exception_ids = "2,3" }),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/3/users",
        try scheduled.exceptionUsersPath(&buffer, guild, event, exception, .{}),
    );
    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/3/users?limit=5&with_member=true",
        try scheduled.exceptionUsersPath(&buffer, guild, event, exception, .{ .limit = 5, .with_member = true }),
    );
}

test "scheduled event routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.PATCH, scheduled.patch_event.method);
    try std.testing.expectEqual(std.http.Method.DELETE, scheduled.delete_event.method);
    try std.testing.expectEqual(std.http.Method.DELETE, scheduled.delete_exception.method);
}

test "scheduled event creation and exception mutations" {
    const guild = try diszig.Snowflake.parse("1");
    const event = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/guilds/1/scheduled-events/2/exceptions",
        try scheduled.exceptionsPath(&buffer, guild, event),
    );
    try std.testing.expectEqual(std.http.Method.POST, scheduled.create_event.method);
    try std.testing.expectEqual(std.http.Method.POST, scheduled.create_exception.method);
    try std.testing.expectEqual(std.http.Method.PATCH, scheduled.patch_exception.method);
}
