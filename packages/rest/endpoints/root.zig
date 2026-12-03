//! REST endpoint request builders.

const std = @import("std");

pub const applications = @import("applications.zig");
pub const audit = @import("audit.zig");
pub const automod = @import("automod.zig");
pub const bans = @import("bans.zig");
pub const channels = @import("channels.zig");
pub const commands = @import("commands.zig");
pub const discovery = @import("discovery.zig");
pub const emoji = @import("emoji.zig");
pub const entitlements = @import("entitlements.zig");
pub const guilds = @import("guilds.zig");
pub const identities = @import("identities.zig");
pub const interactions = @import("interactions.zig");
pub const invites = @import("invites.zig");
pub const lobbies = @import("lobbies.zig");
pub const members = @import("members.zig");
pub const messages = @import("messages.zig");
pub const oauth = @import("oauth.zig");
pub const partner = @import("partner.zig");
pub const permissions = @import("permissions.zig");
pub const pins = @import("pins.zig");
pub const polls = @import("polls.zig");
pub const reactions = @import("reactions.zig");
pub const roles = @import("roles.zig");
pub const role_connections = @import("role_connections.zig");
pub const scheduled = @import("scheduled.zig");
pub const skus = @import("skus.zig");
pub const soundboard = @import("soundboard.zig");
pub const stages = @import("stages.zig");
pub const stickers = @import("stickers.zig");
pub const subscriptions = @import("subscriptions.zig");
pub const templates = @import("templates.zig");
pub const threads = @import("threads.zig");
pub const users = @import("users.zig");
pub const voice = @import("voice.zig");
pub const webhooks = @import("webhooks.zig");

test {
    std.testing.refAllDecls(@This());
}
