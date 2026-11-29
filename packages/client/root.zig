//! Thin client facade.

pub const client = @import("client.zig");

pub const Client = client.Client;
pub const Options = client.Options;
pub const GatewayOptions = client.GatewayOptions;
pub const Callback = client.Callback;
pub const PumpResult = client.PumpResult;
