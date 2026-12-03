//! Guild audit-log endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const audit = diszig.rest.endpoints.audit;

test "audit path includes documented query" {
    var buffer: [256]u8 = undefined;
    const path = try audit.auditLogPath(&buffer, try diszig.Snowflake.parse("1"), .{
        .user_id = try diszig.Snowflake.parse("2"),
        .target_id = try diszig.Snowflake.parse("3"),
        .action_type = 10,
        .limit = 50,
    });
    try std.testing.expectEqualStrings(
        "/guilds/1/audit-logs?user_id=2&target_id=3&action_type=10&limit=50",
        path,
    );
    try std.testing.expectEqual(std.http.Method.GET, audit.get_audit_log.method);
    try std.testing.expectEqual(diszig.rest.routes.Major.guild, audit.get_audit_log.major);
}
