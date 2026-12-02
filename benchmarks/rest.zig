//! REST request-target microbenchmark. Builds encoded paths and queries without
//! opening a socket. Prints one machine-readable result line.

const std = @import("std");
const diszig = @import("diszig");

const operations = 1_000_000;

pub fn main() !void {
    const channel = try diszig.Snowflake.parse("123456789012345678");
    const message = try diszig.Snowflake.parse("987654321098765432");
    var buffer: [512]u8 = undefined;
    var checksum: u64 = 0;

    var index: usize = 0;
    while (index < operations) : (index += 1) {
        const path = try diszig.rest.endpoints.messages.messagePath(&buffer, channel, message);
        var writer = std.Io.Writer.fixed(&buffer);
        var query = diszig.rest.request.QueryBuilder{ .writer = &writer };
        try query.add("limit", "50");
        checksum +%= path.len + writer.buffered().len;
    }

    std.debug.print("ops={d} checksum={d}\n", .{ operations, checksum });
}
