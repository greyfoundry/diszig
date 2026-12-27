const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const libdave_dir = b.option(
        []const u8,
        "libdave-dir",
        "Path to an extracted official libdave release (include/, lib/, bin/) for the optional voice-probe step",
    );
    const opus_dir = b.option(
        []const u8,
        "opus-dir",
        "Path to the extracted pinned Opus source (opus-1.5.2) for the optional voice-audio-probe step",
    );

    const protocol = b.addModule("protocol", .{
        .root_source_file = b.path("packages/protocol/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const rest = b.addModule("rest", .{
        .root_source_file = b.path("packages/rest/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
        },
    });

    // Vendored client-only websocket.zig. See third_party/websocket/VENDOR.md.
    const websocket_options = b.addOptions();
    websocket_options.addOption(bool, "zlib", true);
    const websocket = b.addModule("websocket", .{
        .root_source_file = b.path("third_party/websocket/src/websocket.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    websocket.addOptions("build", websocket_options);

    const gateway = b.addModule("gateway", .{
        .root_source_file = b.path("packages/gateway/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
            .{ .name = "websocket", .module = websocket },
        },
    });

    const builders = b.addModule("builders", .{
        .root_source_file = b.path("packages/builders/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
        },
    });

    const sharding = b.addModule("sharding", .{
        .root_source_file = b.path("packages/sharding/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
        },
    });

    const interactions = b.addModule("interactions", .{
        .root_source_file = b.path("packages/interactions/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
        },
    });

    // Optional voice control module. It imports only protocol and Gateway
    // control types; no UDP, libdave, Opus or native library is linked unless a
    // caller references a transport submodule. See packages/voice/root.zig.
    const voice = b.addModule("voice", .{
        .root_source_file = b.path("packages/voice/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
            .{ .name = "gateway", .module = gateway },
        },
    });

    const client_mod = b.addModule("client", .{
        .root_source_file = b.path("packages/client/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
            .{ .name = "rest", .module = rest },
            .{ .name = "gateway", .module = gateway },
            .{ .name = "sharding", .module = sharding },
            .{ .name = "voice", .module = voice },
        },
    });

    // Optional libdave ABI probe. Nothing here runs unless -Dlibdave-dir is set;
    // default builds remain free of native voice dependencies.
    const voice_probe_step = b.step("voice-probe", "Build and run the optional libdave ABI probe");
    var dave_native_for_live: ?*std.Build.Module = null;
    if (libdave_dir) |dir| {
        const dave_module = b.createModule(.{
            .root_source_file = b.path("packages/voice/dave.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        const include_dir = b.pathJoin(&.{ dir, "include" });
        const translate = b.addTranslateC(.{
            .root_source_file = lazyPath(b, b.pathJoin(&.{ include_dir, "dave", "dave.h" })),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        translate.addIncludePath(lazyPath(b, include_dir));
        const dave_c = translate.createModule();
        dave_module.addImport("dave_c", dave_c);

        dave_module.addLibraryPath(lazyPath(b, b.pathJoin(&.{ dir, "lib" })));
        if (target.result.os.tag == .windows) {
            dave_module.linkSystemLibrary("libdave", .{});
        } else {
            dave_module.linkSystemLibrary("dave", .{});
        }

        // Native adapter for the pure `dave_live` coordinator. This module only
        // exists in the optional probe graph; the default `voice` module never
        // imports it and links nothing.
        const dave_native_module = b.createModule(.{
            .root_source_file = b.path("packages/voice/dave_native.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "voice", .module = voice },
                .{ .name = "voice_dave", .module = dave_module },
            },
        });
        dave_native_for_live = dave_native_module;

        const native_probe = b.addExecutable(.{
            .name = "dave_native_probe",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tests/voice/dave_native_probe.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{
                    .{ .name = "voice_dave_native", .module = dave_native_module },
                },
            }),
        });
        const run_native_probe = b.addRunArtifact(native_probe);
        switch (target.result.os.tag) {
            .windows => run_native_probe.setEnvironmentVariable("PATH", b.pathJoin(&.{ dir, "bin" })),
            .macos => run_native_probe.setEnvironmentVariable("DYLD_LIBRARY_PATH", b.pathJoin(&.{ dir, "bin" })),
            else => run_native_probe.setEnvironmentVariable("LD_LIBRARY_PATH", b.pathJoin(&.{ dir, "bin" })),
        }
        voice_probe_step.dependOn(&run_native_probe.step);

        const probe = b.addExecutable(.{
            .name = "dave_probe",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tests/voice/dave_probe.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "voice_dave", .module = dave_module },
                },
            }),
        });
        const install_probe = b.addInstallArtifact(probe, .{});
        voice_probe_step.dependOn(&install_probe.step);

        const library_dir = b.pathJoin(&.{ dir, "bin" });
        const run = b.addRunArtifact(probe);
        switch (target.result.os.tag) {
            .windows => run.setEnvironmentVariable("PATH", library_dir),
            .macos => run.setEnvironmentVariable("DYLD_LIBRARY_PATH", library_dir),
            else => run.setEnvironmentVariable("LD_LIBRARY_PATH", library_dir),
        }
        voice_probe_step.dependOn(&run.step);
    } else {
        const fail = b.addSystemCommand(&.{
            "python",
            "-c",
            "import sys; print('voice-probe requires -Dlibdave-dir=<extracted official libdave release>'); sys.exit(2)",
        });
        voice_probe_step.dependOn(&fail.step);
    }

    // Optional Opus audio probe. Nothing links a codec without -Dopus-dir.
    const voice_audio_step = b.step("voice-audio-probe", "Build and run the optional Opus encode/decode probe");
    if (opus_dir) |dir| {
        const opus_c_module = opusCMacroModule(b, target, optimize, dir);
        const translate_opus = b.addTranslateC(.{
            .root_source_file = lazyPath(b, b.pathJoin(&.{ dir, "include", "opus.h" })),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        translate_opus.addIncludePath(lazyPath(b, b.pathJoin(&.{ dir, "include" })));
        const opus_c = translate_opus.createModule();

        const opus_lib = b.addLibrary(.{
            .name = "diszig-opus",
            .root_module = opus_c_module,
        });

        const voice_opus = b.createModule(.{
            .root_source_file = b.path("packages/voice/opus.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "voice", .module = voice },
                .{ .name = "opus_c", .module = opus_c },
            },
        });
        voice_opus.linkLibrary(opus_lib);

        const probe = b.addExecutable(.{
            .name = "opus_probe",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tests/voice/opus_probe.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "voice_opus", .module = voice_opus },
                },
            }),
        });
        const run = b.addRunArtifact(probe);
        voice_audio_step.dependOn(&run.step);
    } else {
        const fail = b.addSystemCommand(&.{
            "python",
            "-c",
            "import sys; print('voice-audio-probe requires -Dopus-dir=<extracted pinned Opus source>'); sys.exit(2)",
        });
        voice_audio_step.dependOn(&fail.step);
    }

    const zlib = addZlib(b, target, optimize);
    websocket.linkLibrary(zlib.lib);
    websocket.addIncludePath(zlib.include);
    gateway.linkLibrary(zlib.lib);
    gateway.addIncludePath(zlib.include);
    if (target.result.os.tag == .windows) {
        websocket.linkSystemLibrary("ws2_32", .{});
        gateway.linkSystemLibrary("ws2_32", .{});
    }

    const diszig = b.addModule("diszig", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
            .{ .name = "rest", .module = rest },
            .{ .name = "gateway", .module = gateway },
            .{ .name = "builders", .module = builders },
            .{ .name = "sharding", .module = sharding },
            .{ .name = "interactions", .module = interactions },
            .{ .name = "client", .module = client_mod },
            .{ .name = "voice", .module = voice },
        },
    });

    // Optional live voice probe. It joins a real voice channel and drives the
    // documented control/transport/DAVE path. The default build and `check`
    // never link libdave; this step exists only when -Dlibdave-dir is supplied.
    const voice_live_step = b.step("voice-live", "Build the live Discord voice join probe (requires -Dlibdave-dir)");
    if (dave_native_for_live) |dave_native_module| {
        const live_probe = b.addExecutable(.{
            .name = "voice_live_probe",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tests/voice/live_probe.zig"),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{
                    .{ .name = "diszig", .module = diszig },
                    .{ .name = "voice_dave_native", .module = dave_native_module },
                },
            }),
        });
        voice_live_step.dependOn(&b.addInstallArtifact(live_probe, .{}).step);
    } else {
        const fail = b.addSystemCommand(&.{
            "python",
            "-c",
            "import sys; print('voice-live requires -Dlibdave-dir=<extracted official libdave release>'); sys.exit(2)",
        });
        voice_live_step.dependOn(&fail.step);
    }

    const process_options = b.addOptions();

    const worker_fixture = b.addExecutable(.{
        .name = "worker_fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/worker_fixture.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    const install_worker_fixture = b.addInstallArtifact(worker_fixture, .{});
    // Point the process tests at the built artifact, not a hard-coded
    // `zig-out` path, so a custom `--prefix` cannot break the fixture.
    process_options.addOptionPath("worker_fixture", worker_fixture.getEmittedBin());

    const test_step = b.step("test", "Run unit tests");
    const protocol_tests = b.addTest(.{ .root_module = protocol });
    test_step.dependOn(&b.addRunArtifact(protocol_tests).step);

    const interactions_tests = b.addTest(.{ .root_module = interactions });
    test_step.dependOn(&b.addRunArtifact(interactions_tests).step);

    const client_tests = b.addTest(.{ .root_module = client_mod });
    test_step.dependOn(&b.addRunArtifact(client_tests).step);
    const root_tests = b.addTest(.{ .root_module = diszig });
    test_step.dependOn(&b.addRunArtifact(root_tests).step);

    const public_protocol_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/permissions.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_protocol_tests).step);

    const public_json_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/json.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_json_tests).step);

    const public_rest_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/errors.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_rest_tests).step);

    // Package roots aggregate inline tests with `refAllDecls`; a module root
    // alone collects none because Zig does not descend into imports for tests.
    // The REST test module mirrors the transport's Windows socket linkage.
    const rest_test_module = b.createModule(.{
        .root_source_file = b.path("packages/rest/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
        },
    });
    if (target.result.os.tag == .windows) {
        rest_test_module.linkSystemLibrary("ws2_32", .{});
    }
    const rest_tests = b.addTest(.{ .root_module = rest_test_module });
    test_step.dependOn(&b.addRunArtifact(rest_tests).step);

    // Proxy public-path probe. It uses the same REST client fixture as the
    // transport tests, so Windows needs the socket lib.
    const proxy_public_test_module = b.createModule(.{
        .root_source_file = b.path("tests/rest/proxy.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rest", .module = rest },
        },
    });
    if (target.result.os.tag == .windows) {
        proxy_public_test_module.linkSystemLibrary("ws2_32", .{});
    }
    const proxy_public_tests = b.addTest(.{ .root_module = proxy_public_test_module });
    test_step.dependOn(&b.addRunArtifact(proxy_public_tests).step);

    const builders_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/builders/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "protocol", .module = protocol },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(builders_tests).step);

    const api_updates = b.step("api-updates", "Run protocol and builder regression tests");
    api_updates.dependOn(&b.addRunArtifact(protocol_tests).step);
    api_updates.dependOn(&b.addRunArtifact(builders_tests).step);

    const sharding_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("packages/sharding/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "protocol", .module = protocol },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(sharding_tests).step);

    const voice_test_module = b.createModule(.{
        .root_source_file = b.path("packages/voice/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "protocol", .module = protocol },
            .{ .name = "gateway", .module = gateway },
        },
    });
    if (target.result.os.tag == .windows) {
        voice_test_module.linkSystemLibrary("ws2_32", .{});
    }
    const voice_tests = b.addTest(.{ .root_module = voice_test_module });
    test_step.dependOn(&b.addRunArtifact(voice_tests).step);

    // The vendored websocket root deliberately exposes only the client. Its
    // upstream unit tests are not wired: they target the unmodified upstream
    // client/server and fail against Diszig's required Host header and Zig
    // version drift. The module is covered through Gateway/voice integration
    // tests and the local transport fixtures.

    const public_oauth2_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/oauth2.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_oauth2_tests).step);

    const public_voice_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_tests).step);

    const public_voice_gateway_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/gateway.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_gateway_tests).step);

    const public_voice_transport_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/transport.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_transport_tests).step);

    const public_voice_transition_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/transitions.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_transition_tests).step);

    const public_voice_dave_live_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/dave_live.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_dave_live_tests).step);

    const public_voice_recovery_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/recovery.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_recovery_tests).step);

    const public_voice_session_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/session.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_session_tests).step);

    const public_voice_media_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/media.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_media_tests).step);

    const public_voice_audio_io_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/audio_io.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_audio_io_tests).step);

    const public_voice_controller_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/controller.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_controller_tests).step);

    const public_voice_audio_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/audio.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_audio_tests).step);

    const public_transport_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/transport.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_transport_tests).step);

    const public_routes_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/routes.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_routes_tests).step);

    const public_limiter_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/limiter.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_limiter_tests).step);

    const public_retry_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/retry.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_retry_tests).step);

    const public_upload_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/uploads.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_upload_tests).step);

    const public_pagination_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/pagination.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_pagination_tests).step);

    const public_identity_endpoint_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/endpoints/identities.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_identity_endpoint_tests).step);

    const public_sku_endpoint_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/endpoints/skus.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_sku_endpoint_tests).step);

    const public_audit_endpoint_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/endpoints/audit.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_audit_endpoint_tests).step);

    const public_ban_endpoint_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/endpoints/bans.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_ban_endpoint_tests).step);

    inline for (.{ "applications", "automod", "emoji", "polls", "members", "subscriptions", "oauth", "discovery", "stages", "commands", "interactions", "messages", "channels", "guilds", "users", "webhooks", "invites", "roles", "permissions", "entitlements", "partner", "role_connections", "voice", "pins", "reactions", "lobbies", "soundboard", "stickers", "templates", "scheduled", "threads" }) |name| {
        const endpoint_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("tests/rest/endpoints/{s}.zig", .{name})),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "diszig", .module = diszig }},
            }),
        });
        test_step.dependOn(&b.addRunArtifact(endpoint_tests).step);
    }

    const fault_allocation_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/faults/allocations.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(fault_allocation_tests).step);

    const fuzz_protocol_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/fuzz/protocol.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(fuzz_protocol_tests).step);

    const fuzz_ipc_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/fuzz/ipc.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(fuzz_ipc_tests).step);

    inline for (.{ "client", "sharding" }) |name| {
        const soak_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("tests/soak/{s}.zig", .{name})),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "diszig", .module = diszig }},
            }),
        });
        test_step.dependOn(&b.addRunArtifact(soak_tests).step);
    }

    const voice_udp_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/voice/udp_transport.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "diszig", .module = diszig }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(voice_udp_tests).step);

    const public_shared_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/shared.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_shared_models_tests).step);

    const public_users_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/users.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_users_models_tests).step);

    const public_guilds_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/guilds.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_guilds_models_tests).step);

    const public_applications_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/applications.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_applications_models_tests).step);

    const public_channels_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/channels.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_channels_models_tests).step);

    const public_commands_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/commands.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_commands_models_tests).step);

    const public_components_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/components.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_components_models_tests).step);

    const public_interactions_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/interactions.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_interactions_models_tests).step);

    const public_messages_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/messages.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_messages_models_tests).step);

    const public_monetization_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/monetization.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_monetization_models_tests).step);

    const public_resources_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/resources.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_resources_models_tests).step);

    const public_voice_control_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/voice_control.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_control_models_tests).step);

    const public_social_models_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/protocol/models/social.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_social_models_tests).step);

    const gateway_tests = b.addTest(.{ .root_module = gateway });
    test_step.dependOn(&b.addRunArtifact(gateway_tests).step);

    const public_framing_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/framing.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_framing_tests).step);

    const public_heartbeat_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/heartbeat.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_heartbeat_tests).step);

    const public_recovery_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/recovery.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_recovery_tests).step);

    const public_dispatch_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/dispatch.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_dispatch_tests).step);

    const public_send_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/send.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_send_tests).step);

    const public_channel_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/channels.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_channel_event_tests).step);

    const public_command_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/commands.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_command_event_tests).step);

    const public_guild_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/guilds.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_guild_event_tests).step);

    const public_integration_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/integrations.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_integration_event_tests).step);

    const public_interaction_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/interactions.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_interaction_event_tests).step);

    const public_invite_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/invites.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_invite_event_tests).step);

    const public_member_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/members.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_member_event_tests).step);

    const public_message_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/messages.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_message_event_tests).step);

    const public_role_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/roles.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_role_event_tests).step);

    const public_thread_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/threads.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_thread_event_tests).step);

    const public_reaction_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/reactions.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_reaction_event_tests).step);

    const public_poll_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/polls.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_poll_event_tests).step);

    const public_user_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/users.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_user_event_tests).step);

    const public_session_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/session.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_session_event_tests).step);

    const public_webhook_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/webhooks.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_webhook_event_tests).step);

    const public_scheduled_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/scheduled.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_scheduled_event_tests).step);

    const public_soundboard_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/soundboard.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_soundboard_event_tests).step);

    const public_moderation_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/moderation.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_moderation_event_tests).step);

    const public_monetization_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/monetization.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_monetization_event_tests).step);

    const public_voice_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/voice.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_voice_event_tests).step);

    const public_guild_update_event_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/events/guild_updates.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_guild_update_event_tests).step);

    const public_sharding_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/assignment.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_sharding_tests).step);

    const public_sharding_budget_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/budgets.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_sharding_budget_tests).step);

    const public_sharding_native_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/native.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_sharding_native_tests).step);

    const public_ipc_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/ipc.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_ipc_tests).step);

    const process_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/processes.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
                .{ .name = "build_options", .module = process_options.createModule() },
            },
        }),
    });
    const run_process_tests = b.addRunArtifact(process_tests);
    run_process_tests.step.dependOn(&install_worker_fixture.step);
    test_step.dependOn(&run_process_tests.step);

    const process_test_step = b.step("process-tests", "Run the shard worker fixture process tests");
    process_test_step.dependOn(&run_process_tests.step);

    const public_fencing_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/fencing.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_fencing_tests).step);

    const public_shared_limit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/shared_limits.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_shared_limit_tests).step);

    const public_hybrid_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sharding/hybrid.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_hybrid_tests).step);

    const public_builder_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/builders/message.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_builder_tests).step);

    const public_legacy_builder_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/builders/legacy.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_legacy_builder_tests).step);

    const public_v2_builder_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/builders/components_v2.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_v2_builder_tests).step);

    const public_modal_builder_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/builders/modal.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_modal_builder_tests).step);

    const public_command_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/interactions/commands.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_command_tests).step);

    const public_lifecycle_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/interactions/lifecycle.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_lifecycle_tests).step);

    const public_signature_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/interactions/signature.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_signature_tests).step);

    const public_application_webhook_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/interactions/webhook_events.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_application_webhook_tests).step);

    const public_client_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/client/client.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_client_tests).step);

    const public_client_cache_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/client/cache.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_client_cache_tests).step);

    const public_client_command_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/client/commands.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    test_step.dependOn(&b.addRunArtifact(public_client_command_tests).step);

    const package_check = b.addSystemCommand(&.{ "python", "tools/check_package.py" });
    const package_self_test = b.addSystemCommand(&.{ "python", "tools/check_package.py", "--self-test" });
    const repository_check = b.addSystemCommand(&.{ "python", "tools/check_repository.py" });
    const coverage_check = b.addSystemCommand(&.{ "python", "tools/check_coverage.py" });
    const coverage_self_test = b.addSystemCommand(&.{ "python", "tools/check_coverage.py", "--self-test" });
    const drift_self_test = b.addSystemCommand(&.{ "python", "tools/check_api_drift.py", "--self-test" });
    const compiler_check = b.addSystemCommand(&.{ "python", "tools/check_compiler.py" });

    const consumer_step = b.step("consumer", "Build and run the external archive consumer");
    const consumer = b.addSystemCommand(&.{ "python", "tests/consumer/fetch_test.py" });
    consumer_step.dependOn(&consumer.step);

    const transport_step = b.step("transport", "Run the local REST transport fixture");
    const transport_check = b.addSystemCommand(&.{ "python", "tests/rest/transport_fixture.py" });
    transport_step.dependOn(&transport_check.step);

    const proxy_probe_module = b.createModule(.{
        .root_source_file = b.path("tests/rest/proxy.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rest", .module = rest },
        },
    });
    if (target.result.os.tag == .windows) {
        proxy_probe_module.linkSystemLibrary("ws2_32", .{});
    }
    const proxy_probe = b.addExecutable(.{
        .name = "proxy_probe",
        .root_module = proxy_probe_module,
    });
    const proxy_probe_step = b.step("proxy-probe", "Build the local REST proxy probe");
    proxy_probe_step.dependOn(&b.addInstallArtifact(proxy_probe, .{}).step);

    const proxy_step = b.step("proxy", "Run the local REST proxy handler fixture");
    const proxy_fixture = b.addSystemCommand(&.{ "python", "tests/rest/proxy_fixture.py" });
    proxy_fixture.addArtifactArg(proxy_probe);
    proxy_step.dependOn(&proxy_fixture.step);

    const gateway_probe_step = b.step("gateway-probe", "Build the local Gateway transport probe");
    const gateway_probe = b.addExecutable(.{
        .name = "gateway_probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/transport_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    gateway_probe_step.dependOn(&b.addInstallArtifact(gateway_probe, .{}).step);

    const gateway_fixture_step = b.step("gateway-fixture", "Run the local Gateway framing fixture");
    const gateway_fixture = b.addSystemCommand(&.{ "python", "tests/gateway/transport_fixture.py" });
    gateway_fixture_step.dependOn(&gateway_fixture.step);

    const session_probe_step = b.step("session-probe", "Build the local Gateway session probe");
    const session_probe = b.addExecutable(.{
        .name = "session_probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/gateway/session_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    session_probe_step.dependOn(&b.addInstallArtifact(session_probe, .{}).step);

    const heartbeat_fixture_step = b.step("heartbeat-fixture", "Run the local Gateway heartbeat fixture");
    const heartbeat_fixture = b.addSystemCommand(&.{ "python", "tests/gateway/heartbeat_fixture.py" });
    heartbeat_fixture_step.dependOn(&heartbeat_fixture.step);

    const client_init_probe = b.addExecutable(.{
        .name = "client_init_probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/client/init_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    const install_client_init_probe = b.addInstallArtifact(client_init_probe, .{});
    const client_init_fixture_step = b.step("client-init-fixture", "Run the loopback Client.init cleanup fixture");
    const client_init_fixture = b.addSystemCommand(&.{ "python", "tests/client/init_fixture.py" });
    client_init_fixture.step.dependOn(&install_client_init_probe.step);
    client_init_fixture_step.dependOn(&client_init_fixture.step);

    const client_runtime_probe = b.addExecutable(.{
        .name = "client_runtime_probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/client/runtime_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    const install_client_runtime_probe = b.addInstallArtifact(client_runtime_probe, .{});
    const client_runtime_fixture_step = b.step("client-runtime-fixture", "Run the loopback dispatch saturation fixture");
    const client_runtime_fixture = b.addSystemCommand(&.{ "python", "tests/client/runtime_fixture.py" });
    client_runtime_fixture.step.dependOn(&install_client_runtime_probe.step);
    client_runtime_fixture_step.dependOn(&client_runtime_fixture.step);

    const reconnect_fixture = b.addSystemCommand(&.{ "python", "tests/client/reconnect_fixture.py" });
    reconnect_fixture.addArtifactArg(client_runtime_probe);
    const reconnect_step = b.step("client-reconnect-fixture", "Run managed Gateway recovery fixtures");
    reconnect_step.dependOn(&reconnect_fixture.step);

    const check_step = b.step("check", "Run tests and repository/package gates");
    check_step.dependOn(test_step);
    check_step.dependOn(&package_check.step);
    check_step.dependOn(&package_self_test.step);
    check_step.dependOn(&repository_check.step);
    check_step.dependOn(&coverage_check.step);
    check_step.dependOn(&coverage_self_test.step);
    check_step.dependOn(&drift_self_test.step);
    check_step.dependOn(&compiler_check.step);
    check_step.dependOn(&consumer.step);
    check_step.dependOn(&transport_check.step);
    check_step.dependOn(&gateway_fixture.step);
    check_step.dependOn(&heartbeat_fixture.step);
    check_step.dependOn(&client_init_fixture.step);
    check_step.dependOn(&client_runtime_fixture.step);
    check_step.dependOn(&reconnect_fixture.step);

    const examples_step = b.step("examples", "Compile public examples");
    const oauth2_example = b.addExecutable(.{
        .name = "oauth2_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/oauth2.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(oauth2_example, .{}).step);
    check_step.dependOn(&oauth2_example.step);

    const proxy_example = b.addExecutable(.{
        .name = "proxy_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/proxy.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(proxy_example, .{}).step);
    check_step.dependOn(&proxy_example.step);

    const voice_example = b.addExecutable(.{
        .name = "voice_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/voice.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(voice_example, .{}).step);
    check_step.dependOn(&voice_example.step);

    const voice_echo_example = b.addExecutable(.{
        .name = "voice_echo_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/voice_echo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(voice_echo_example, .{}).step);
    check_step.dependOn(&voice_echo_example.step);

    const native_example = b.addExecutable(.{
        .name = "native_shards_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/native_shards.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(native_example, .{}).step);
    check_step.dependOn(&native_example.step);

    const hybrid_example = b.addExecutable(.{
        .name = "hybrid_shards_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/hybrid_shards.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(hybrid_example, .{}).step);
    check_step.dependOn(&hybrid_example.step);

    const http_interaction_example = b.addExecutable(.{
        .name = "http_interactions_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/http_interactions.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(http_interaction_example, .{}).step);
    check_step.dependOn(&http_interaction_example.step);

    const basic_bot_example = b.addExecutable(.{
        .name = "basic_bot_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/basic_bot.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    examples_step.dependOn(&b.addInstallArtifact(basic_bot_example, .{}).step);
    check_step.dependOn(&basic_bot_example.step);

    check_step.dependOn(&worker_fixture.step);

    inline for (.{
        .{ "commands_example", "examples/commands.zig" },
        .{ "first_bot_example", "examples/first_bot.zig" },
        .{ "rest_only_example", "examples/rest_only.zig" },
        .{ "modules_example", "examples/modules.zig" },
        .{ "recipes_storage_example", "examples/recipes_storage.zig" },
        .{ "advanced_config_example", "examples/advanced_config.zig" },
        .{ "workflows_example", "examples/workflows.zig" },
        .{ "snapshot_plan_example", "examples/snapshot_plan.zig" },
        .{ "module_showcase_example", "examples/module_showcase.zig" },
        .{ "components_v2_example", "examples/components_v2.zig" },
        .{ "reference_dump_example", "examples/reference_dump.zig" },
        .{ "docs_installation_example", "examples/docs_installation.zig" },
        .{ "docs_quickstart_example", "examples/docs_quickstart.zig" },
        .{ "docs_gateway_example", "examples/docs_gateway.zig" },
        .{ "docs_proxy_example", "examples/docs_proxy.zig" },
        .{ "docs_rest_example", "examples/docs_rest.zig" },
        .{ "docs_interactions_example", "examples/docs_interactions.zig" },
        .{ "docs_sharding_example", "examples/docs_sharding.zig" },
        .{ "docs_builders_example", "examples/docs_builders.zig" },
        .{ "docs_ownership_example", "examples/docs_ownership.zig" },
        .{ "docs_parity_example", "examples/docs_parity.zig" },
        .{ "docs_api_reference_example", "examples/docs_api-reference.zig" },
        .{ "docs_client_example", "examples/docs_client.zig" },
        .{ "docs_voice_example", "examples/docs_voice.zig" },
    }) |item| {
        const example = b.addExecutable(.{
            .name = item[0],
            .root_module = b.createModule(.{
                .root_source_file = b.path(item[1]),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "diszig", .module = diszig },
                },
            }),
        });
        examples_step.dependOn(&b.addInstallArtifact(example, .{}).step);
        check_step.dependOn(&example.step);
    }

    const probe_step = b.step("transport-probe", "Build the local REST transport probe");
    const probe = b.addExecutable(.{
        .name = "transport_probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rest/transport_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "diszig", .module = diszig },
            },
        }),
    });
    probe_step.dependOn(&b.addInstallArtifact(probe, .{}).step);

    const cross_step = b.step("cross-check", "Compile protocol and REST tests without executing");
    const cross_protocol = b.addTest(.{ .root_module = protocol });
    const cross_rest = b.addTest(.{ .root_module = rest });
    cross_step.dependOn(&cross_protocol.step);
    cross_step.dependOn(&cross_rest.step);

    // Only the explicit comparative benchmark imports external peer source.
    // The hosted runner verifies its immutable revision and file SHA first.
    if (b.option([]const u8, "parser-peer", "Verified absolute path to the comparison Gateway module")) |peer_path| {
        const peer_module = b.createModule(.{ .root_source_file = .{ .cwd_relative = peer_path }, .target = target, .optimize = .ReleaseFast });
        const parser_bench = b.addExecutable(.{ .name = "gateway_parser_bench", .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/gateway_parser.zig"),
            .target = target,
            .optimize = .ReleaseFast,
            .imports = &.{ .{ .name = "diszig", .module = diszig }, .{ .name = "parser_peer", .module = peer_module } },
        }) });
        b.step("parser-bench", "Measure identical Gateway headers against a pinned peer").dependOn(&b.addRunArtifact(parser_bench).step);
    }
    const bench_step = b.step("bench", "Compile local benchmark executables");
    inline for (.{ "dispatch", "rest", "sharding" }) |name| {
        const benchmark = b.addExecutable(.{
            .name = b.fmt("{s}_bench", .{name}),
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("benchmarks/{s}.zig", .{name})),
                .target = target,
                .optimize = .ReleaseFast,
                .imports = &.{.{ .name = "diszig", .module = diszig }},
            }),
        });
        bench_step.dependOn(&b.addInstallArtifact(benchmark, .{}).step);
        check_step.dependOn(&benchmark.step);
    }

    const docs_step = b.step("docs", "Validate the Mintlify handbook");
    const docs_snippets = b.addSystemCommand(&.{ "python", "tools/check_docs_snippets.py" });
    const docs_snippets_self_test = b.addSystemCommand(&.{ "python", "tools/check_docs_snippets.py", "--self-test" });
    docs_step.dependOn(&docs_snippets.step);
    docs_step.dependOn(&docs_snippets_self_test.step);
    check_step.dependOn(&docs_snippets.step);
    check_step.dependOn(&docs_snippets_self_test.step);
    const docs = b.addSystemCommand(&.{ "mint", "validate" });
    docs.setCwd(b.path("docs"));
    docs_step.dependOn(&docs.step);
}

fn lazyPath(b: *std.Build, text: []const u8) std.Build.LazyPath {
    return if (std.fs.path.isAbsolute(text)) .{ .cwd_relative = text } else b.path(text);
}

fn opusCMacroModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    dir: []const u8,
) *std.Build.Module {
    const module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addIncludePath(lazyPath(b, b.pathJoin(&.{ dir, "include" })));
    module.addIncludePath(lazyPath(b, dir));
    module.addIncludePath(lazyPath(b, b.pathJoin(&.{ dir, "celt" })));
    module.addIncludePath(lazyPath(b, b.pathJoin(&.{ dir, "silk" })));
    module.addIncludePath(lazyPath(b, b.pathJoin(&.{ dir, "silk", "float" })));
    module.addCMacro("OPUS_BUILD", "1");
    module.addCMacro("VAR_ARRAYS", "1");
    module.addCMacro("DISABLE_DEBUG_FLOAT", "1");

    var files: std.ArrayList([]const u8) = .empty;
    const io = b.graph.io;
    const subtrees = [_][]const u8{ "src", "celt", "silk", "silk/float" };
    for (subtrees) |sub| {
        var directory = std.Io.Dir.cwd().openDir(io, b.pathJoin(&.{ dir, sub }), .{ .iterate = true }) catch {
            @panic("opus-dir does not contain the expected source tree; run tools/fetch_opus.py");
        };
        defer directory.close(io);
        var iterator = directory.iterate();
        while (iterator.next(io) catch @panic("failed to read opus sources")) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".c")) continue;
            if (isExcludedOpusSource(entry.name)) continue;
            files.append(b.allocator, b.pathJoin(&.{ sub, entry.name })) catch @panic("out of memory collecting opus sources");
        }
    }
    module.addCSourceFiles(.{
        .root = lazyPath(b, dir),
        .files = files.items,
        .flags = &.{"-std=c99"},
    });
    return module;
}

fn isExcludedOpusSource(name: []const u8) bool {
    return std.mem.eql(u8, name, "opus_demo.c") or
        std.mem.eql(u8, name, "repacketizer_demo.c") or
        std.mem.eql(u8, name, "opus_compare.c");
}

/// Build the pinned zlib sources once and link them into the modules that need
/// it. `zlib-stream` needs an inflate context that survives WebSocket message
/// boundaries, which the Zig standard library cannot provide; the vendored
/// websocket client also uses zlib for its (disabled) deflate backend.
fn addZlib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) struct {
    lib: *std.Build.Step.Compile,
    include: std.Build.LazyPath,
} {
    const zlib_dep = b.dependency("zlib", .{ .target = target, .optimize = optimize });
    const include = zlib_dep.path(".");
    const zlib_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    zlib_mod.addIncludePath(include);
    zlib_mod.addCSourceFiles(.{
        .root = include,
        .files = &.{
            "adler32.c",
            "crc32.c",
            "deflate.c",
            "inffast.c",
            "inflate.c",
            "inftrees.c",
            "trees.c",
            "zutil.c",
        },
        .flags = &.{},
    });
    return .{
        .lib = b.addLibrary(.{
            .name = "diszig-zlib",
            .root_module = zlib_mod,
        }),
        .include = include,
    };
}
