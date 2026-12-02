//! Pipe echo: raw 48 kHz stereo 20 ms PCM frames on stdin run through the
//! capture/playback wiring and come back on stdout.
//!
//! This demonstrates the adapters, pacing, consent gate, bounded jitter buffer
//! and codec vtables with a deterministic stand-in codec. It is not Opus, not a
//! voice connection and not a live audio path: replace the stand-in with the
//! optional `packages/voice/opus.zig` module for real frames. No audio device,
//! microphone or socket is opened. Compile with `zig build examples`.

const std = @import("std");
const diszig = @import("diszig");
const audio = diszig.voice.audio;
const audio_io = diszig.voice.audio_io;

const StandInCodec = struct {
    last: u8 = 0,

    fn encode(context: *anyopaque, pcm: []const i16, out: []u8) anyerror![]const u8 {
        const self: *StandInCodec = @ptrCast(@alignCast(context));
        self.last = @truncate(@as(u16, @bitCast(pcm[0])));
        out[0] = self.last;
        return out[0..1];
    }

    fn decode(context: *anyopaque, packet: []const u8, pcm: []i16) anyerror![]const i16 {
        const self: *StandInCodec = @ptrCast(@alignCast(context));
        self.last = packet[0];
        pcm[0] = self.last;
        return pcm;
    }
};

pub fn main() !void {
    var threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var codec = StandInCodec{};

    var file_source = audio_io.FileSource.stdin(io);
    const source = file_source.source();
    var capture = audio_io.Capture.init(
        source,
        .{ .context = &codec, .encodeFn = StandInCodec.encode },
        0,
    );
    defer capture.deinit();
    // `microphone` is Discord's speaking flag for application-provided input;
    // no device is opened and capture starts silent until this call.
    capture.setSpeaking(.{ .microphone = true });

    var file_sink = audio_io.FileSink.stdout(io);
    const sink = file_sink.sink();
    var playback = try audio_io.Playback.init(
        .{ .context = &codec, .decodeFn = StandInCodec.decode },
        sink,
        4,
        20,
    );
    defer playback.deinit();
    // Receive is disabled by default: no packet is accepted or decoded before
    // the application grants consent.
    try playback.grantConsent();

    var packet_buffer: [audio.max_packet_bytes]u8 = undefined;
    var pcm: [audio.frame_samples * audio.channels]i16 = @splat(0);
    var now: u64 = 0;
    var frames: usize = 0;
    while (frames < 4) : (frames += 1) {
        const packet = capture.step(now, &packet_buffer) catch |err| switch (err) {
            error.ShortFrame, error.SourceFailed => break,
            else => return err,
        } orelse break;
        try playback.push(@intCast(frames + 1), packet, now);
        _ = try playback.step(now, &pcm);
        now += @as(u64, audio.frame_interval_ms);
    }

    std.debug.print(
        "voice echo wiring: {d} frames through source -> capture -> jitter -> playback -> sink\n",
        .{frames},
    );
}
