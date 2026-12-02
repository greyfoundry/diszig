//! PCM source/sink adapters and the bounded media pipeline.
//!
//! These tests use pipes, temporary files and deterministic fake codecs. They
//! never open an audio device or a socket.

const std = @import("std");
const diszig = @import("diszig");
const audio = diszig.voice.audio;
const audio_io = diszig.voice.audio_io;

const frame_values = audio.frame_samples * audio.channels;

fn pattern(index: usize) i16 {
    return @intCast(@as(i32, @intCast(index % 512)) - 256);
}

const TestSource = struct {
    reads: usize = 0,
    closes: usize = 0,
    short: bool = false,

    fn readVtable(context: *anyopaque, pcm: []i16) anyerror!void {
        const self: *TestSource = @ptrCast(@alignCast(context));
        self.reads += 1;
        if (self.short) return error.ShortFrame;
        for (pcm, 0..) |*sample, index| sample.* = pattern(index);
    }

    fn closeVtable(context: *anyopaque) void {
        const self: *TestSource = @ptrCast(@alignCast(context));
        self.closes += 1;
    }

    fn source(self: *TestSource) audio_io.Source {
        return .{ .context = self, .readFn = readVtable, .closeFn = closeVtable };
    }
};

const TestEncoder = struct {
    calls: usize = 0,
    fail_next: bool = false,

    fn encodeVtable(context: *anyopaque, pcm: []const i16, out: []u8) anyerror![]const u8 {
        const self: *TestEncoder = @ptrCast(@alignCast(context));
        self.calls += 1;
        if (self.fail_next) {
            self.fail_next = false;
            return error.OutOfMemory;
        }
        out[0] = @truncate(@as(u16, @bitCast(pcm[0])));
        return out[0..1];
    }

    fn encoder(self: *TestEncoder) audio.Encoder {
        return .{ .context = self, .encodeFn = encodeVtable };
    }
};

const TestDecoder = struct {
    calls: usize = 0,
    fail_next: bool = false,

    fn decodeVtable(context: *anyopaque, packet: []const u8, pcm: []i16) anyerror![]const i16 {
        const self: *TestDecoder = @ptrCast(@alignCast(context));
        self.calls += 1;
        if (self.fail_next) {
            self.fail_next = false;
            return error.InvalidPacket;
        }
        _ = packet;
        for (pcm, 0..) |*sample, index| sample.* = pattern(index);
        return pcm;
    }

    fn decoder(self: *TestDecoder) audio.Decoder {
        return .{ .context = self, .decodeFn = decodeVtable };
    }
};

const TestSink = struct {
    frames: usize = 0,
    closes: usize = 0,
    fail_next: bool = false,

    fn writeVtable(context: *anyopaque, pcm: []const i16) anyerror!void {
        const self: *TestSink = @ptrCast(@alignCast(context));
        if (self.fail_next) {
            self.fail_next = false;
            return error.DeviceBusy;
        }
        if (pcm.len != frame_values) return error.InvalidFrame;
        self.frames += 1;
    }

    fn closeVtable(context: *anyopaque) void {
        const self: *TestSink = @ptrCast(@alignCast(context));
        self.closes += 1;
    }

    fn sink(self: *TestSink) audio_io.Sink {
        return .{ .context = self, .writeFn = writeVtable, .closeFn = closeVtable };
    }
};

test "capture paces, starts silent and reads one frame per interval" {
    var source = TestSource{};
    var codec = TestEncoder{};
    var capture = audio_io.Capture.init(source.source(), codec.encoder(), 0);
    defer capture.deinit();

    var packet_buffer: [audio.max_packet_bytes]u8 = undefined;
    try std.testing.expect(!capture.isSpeaking());
    try std.testing.expectEqual(@as(?[]const u8, null), try capture.step(0, &packet_buffer));
    try std.testing.expectEqual(@as(usize, 0), source.reads);

    capture.setSpeaking(.{ .microphone = true });
    const first = (try capture.step(0, &packet_buffer)).?;
    try std.testing.expectEqual(@as(usize, 1), first.len);
    try std.testing.expectEqual(@as(usize, 1), source.reads);
    try std.testing.expectEqual(@as(u64, 1), capture.send.frames_sent);

    // The pacer suppresses early frames without touching the source.
    try std.testing.expectEqual(@as(?[]const u8, null), try capture.step(5, &packet_buffer));
    try std.testing.expectEqual(@as(usize, 1), source.reads);

    // Silence is explicit and also skips the source.
    capture.silence();
    try std.testing.expect(!capture.isSpeaking());
    try std.testing.expectEqual(@as(?[]const u8, null), try capture.step(20, &packet_buffer));
    try std.testing.expectEqual(@as(usize, 1), source.reads);
}

