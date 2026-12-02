//! Gateway discovery endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const discovery = diszig.rest.endpoints.discovery;

test "gateway discovery paths and auth" {
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("/gateway", try discovery.gatewayPath(&buffer));
    try std.testing.expectEqualStrings("/gateway/bot", try discovery.gatewayBotPath(&buffer));
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.none, discovery.get_gateway.auth);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.bot, discovery.get_gateway_bot.auth);
}
