//! Stage instance endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const stages = diszig.rest.endpoints.stages;

test "stage paths and methods" {
    var buffer: [128]u8 = undefined;
    try std.testing.expectEqualStrings(
        "/stage-instances/7",
        try stages.stagePath(&buffer, try diszig.Snowflake.parse("7")),
    );
    try std.testing.expectEqual(std.http.Method.POST, stages.create_stage.method);
    try std.testing.expectEqual(std.http.Method.PATCH, stages.update_stage.method);
    try std.testing.expectEqual(std.http.Method.DELETE, stages.delete_stage.method);
}