test "codec failure is typed and the capture stays usable" {
    var source = TestSource{};
    var codec = TestEncoder{};
    var capture = audio_io.Capture.init(source.source(), codec.encoder(), 0);
    defer capture.deinit();
    capture.setSpeaking(.{ .microphone = true });

    var packet_buffer: [audio.max_packet_bytes]u8 = undefined;
    codec.fail_next = true;
    try std.testing.expectError(error.EncoderFailed, capture.step(0, &packet_buffer));
    const packet = (try capture.step(20, &packet_buffer)).?;
    try std.testing.expectEqual(@as(usize, 2), codec.calls);
    try std.testing.expectEqual(@as(usize, 2), source.reads);
    try std.testing.expectEqual(@as(usize, 1), packet.len);
    try std.testing.expectEqual(@as(u64, 1), capture.send.frames_sent);
}

test "a partial frame never reaches the codec and cancel cleans up once" {
    var source = TestSource{ .short = true };
    var codec = TestEncoder{};
    var capture = audio_io.Capture.init(source.source(), codec.encoder(), 0);

    var packet_buffer: [audio.max_packet_bytes]u8 = undefined;
    capture.setSpeaking(.{ .microphone = true });
    try std.testing.expectError(error.ShortFrame, capture.step(0, &packet_buffer));
    try std.testing.expectEqual(@as(usize, 0), codec.calls);

    capture.cancel();
    try std.testing.expectError(error.Cancelled, capture.step(20, &packet_buffer));
    try std.testing.expectEqual(@as(usize, 0), codec.calls);
    try std.testing.expectEqual(@as(usize, 1), source.closes);

    capture.deinit();
    capture.deinit();
    try std.testing.expectEqual(@as(usize, 1), source.closes);
}

test "receive is disabled until the application grants consent" {
    var sink = TestSink{};
    var decoder = TestDecoder{};
    var playback = try audio_io.Playback.init(decoder.decoder(), sink.sink(), 2, 0);
    defer playback.deinit();

    var pcm: [frame_values]i16 = @splat(0);
    try std.testing.expect(!playback.hasConsent());
    try std.testing.expectError(error.ConsentRequired, playback.push(1, &.{1}, 0));
    try std.testing.expectError(error.ConsentRequired, playback.step(0, &pcm));
    try std.testing.expectEqual(@as(usize, 0), decoder.calls);
    try std.testing.expectEqual(@as(usize, 0), sink.frames);

    try playback.grantConsent();
    try std.testing.expect(playback.hasConsent());
    try playback.push(1, &.{1}, 0);
    try std.testing.expect(try playback.step(0, &pcm));
    try std.testing.expectEqual(@as(usize, 1), decoder.calls);
    try std.testing.expectEqual(@as(usize, 1), sink.frames);
    try std.testing.expectEqual(@as(i16, pattern(0)), pcm[0]);
    try std.testing.expect(!try playback.step(0, &pcm));

    playback.cancel();
    try std.testing.expect(!playback.hasConsent());
    try std.testing.expectError(error.Cancelled, playback.grantConsent());
    try std.testing.expectError(error.Cancelled, playback.step(0, &pcm));
    try std.testing.expectEqual(@as(usize, 1), sink.closes);
    playback.deinit();
    try std.testing.expectEqual(@as(usize, 1), sink.closes);
}

