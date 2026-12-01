//! Application SKU endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const skus = diszig.rest.endpoints.skus;

test "sku path and route" {
    var buffer: [128]u8 = undefined;
    const path = try skus.listSkusPath(&buffer, try diszig.Snowflake.parse("42"));
    try std.testing.expectEqualStrings("/applications/42/skus", path);
    try std.testing.expectEqual(std.http.Method.GET, skus.list_skus.method);
    try std.testing.expectEqual(diszig.rest.routes.Major.application, skus.list_skus.major);
}
