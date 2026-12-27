//! Website link-preview JSON, not a message rich embed. All slices are
//! borrowed until writeJson returns. Serve the result as linked JSON; HTML
//! escaping for an inline script is the website's responsibility and changes
//! the encoded byte count (which must remain at most 3000 bytes).
const std = @import("std");
const v2 = @import("components/v2.zig");
const legacy = @import("components/legacy.zig");

pub const Error = v2.ValidationError || error{ UnsupportedComponent, LinkStyleRequired, PayloadTooLarge };
pub const max_payload_bytes = 3000;

pub const ComponentEmbed = struct {
    component: v2.Container,

    pub fn validate(self: ComponentEmbed) Error!void {
        try v2.validateComponents(&.{.{ .container = self.component }});
        var gallery_items: usize = 0;
        for (self.component.components) |child| try validateChild(child, &gallery_items);
    }

    /// Stages bounded JSON before writing, so oversized/invalid payloads never
    /// emit a prefix. Output writer errors may still leave a partial write.
    pub fn writeJson(self: ComponentEmbed, writer: *std.Io.Writer) !void {
        try self.validate();
        var buffer: [max_payload_bytes]u8 = undefined;
        var staged = std.Io.Writer.fixed(&buffer);
        staged.writeAll("{\"component\":") catch return error.PayloadTooLarge;
        self.component.writeJson(&staged) catch |err| switch (err) {
            error.WriteFailed => return error.PayloadTooLarge,
            else => return err,
        };
        staged.writeByte('}') catch return error.PayloadTooLarge;
        try writer.writeAll(staged.buffered());
    }
};

fn media(url: []const u8) Error!void {
    const uri = std.Uri.parse(url) catch return error.InvalidUrl;
    if (uri.host == null or uri.user != null or uri.password != null) return error.InvalidUrl;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "https") and !std.ascii.eqlIgnoreCase(uri.scheme, "http")) return error.InvalidUrl;
}

fn button(value: legacy.Button) Error!void {
    if (value.style != .link) return error.LinkStyleRequired;
}

fn menu(value: legacy.OverflowMenu) Error!void {
    for (value.groups) |group| for (group.components) |item| {
        if (item.style != .link) return error.LinkStyleRequired;
    };
}

fn row(value: legacy.ActionRow) Error!void {
    switch (value) {
        .select => return error.UnsupportedComponent,
        .buttons => |items| for (items) |item| try button(item),
        .mixed => |items| for (items) |item| switch (item) {
            .button => |value_button| try button(value_button),
            .overflow_menu => |value_menu| try menu(value_menu),
        },
    }
}

fn validateChild(child: v2.Child, gallery_items: *usize) Error!void {
    switch (child) {
        .collapsible => |value| {
            for (value.items) |item| for (item.components) |nested| switch (nested) {
                inline else => |leaf| try validateLeaf(leaf, gallery_items),
            };
        },
        inline else => |leaf| try validateLeaf(leaf, gallery_items),
    }
}

fn validateLeaf(value: anytype, gallery_items: *usize) Error!void {
    const T = @TypeOf(value);
    if (T == v2.File) return error.UnsupportedComponent;
    if (T == legacy.ActionRow) try row(value);
    if (T == v2.MediaGallery) {
        gallery_items.* += value.items.len;
        if (gallery_items.* > 10) return error.TooManyGalleryItems;
        for (value.items) |item| try media(item.media.url);
    }
    if (T == v2.Section) {
        switch (value.accessory) {
            .button => |value_button| try button(value_button),
            .overflow_menu => |value_menu| try menu(value_menu),
            .thumbnail => |thumbnail| try media(thumbnail.media.url),
        }
    }
}

