//! Explicit PCM capture/playback adapters for the bounded media pipeline.
//!
//! The application supplies the audio source and sink. This module ships file
//! and pipe adapters only: it never opens an audio device, never reads a
//! microphone on its own and never records. Raw PCM is 48 kHz stereo signed
//! 16-bit, interleaved, exactly one 20 ms frame per operation (3840 bytes or
//! 1920 samples). Files and pipes store little-endian samples; the in-memory
//! pipeline always uses native `i16`.
//!
//! Capture feeds the existing pacer, speaking/silence policy and codec vtable
//! from `audio.zig`. Playback requires an explicit `grantConsent()` before it
//! accepts or decodes anything; the default is disabled. Encoding, decoding,
//! source and sink failures are typed and leave the control path untouched.
//! Queues are fixed-capacity; a slow consumer either receives `QueueFull` or
//! opts into the documented drop-oldest policy. A build without a native codec
//! reports `error.MissingCodec` from `requireCodecs`, with guidance in
//! `missing_codec_detail`.

const std = @import("std");
const builtin = @import("builtin");
const audio = @import("audio.zig");

pub const Error = error{
    InvalidFrame,
    QueueFull,
    Duplicate,
    Cancelled,
    ConsentRequired,
    ShortFrame,
    SourceFailed,
    SinkFailed,
    EncoderFailed,
    DecoderFailed,
    MissingCodec,
};

pub const frame_bytes = audio.frame_bytes;
pub const frame_values = audio.frame_samples * audio.channels;

/// Detail for `error.MissingCodec`. The default build links no codec at all.
pub const missing_codec_detail =
    "no Opus codec is linked: the default build has no native audio dependency. " ++
    "Pass an audio.Encoder and audio.Decoder (for example from packages/voice/opus.zig, " ++
    "built with -Dopus-dir) before capturing or playing audio.";

/// Explicit gate for callers that assume a native codec is present.
pub fn requireCodecs(encoder: ?audio.Encoder, decoder: ?audio.Decoder) Error!void {
    if (encoder == null or decoder == null) return error.MissingCodec;
}

/// A caller-owned PCM frame source. `readFn` must fill exactly one 20 ms frame
/// or return an error; it must not return partial audio. The adapter struct
/// must not move while the vtable is in use.
pub const Source = struct {
    context: *anyopaque,
    readFn: *const fn (context: *anyopaque, pcm: []i16) anyerror!void,
    closeFn: ?*const fn (context: *anyopaque) void = null,

    pub fn readFrame(self: Source, pcm: []i16) Error!void {
        if (pcm.len != frame_values) return error.InvalidFrame;
        self.readFn(self.context, pcm) catch |err| return switch (err) {
            error.InvalidFrame => error.InvalidFrame,
            error.Cancelled => error.Cancelled,
            error.ShortFrame => error.ShortFrame,
            else => error.SourceFailed,
        };
    }

    /// Releases the underlying resource. Adapters must make this idempotent.
    pub fn close(self: Source) void {
        if (self.closeFn) |close_fn| close_fn(self.context);
    }
};

/// A caller-owned PCM frame sink. `writeFn` receives exactly one 20 ms frame.
pub const Sink = struct {
    context: *anyopaque,
    writeFn: *const fn (context: *anyopaque, pcm: []const i16) anyerror!void,
    closeFn: ?*const fn (context: *anyopaque) void = null,

    pub fn writeFrame(self: Sink, pcm: []const i16) Error!void {
        if (pcm.len != frame_values) return error.InvalidFrame;
        self.writeFn(self.context, pcm) catch |err| return switch (err) {
            error.InvalidFrame => error.InvalidFrame,
            error.Cancelled => error.Cancelled,
            else => error.SinkFailed,
        };
    }

    pub fn close(self: Sink) void {
        if (self.closeFn) |close_fn| close_fn(self.context);
    }
};

/// Capture side: source -> pacer/speaking -> encoder. The application opts into
/// sending by calling `setSpeaking`; the default is explicit silence, which
/// never reads the source. Cancellation closes the source once and makes every
/// later step return `error.Cancelled`.
pub const Capture = struct {
    source: Source,
    encoder: audio.Encoder,
    send: audio.SendPipeline,
    pcm: [frame_values]i16 = @splat(0),
    source_closed: bool = false,
    frames_read: u64 = 0,

    pub fn init(source: Source, encoder: audio.Encoder, now_ms: u64) Capture {
        return .{
            .source = source,
            .encoder = encoder,
            .send = audio.SendPipeline.init(now_ms),
        };
    }

    pub fn setSpeaking(self: *Capture, flags: audio.SpeakingFlags) void {
        self.send.setSpeaking(flags);
    }

    /// Explicit silence: no packet is produced and the source is not read.
    pub fn silence(self: *Capture) void {
        self.send.setSpeaking(.{});
    }

    pub fn isSpeaking(self: *const Capture) bool {
        return self.send.speaking.canSend();
    }

    pub fn cancel(self: *Capture) void {
        self.send.cancel();
        self.closeSource();
    }

    pub fn deinit(self: *Capture) void {
        self.closeSource();
    }

    fn closeSource(self: *Capture) void {
        if (self.source_closed) return;
        self.source_closed = true;
        self.source.close();
    }

    /// Reads one PCM frame and encodes it when the pacer allows. Silence and
    /// pacing return null without touching the source. A source or codec
    /// failure is typed and the capture stays usable (the failed frame is
    /// consumed, not replayed).
    pub fn step(self: *Capture, now_ms: u64, out: []u8) Error!?[]const u8 {
        if (self.send.cancelled) return error.Cancelled;
        if (!self.send.speaking.canSend()) return null;
        if (!self.send.pacer.ready(now_ms)) return null;
        try self.source.readFrame(&self.pcm);
        self.frames_read += 1;
        return try self.send.encodeFrame(self.encoder, &self.pcm, out);
    }
};

