//! Compiled excerpt for `docs/voice.mdx`.
//!
//! The documentation snippet checker compares each fenced Zig block in the page
//! against this file. Keep the two in sync.

const std = @import("std");
const diszig = @import("diszig");

pub fn surfaceSnippet() void {
    const voice = diszig.voice;

    if (voice.isAvailable()) {
        // capability gate is closed until a shipping transport is verified
    } else {
        _ = voice.require() catch |err| switch (err) {
            error.UnsupportedVoice => {}, // disable the feature
        };
    }
}

pub fn controllerSnippet(bot_user_id: diszig.Snowflake, state_update: diszig.voice.gateway.StateUpdate) !void {
    var controller = diszig.voice.controller.Controller.init(bot_user_id);
    const actions = try controller.onState(state_update); // or onServer first
    for (actions.slice()) |action| switch (action) {
        .join => |join| startOwnVoiceTransport(join), // not provided by Diszig
        .rejoin => |move| closeOwnVoiceTransport(move),
        .stop => |stop| closeOwnVoiceTransport(stop),
    };
}

fn startOwnVoiceTransport(_: diszig.voice.controller.Join) void {}

fn closeOwnVoiceTransport(_: anytype) void {}

pub fn main() void {}
