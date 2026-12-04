//! Application command definitions and permissions.

const std = @import("std");

pub const commands = @import("commands.zig");
pub const access = @import("access.zig");
pub const sync = @import("sync.zig");
pub const http = @import("http.zig");
pub const lifecycle = @import("lifecycle.zig");
pub const webhook_events = @import("webhook_events.zig");

pub const Arguments = access.Arguments;
pub const ArgumentType = access.ArgumentType;

pub const Command = commands.Command;
pub const CommandType = commands.CommandType;
pub const Option = commands.Option;
pub const OptionType = commands.OptionType;
pub const Choice = commands.Choice;
pub const Locale = commands.Locale;
pub const Handler = commands.Handler;
pub const CommandPermission = commands.CommandPermission;
pub const PermissionsPayload = commands.PermissionsPayload;
pub const GuildPermissions = commands.GuildPermissions;

test {
    std.testing.refAllDecls(@This());
}