/// Playback side: consent -> jitter buffer -> decoder -> sink. Consent is
/// denied until the application calls `grantConsent`; there is no default
/// recording or hidden receive path. Cancellation drops jitter state and closes
/// the sink once.
pub const Playback = struct {
    decoder: audio.Decoder,
    sink: Sink,
    jitter_capacity: usize,
    jitter_delay_ms: u32,
    consent: audio.ReceiveConsent = .denied,
    receive: ?audio.ReceivePipeline = null,
    sink_closed: bool = false,
    cancelled: bool = false,
    frames_written: u64 = 0,

    pub fn init(
        decoder: audio.Decoder,
        sink: Sink,
        jitter_capacity: usize,
        jitter_delay_ms: u32,
    ) Error!Playback {
        if (jitter_capacity == 0 or jitter_capacity > audio.max_jitter_capacity) {
            return error.InvalidFrame;
        }
        return .{
            .decoder = decoder,
            .sink = sink,
            .jitter_capacity = jitter_capacity,
            .jitter_delay_ms = jitter_delay_ms,
        };
    }

    /// The only path that enables receive. Repeated calls keep one pipeline.
    pub fn grantConsent(self: *Playback) Error!void {
        if (self.cancelled) return error.Cancelled;
        if (self.receive != null) return;
        self.receive = try audio.ReceivePipeline.init(
            .granted,
            self.decoder,
            self.jitter_capacity,
            self.jitter_delay_ms,
        );
        self.consent = .granted;
    }

    pub fn hasConsent(self: *const Playback) bool {
        return self.consent == .granted;
    }

    pub fn cancel(self: *Playback) void {
        self.cancelled = true;
        self.consent = .denied;
        self.receive = null;
        self.closeSink();
    }

    pub fn deinit(self: *Playback) void {
        self.closeSink();
    }

    fn closeSink(self: *Playback) void {
        if (self.sink_closed) return;
        self.sink_closed = true;
        self.sink.close();
    }

    pub fn push(self: *Playback, sequence: u16, packet: []const u8, now_ms: u64) Error!void {
        if (self.cancelled) return error.Cancelled;
        const receive = if (self.receive) |*pipeline| pipeline else return error.ConsentRequired;
        receive.push(sequence, packet, now_ms) catch |err| return switch (err) {
            error.ConsentRequired => error.ConsentRequired,
            error.InvalidFrame => error.InvalidFrame,
            error.Duplicate => error.Duplicate,
        };
    }

    /// Decodes the next in-order packet into `pcm` and writes exactly one frame
    /// to the sink. Returns false while the jitter buffer has nothing due.
    /// Decode and sink failures are typed and the pipeline stays usable.
    pub fn step(self: *Playback, now_ms: u64, pcm: []i16) Error!bool {
        if (self.cancelled) return error.Cancelled;
        const receive = if (self.receive) |*pipeline| pipeline else return error.ConsentRequired;
        if (pcm.len != frame_values) return error.InvalidFrame;
        const maybe = receive.step(pcm, now_ms) catch |err| return switch (err) {
            error.ConsentRequired => error.ConsentRequired,
            error.InvalidFrame => error.InvalidFrame,
            error.DecoderFailed => error.DecoderFailed,
        };
        const decoded = maybe orelse return false;
        if (decoded.len != frame_values) return error.InvalidFrame;
        try self.sink.writeFrame(decoded);
        self.frames_written += 1;
        return true;
    }
};

/// Fixed-capacity PCM hand-off. `push` reports `QueueFull`; `pushDropOldest`
/// keeps memory bounded by overwriting the oldest whole frame and returning
/// true. Slices returned by `pop` are valid until the next push.
pub const max_queue_frames: usize = 8;

