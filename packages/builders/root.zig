//! Message, embed, mention and attachment builders.

const std = @import("std");

pub const embed = @import("embed.zig");
pub const component_embed = @import("component_embed.zig");
pub const format = @import("format.zig");
pub const legacy = @import("components/legacy.zig");
pub const message = @import("message.zig");
pub const modal = @import("components/modal.zig");
pub const v2 = @import("components/v2.zig");

pub const Embed = embed.Embed;
pub const ComponentEmbed = component_embed.ComponentEmbed;
pub const Message = message.Message;
pub const Mention = message.Mention;
pub const AllowedMentions = message.AllowedMentions;
pub const Attachment = message.Attachment;

test {
    std.testing.refAllDecls(@This());
}
