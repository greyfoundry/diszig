//! Partner SDK endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const partner = diszig.rest.endpoints.partner;

test "partner paths and moderation metadata" {
    const user_1 = try diszig.Snowflake.parse("1");
    const user_2 = try diszig.Snowflake.parse("2");
    const message = try diszig.Snowflake.parse("3");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings(
        "/partner-sdk/dms/1/2/messages/3/moderation-metadata",
        try partner.moderationMetadataPath(&buffer, user_1, user_2, message),
    );
    try std.testing.expectEqual(std.http.Method.POST, partner.partner_token.method);
    try std.testing.expectEqual(std.http.Method.POST, partner.bot_unmerge_provisional.method);
    try std.testing.expectEqual(std.http.Method.PUT, partner.update_moderation_metadata.method);
}
