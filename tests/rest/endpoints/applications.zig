//! Application endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const applications = diszig.rest.endpoints.applications;

test "application paths keep @me literal and encode ids" {
    var buffer: [256]u8 = undefined;
    try std.testing.expectEqualStrings("/applications/@me", try applications.currentPath(&buffer));
    try std.testing.expectEqualStrings(
        "/applications/42/activity-instances/abc",
        try applications.activityInstancePath(&buffer, try diszig.Snowflake.parse("42"), "abc"),
    );
    try std.testing.expectEqual(std.http.Method.PATCH, applications.update_current.method);
    try std.testing.expectEqual(std.http.Method.POST, applications.create_attachment.method);
}