test "decode and sink failures are typed and the playback stays usable" {
    var sink = TestSink{};
    var decoder = TestDecoder{};
    var playback = try audio_io.Playback.init(decoder.decoder(), sink.sink(), 4, 0);
    defer playback.deinit();
    try playback.grantConsent();

    var pcm: [frame_values]i16 = @splat(0);
    decoder.fail_next = true;
    try playback.push(1, &.{1}, 0);
    try std.testing.expectError(error.DecoderFailed, playback.step(0, &pcm));
    try playback.push(2, &.{2}, 0);
    try std.testing.expect(try playback.step(0, &pcm));
    try std.testing.expectEqual(@as(usize, 1), sink.frames);

    sink.fail_next = true;
    try playback.push(3, &.{3}, 0);
    try std.testing.expectError(error.SinkFailed, playback.step(0, &pcm));
    try playback.push(4, &.{4}, 0);
    try std.testing.expect(try playback.step(0, &pcm));
    try std.testing.expectEqual(@as(usize, 2), sink.frames);
    try std.testing.expectEqual(@as(u64, 2), playback.frames_written);
}

test "file sink and source round-trip exact 20 ms frames" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const io = std.testing.io;
    const name = "voice-frame.pcm";
    var frame: [frame_values]i16 = undefined;
    for (&frame, 0..) |*sample, index| sample.* = pattern(index);

    const sink_file = try tmp.dir.createFile(io, name, .{});
    var file_sink = audio_io.FileSink.init(io, sink_file, true);
    const sink = file_sink.sink();
    try sink.writeFrame(&frame);
    sink.close();

    const source_file = try tmp.dir.openFile(io, name, .{});
    var file_source = audio_io.FileSource.init(io, source_file, true);
    const source = file_source.source();
    var readback: [frame_values]i16 = @splat(0);
    try source.readFrame(&readback);
    try std.testing.expectEqualSlices(i16, &frame, &readback);
    // A frame boundary is required: the file has no second frame.
    try std.testing.expectError(error.ShortFrame, source.readFrame(&readback));
    source.close();
    source.close();
}

test "bounded frame queue rejects overflow and can drop the oldest" {
    var queue = try audio_io.FrameQueue.init(2);
    var first: [audio_io.frame_bytes]u8 = @splat(0x11);
    var second: [audio_io.frame_bytes]u8 = @splat(0x22);
    var third: [audio_io.frame_bytes]u8 = @splat(0x33);

    try queue.push(&first);
    try queue.push(&second);
    try std.testing.expect(queue.isFull());
    try std.testing.expectError(error.QueueFull, queue.push(&third));
    try std.testing.expectEqual(@as(usize, 2), queue.len());

    // A slow consumer can opt into the bounded drop-oldest policy.
    try std.testing.expect(try queue.pushDropOldest(&third));
    try std.testing.expectEqual(@as(usize, 2), queue.len());
    const remaining_second = queue.pop().?;
    const remaining_third = queue.pop().?;
    try std.testing.expectEqual(@as(u8, 0x22), remaining_second[0]);
    try std.testing.expectEqual(@as(u8, 0x33), remaining_third[0]);
    try std.testing.expectEqual(@as(?[]const u8, null), queue.pop());

    try std.testing.expectError(error.InvalidFrame, audio_io.FrameQueue.init(0));
    try std.testing.expectError(error.InvalidFrame, audio_io.FrameQueue.init(audio_io.max_queue_frames + 1));
}

test "missing Opus is an explicit typed error with guidance" {
    var codec = TestEncoder{};
    var decoder = TestDecoder{};
    try std.testing.expectError(error.MissingCodec, audio_io.requireCodecs(null, null));
    try std.testing.expectError(error.MissingCodec, audio_io.requireCodecs(codec.encoder(), null));
    try std.testing.expectError(error.MissingCodec, audio_io.requireCodecs(null, decoder.decoder()));
    try audio_io.requireCodecs(codec.encoder(), decoder.decoder());
    try std.testing.expect(std.mem.indexOf(u8, audio_io.missing_codec_detail, "Opus") != null);
    try std.testing.expect(std.mem.indexOf(u8, audio_io.missing_codec_detail, "-Dopus-dir") != null);
}
