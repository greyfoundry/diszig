//! OAuth2 endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const oauth = diszig.rest.endpoints.oauth;

test "oauth routes keep @me literal and bearer scopes" {
    try std.testing.expectEqualStrings("/oauth2/@me", oauth.get_current.template);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.bearer, oauth.get_current.auth);
    try std.testing.expectEqual(std.http.Method.GET, oauth.get_userinfo.method);
    _ = oauth.get_keys;
}
