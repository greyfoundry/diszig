//! Template endpoint contracts.

const std = @import("std");
const diszig = @import("diszig");
const templates = diszig.rest.endpoints.templates;

test "template paths keep codes opaque" {
    const guild = try diszig.Snowflake.parse("1");
    var buffer: [256]u8 = undefined;

    try std.testing.expectEqualStrings("/guilds/1/templates", try templates.guildTemplatesPath(&buffer, guild));
    try std.testing.expectEqualStrings(
        "/guilds/1/templates/abc",
        try templates.templatePath(&buffer, guild, "abc"),
    );
    try std.testing.expectEqualStrings(
        "/guilds/templates/a%20b",
        try templates.publicTemplatePath(&buffer, "a b"),
    );
}

test "template routes use documented methods and public auth" {
    try std.testing.expectEqual(std.http.Method.POST, templates.create_template.method);
    try std.testing.expectEqual(std.http.Method.PUT, templates.sync_template.method);
    try std.testing.expectEqual(diszig.rest.routes.AuthDomain.none, templates.get_public_template.auth);
}
