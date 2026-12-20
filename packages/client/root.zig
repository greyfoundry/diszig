//! Thin client facade.

const std = @import("std");

pub const client = @import("client.zig");
pub const cache = @import("cache.zig");
pub const apply = @import("apply.zig");
pub const apply_runner = @import("apply_runner.zig");
pub const collector = @import("collector.zig");
pub const giveaway = @import("giveaway.zig");
pub const giveaway_lifecycle = @import("giveaway_lifecycle.zig");
pub const pagination = @import("pagination.zig");
pub const store = @import("store.zig");
pub const snapshot = @import("snapshot.zig");
pub const queue = @import("queue.zig");
pub const player_audio = @import("player_audio.zig");
pub const uploads = @import("uploads.zig");
pub const transcript = @import("transcript.zig");
pub const commands = @import("commands.zig");
pub const managers = @import("managers.zig");
pub const voice = @import("voice.zig");

pub const Client = client.Client;
pub const Options = client.Options;
pub const GatewayOptions = client.GatewayOptions;
pub const ManagedReconnectOptions = client.ManagedReconnectOptions;
pub const IdentifyGate = client.IdentifyGate;
pub const Callback = client.Callback;
pub const PumpResult = client.PumpResult;
pub const Voice = voice.Voice;
pub const VoiceOptions = voice.Options;
pub const Managers = managers.Managers;
pub const Lookup = cache.Lookup;
pub const Collector = collector.Collector;
pub const CollectorOptions = collector.Options;
pub const Upload = uploads.Upload;
pub const UploadOptions = uploads.Options;
pub const User = managers.User;
pub const Channel = managers.Channel;
pub const Message = managers.Message;
pub const CommandRegistry = commands.Registry;
pub const CommandHandler = commands.Handler;

test {
    std.testing.refAllDecls(@This());
}
