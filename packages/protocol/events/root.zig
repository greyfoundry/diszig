//! Protocol event models.

const std = @import("std");

pub const channels = @import("channels.zig");
pub const commands = @import("commands.zig");
pub const guilds = @import("guilds.zig");
pub const integrations = @import("integrations.zig");
pub const interactions = @import("interactions.zig");
pub const invites = @import("invites.zig");
pub const members = @import("members.zig");
pub const messages = @import("messages.zig");
pub const roles = @import("roles.zig");
pub const shared = @import("shared.zig");
pub const threads = @import("threads.zig");
pub const reactions = @import("reactions.zig");
pub const polls = @import("polls.zig");
pub const session = @import("session.zig");
pub const users = @import("users.zig");
pub const webhooks = @import("webhooks.zig");
pub const scheduled = @import("scheduled.zig");
pub const soundboard = @import("soundboard.zig");
pub const moderation = @import("moderation.zig");
pub const monetization = @import("monetization.zig");
pub const voice = @import("voice.zig");
pub const guild_updates = @import("guild_updates.zig");

test {
    std.testing.refAllDecls(@This());
}
