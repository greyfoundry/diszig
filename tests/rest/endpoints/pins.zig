//! Message pin endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const pins = diszig.rest.endpoints.pins;

test "current and legacy pin paths" {
    const channel = try diszig.Snowflake.parse("1");
    const message = try diszig.Snowflake.parse("2");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/channels/1/messages/pins",
        try pins.listPath(&buffer, channel, false),
    );
    try std.testing.expectEqualStrings(
        "/channels/1/messages/pins/2",
        try pins.pinPath(&buffer, channel, message, false),
    );
    try std.testing.expectEqualStrings("/channels/1/pins", try pins.listPath(&buffer, channel, true));
    try std.testing.expectEqualStrings("/channels/1/pins/2", try pins.pinPath(&buffer, channel, message, true));
    try std.testing.expectEqualStrings(
        "/channels/1/messages/pins?before=2026-01-01T00%3A00%3A00Z&limit=50",
        try pins.pinsPath(&buffer, channel, .{ .before = "2026-01-01T00:00:00Z", .limit = 50 }),
    );
}

test "pin routes use documented methods" {
    try std.testing.expectEqual(std.http.Method.PUT, pins.put_message_pin.method);
    try std.testing.expectEqual(std.http.Method.DELETE, pins.delete_legacy_pin.method);
    try std.testing.expectEqual(std.http.Method.GET, pins.get_message_pins.method);
}
