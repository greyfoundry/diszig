//! Compiled excerpt for `docs/installation.mdx`.
//!
//! The documentation snippet checker compares each fenced Zig block in the page
//! against this file. Keep the two in sync.

const std = @import("std");
const diszig = @import("diszig");

pub fn main(init: std.process.Init) !void {
    var client = try diszig.client.Client.init(init.gpa, init.io, .{});
    defer client.deinit();

    std.debug.print("rest-only={any}\n", .{client.isRestOnly()});
}

pub fn buildSnippet(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    exe: *std.Build.Step.Compile,
) void {
    const diszig_dep = b.dependency("diszig", .{
        .target = target,
        .optimize = optimize,
    });
    exe.root_module.addImport("diszig", diszig_dep.module("diszig"));
}