pub const FrameQueue = struct {
    capacity: usize,
    frames: [max_queue_frames][frame_bytes]u8 = undefined,
    head: usize = 0,
    count: usize = 0,

    pub fn init(capacity: usize) Error!FrameQueue {
        if (capacity == 0 or capacity > max_queue_frames) return error.InvalidFrame;
        return .{ .capacity = capacity };
    }

    pub fn len(self: *const FrameQueue) usize {
        return self.count;
    }

    pub fn isFull(self: *const FrameQueue) bool {
        return self.count == self.capacity;
    }

    pub fn push(self: *FrameQueue, frame: []const u8) Error!void {
        if (frame.len != frame_bytes) return error.InvalidFrame;
        if (self.isFull()) return error.QueueFull;
        const index = (self.head + self.count) % self.capacity;
        @memcpy(self.frames[index][0..], frame);
        self.count += 1;
    }

    /// Bounded policy for a slow consumer: the newest frame wins. Returns true
    /// when an older frame was discarded.
    pub fn pushDropOldest(self: *FrameQueue, frame: []const u8) Error!bool {
        if (frame.len != frame_bytes) return error.InvalidFrame;
        var dropped = false;
        if (self.isFull()) {
            self.head = (self.head + 1) % self.capacity;
            self.count -= 1;
            dropped = true;
        }
        const index = (self.head + self.count) % self.capacity;
        @memcpy(self.frames[index][0..], frame);
        self.count += 1;
        return dropped;
    }

    pub fn pop(self: *FrameQueue) ?[]const u8 {
        if (self.count == 0) return null;
        const index = self.head;
        self.head = (self.head + 1) % self.capacity;
        self.count -= 1;
        return self.frames[index][0..];
    }
};

/// Raw PCM file or pipe source. Little-endian on disk, native in memory.
pub const FileSource = struct {
    io: std.Io,
    file: std.Io.File,
    owned: bool = true,
    closed: bool = false,

    pub fn open(io: std.Io, path: []const u8) !FileSource {
        return .{
            .io = io,
            .file = try std.Io.Dir.cwd().openFile(io, path, .{}),
        };
    }

    pub fn init(io: std.Io, file: std.Io.File, owned: bool) FileSource {
        return .{ .io = io, .file = file, .owned = owned };
    }

    /// Standard input as a pipe source. Not owned, so `close` leaves it open.
    pub fn stdin(io: std.Io) FileSource {
        return .{ .io = io, .file = std.Io.File.stdin(), .owned = false };
    }

    pub fn source(self: *FileSource) Source {
        return .{ .context = self, .readFn = readVtable, .closeFn = closeVtable };
    }

    pub fn close(self: *FileSource) void {
        if (self.closed) return;
        self.closed = true;
        if (self.owned) self.file.close(self.io);
    }

    fn readVtable(context: *anyopaque, pcm: []i16) anyerror!void {
        const self: *FileSource = @ptrCast(@alignCast(context));
        if (self.closed) return error.Cancelled;
        var raw: [frame_bytes]u8 = undefined;
        var offset: usize = 0;
        while (offset < raw.len) {
            const written = self.file.readStreaming(self.io, &.{raw[offset..]}) catch |err| switch (err) {
                error.EndOfStream => return error.ShortFrame,
                else => return error.SourceFailed,
            };
            if (written == 0) return error.ShortFrame;
            offset += written;
        }
        @memcpy(std.mem.sliceAsBytes(pcm), &raw);
        if (builtin.cpu.arch.endian() == .big) std.mem.byteSwapAllElements(i16, pcm);
    }

    fn closeVtable(context: *anyopaque) void {
        const self: *FileSource = @ptrCast(@alignCast(context));
        self.close();
    }
};

/// Raw PCM file or pipe sink. Writes little-endian frames.
pub const FileSink = struct {
    io: std.Io,
    file: std.Io.File,
    owned: bool = true,
    closed: bool = false,

    pub fn create(io: std.Io, path: []const u8) !FileSink {
        return .{
            .io = io,
            .file = try std.Io.Dir.cwd().createFile(io, path, .{}),
        };
    }

    pub fn init(io: std.Io, file: std.Io.File, owned: bool) FileSink {
        return .{ .io = io, .file = file, .owned = owned };
    }

    /// Standard output as a pipe sink. Not owned, so `close` leaves it open.
    pub fn stdout(io: std.Io) FileSink {
        return .{ .io = io, .file = std.Io.File.stdout(), .owned = false };
    }

    pub fn sink(self: *FileSink) Sink {
        return .{ .context = self, .writeFn = writeVtable, .closeFn = closeVtable };
    }

    pub fn close(self: *FileSink) void {
        if (self.closed) return;
        self.closed = true;
        if (self.owned) self.file.close(self.io);
    }

    fn writeVtable(context: *anyopaque, pcm: []const i16) anyerror!void {
        const self: *FileSink = @ptrCast(@alignCast(context));
        if (self.closed) return error.Cancelled;
        var samples: [frame_values]i16 = undefined;
        @memcpy(&samples, pcm);
        if (builtin.cpu.arch.endian() == .big) std.mem.byteSwapAllElements(i16, &samples);
        self.file.writeStreamingAll(self.io, std.mem.sliceAsBytes(&samples)) catch return error.SinkFailed;
    }

    fn closeVtable(context: *anyopaque) void {
        const self: *FileSink = @ptrCast(@alignCast(context));
        self.close();
    }
};
