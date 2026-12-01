//! Application identity endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const identities = diszig.rest.endpoints.identities;
const Snowflake = diszig.Snowflake;

test "identity paths encode provider ids as single segments" {
    const app = try Snowflake.parse("1");
    const user = try Snowflake.parse("2");
    var buffer: [512]u8 = undefined;

    const path = try identities.getIdentityPath(&buffer, app, "steam", "a/b c");
    try std.testing.expectEqualStrings("/applications/1/application-identities/steam/a%2Fb%20c", path);

    const profile = try identities.getProfilePath(&buffer, app, user, "provider/id");
    try std.testing.expectEqualStrings("/applications/1/users/2/identities/provider%2Fid/profile", profile);
}

test "identity routes use documented methods and application scope" {
    try std.testing.expectEqual(std.http.Method.GET, identities.get_identity.method);
    try std.testing.expectEqual(std.http.Method.PATCH, identities.update_profile.method);
    try std.testing.expectEqual(std.http.Method.POST, identities.delete_identity.method);
    try std.testing.expectEqual(diszig.rest.routes.Major.application, identities.get_profile.major);
    try std.testing.expectEqualStrings("/users/{}/application-identities/{}/{}/{}/delete", identities.delete_identity.template);
}