test "website payload has one root container and supports link menus" {
    const payload = ComponentEmbed{ .component = .{ .components = &.{
        .{ .text = .{ .content = "Release notes" } },
        .{ .action_row = .{ .mixed = &.{.{ .overflow_menu = .{ .groups = &.{.{ .components = &.{.{
            .label = "Read",
            .style = .link,
            .url = "https://example.com/notes",
        }} }} } }} } },
    } } };
    var buffer: [3000]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try payload.writeJson(&writer);
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, writer.buffered(), .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 1), parsed.value.object.count());
    try std.testing.expectEqual(@as(i64, 17), parsed.value.object.get("component").?.object.get("type").?.integer);
}

test "website context rejects interactive buttons files and non HTTP media" {
    const interactive = ComponentEmbed{ .component = .{ .components = &.{.{ .action_row = .{ .buttons = &.{.{ .style = .primary, .label = "Run", .custom_id = "run" }} } }} } };
    try std.testing.expectError(error.LinkStyleRequired, interactive.validate());
    const file = ComponentEmbed{ .component = .{ .components = &.{.{ .file = .{ .file = .{ .url = "attachment://x" } } }} } };
    try std.testing.expectError(error.UnsupportedComponent, file.validate());
    const gallery = ComponentEmbed{ .component = .{ .components = &.{.{ .gallery = .{ .items = &.{.{ .media = .{ .url = "attachment://x" } }} } }} } };
    try std.testing.expectError(error.InvalidUrl, gallery.validate());
}

test "website gallery budget is global and encoded payload is bounded" {
    const items: [6]v2.GalleryItem = @splat(.{ .media = .{ .url = "https://example.com/x.png" } });
    const galleries = ComponentEmbed{ .component = .{ .components = &.{
        .{ .gallery = .{ .items = &items } }, .{ .gallery = .{ .items = &items } },
    } } };
    try std.testing.expectError(error.TooManyGalleryItems, galleries.validate());
    const large: [2990]u8 = @splat('x');
    const oversized = ComponentEmbed{ .component = .{ .components = &.{.{ .text = .{ .content = &large } }} } };
    var buffer: [4000]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try std.testing.expectError(error.PayloadTooLarge, oversized.writeJson(&writer));
    try std.testing.expectEqual(@as(usize, 0), writer.buffered().len);
}

test "website payload enforces complete component count and exact encoded byte limit" {
    const children: [40]v2.Child = @splat(.{ .text = .{ .content = "x" } });
    try std.testing.expectError(error.TooManyComponents, (ComponentEmbed{ .component = .{ .components = &children } }).validate());
    try (ComponentEmbed{ .component = .{ .components = children[0..39] } }).validate();
    var buffer: [4000]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try (ComponentEmbed{ .component = .{ .components = children[0..1] } }).writeJson(&writer);
    const overhead = writer.buffered().len - 1;
    const text: [3000]u8 = @splat('x');
    writer = std.Io.Writer.fixed(&buffer);
    try (ComponentEmbed{ .component = .{ .components = &.{.{ .text = .{ .content = text[0 .. 3000 - overhead] } }} } }).writeJson(&writer);
    try std.testing.expectEqual(@as(usize, 3000), writer.buffered().len);
    writer = std.Io.Writer.fixed(&buffer);
    try std.testing.expectError(error.PayloadTooLarge, (ComponentEmbed{ .component = .{ .components = &.{.{ .text = .{ .content = text[0 .. 3001 - overhead] } }} } }).writeJson(&writer));
    try std.testing.expectEqual(@as(usize, 0), writer.buffered().len);
    const escapes: [1600]u8 = @splat('\n');
    try std.testing.expectError(error.PayloadTooLarge, (ComponentEmbed{ .component = .{ .components = &.{.{ .text = .{ .content = &escapes } }} } }).writeJson(&writer));
}

test "website context rejects interactive menu actions and selects" {
    const menu_payload = ComponentEmbed{ .component = .{ .components = &.{.{ .section = .{
        .components = &.{.{ .content = "Actions" }},
        .accessory = .{ .overflow_menu = .{ .groups = &.{.{ .components = &.{.{ .label = "Run", .custom_id = "run" }} }} } },
    } }} } };
    try std.testing.expectError(error.LinkStyleRequired, menu_payload.validate());
}
