//! Compiled excerpt for `docs/voice.mdx`.
//!
//! The documentation snippet checker compares each fenced Zig block in the page
//! against this file. Keep the two in sync.

const std = @import("std");
const diszig = @import("diszig");

pub fn surfaceSnippet() void {
    const voice = diszig.voice;

    if (voice.isAvailable()) {
        // never taken today
    } else {
        _ = voice.require() catch |err| switch (err) {
            error.UnsupportedVoice => {}, // disable the feature
        };
    }
}

pub fn main() void {}
