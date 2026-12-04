//! Protocol model exports. Introduced batch by batch as contracts are reviewed.

const std = @import("std");

pub const shared = @import("shared.zig");
pub const users = @import("users.zig");
pub const guilds = @import("guilds.zig");
pub const invites = @import("invites.zig");
pub const automod = @import("automod.zig");
pub const applications = @import("applications.zig");
pub const channels = @import("channels.zig");
pub const commands = @import("commands.zig");
pub const components = @import("components.zig");
pub const interactions = @import("interactions.zig");
pub const messages = @import("messages.zig");
pub const monetization = @import("monetization.zig");
pub const resources = @import("resources.zig");
pub const social = @import("social.zig");
pub const voice_control = @import("voice_control.zig");
pub const webhooks = @import("webhooks.zig");

test {
    std.testing.refAllDecls(@This());
}
