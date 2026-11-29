//! Real child-process handshake and EOF shutdown contracts.

const std = @import("std");
const diszig = @import("diszig");
const build_options = @import("build_options");

fn fixturePath(buffer: []u8) ![]const u8 {
    const base = build_options.worker_fixture;
    if (std.fs.path.extension(base).len != 0) return base;
    if (@import("builtin").os.tag == .windows) {
        return std.fmt.bufPrint(buffer, "{s}.exe", .{base});
    }
    return base;
}

test "a real worker completes the generation handshake and exits on EOF" {
    var path_buffer: [512]u8 = undefined;
    const fixture = try fixturePath(&path_buffer);
    var threaded = std.Io.Threaded.init(std.testing.allocator, .{});
    defer threaded.deinit();

    const options = diszig.sharding.supervisor.Options{
        .executable = fixture,
        .generation = 7,
        .token = "fixture-secret-token",
    };
    var worker = try diszig.sharding.supervisor.Worker.spawn(
        std.testing.allocator,
        threaded.io(),
        options,
    );
    defer worker.deinit();

    try worker.handshake(options);
    const term = try worker.shutdown();
    try std.testing.expect(term.success());
}

test "wrong handshake generation yields no ready worker" {
    var path_buffer: [512]u8 = undefined;
    const fixture = try fixturePath(&path_buffer);
    var threaded = std.Io.Threaded.init(std.testing.allocator, .{});
    defer threaded.deinit();

    const options = diszig.sharding.supervisor.Options{
        .executable = fixture,
        .generation = 7,
        .handshake_generation = 6,
        .token = "fixture-secret-token",
    };
    var worker = try diszig.sharding.supervisor.Worker.spawn(
        std.testing.allocator,
        threaded.io(),
        options,
    );
    defer worker.deinit();
    try std.testing.expectError(error.HandshakeFailed, worker.handshake(options));
}

test "bad executable produces no phantom worker" {
    var threaded = std.Io.Threaded.init(std.testing.allocator, .{});
    defer threaded.deinit();
    try std.testing.expectError(
        error.BadExecutable,
        diszig.sharding.supervisor.Worker.spawn(
            std.testing.allocator,
            threaded.io(),
            .{
                .executable = "diszig-no-such-worker-executable",
                .generation = 1,
                .token = "x",
            },
        ),
    );
}
