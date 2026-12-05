const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const diszig = b.dependency("diszig", .{ .target = target, .optimize = optimize });

    // Feature-off closure: only the REST and protocol package modules. The
    // root `diszig` module, Gateway, client and voice are not wired here, so an
    // accidental root import would fail to compile.
    const exe = b.addExecutable(.{
        .name = "rest_consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("rest_src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "rest", .module = diszig.module("rest") },
                .{ .name = "protocol", .module = diszig.module("protocol") },
            },
        }),
    });
    // The REST transport uses std.http.Client, which needs the Winsock import
    // library on Windows. This is an OS library, not a Diszig feature module.
    if (target.result.os.tag == .windows) {
        exe.root_module.linkSystemLibrary("ws2_32", .{});
    }
    b.installArtifact(exe);

    const run_step = b.step("rest-run", "Run the feature-off REST consumer");
    run_step.dependOn(&b.addRunArtifact(exe).step);
}
