//! Worker fixture for the hybrid process test. It speaks only over stdin/stdout
//! and never logs credentials. `--generation N` configures the expected fencing
//! token; no secret is accepted on argv.

const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var expected_generation: ?u32 = null;
    var index: usize = 1;
    while (index + 1 < args.len) : (index += 1) {
        if (std.mem.eql(u8, args[index], "--expect-generation")) {
            expected_generation = try std.fmt.parseInt(u32, args[index + 1], 10);
            index += 1;
        } else if (std.mem.eql(u8, args[index], "--generation")) {
            if (expected_generation == null) {
                expected_generation = try std.fmt.parseInt(u32, args[index + 1], 10);
            }
            index += 1;
        }
    }

    const code = try diszig.sharding.worker.serve(
        init.gpa,
        init.io,
        std.Io.File.stdin(),
        std.Io.File.stdout(),
        .{ .expected_generation = expected_generation },
    );
    std.process.exit(code);
}
