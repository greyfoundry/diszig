//! Gateway framing, compression, sessions, heartbeats, recovery and typed events.
//! Low-level sessions keep reconnect scheduling with their caller; the client
//! facade offers an optional managed recovery loop.

const std = @import("std");

pub const compression = @import("compression.zig");
pub const dispatch = @import("dispatch.zig");
pub const events = @import("events/root.zig");
pub const heartbeat = @import("heartbeat.zig");
pub const recovery = @import("recovery.zig");
pub const send = @import("send.zig");
pub const session = @import("session.zig");
pub const transport = @import("transport.zig");

pub const Compression = compression.Mode;
pub const Inflater = compression.Inflater;
pub const Connection = transport.Connection;
pub const Message = transport.Message;
pub const Url = transport.Url;
pub const Heartbeat = heartbeat.Heartbeat;
pub const Session = session.Session;
pub const Recovery = recovery.Recovery;
pub const Decision = recovery.Decision;
pub const SessionState = recovery.SessionState;
pub const Identify = recovery.Identify;
pub const DispatchQueue = dispatch.Queue;
pub const DispatchEvent = dispatch.Event;
pub const SendLimiter = send.SendLimiter;

test {
    std.testing.refAllDecls(@This());
}
