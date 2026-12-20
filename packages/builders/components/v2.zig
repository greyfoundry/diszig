//! Components V2 layout: sections, text displays, thumbnails, galleries, files,
//! separators and containers.
//!
//! V2 components require the IS_COMPONENTS_V2 message flag (`1 << 15`), which
//! cannot be removed once set. Legacy content/embeds/stickers/polls are rejected
//! with V2 instead of being stripped or downgraded. Placement is enforced by
//! types where possible (a Section child is only a Text Display; an accessory is
//! a Button, Thumbnail or Overflow Menu) and by validation for counts and media.

const std = @import("std");
const protocol = @import("protocol");
const legacy = @import("legacy.zig");

const Snowflake = protocol.Snowflake;

pub const is_components_v2: u64 = 1 << 15;
pub const max_accent_color: i64 = 0xFF_FF_FF;

pub const Error = error{
    EmptyContent,
    ContentTooLong,
    DescriptionTooLong,
    InvalidUrl,
    InvalidAttachmentReference,
    EmptyGallery,
    TooManyGalleryItems,
    EmptySection,
    TooManySectionChildren,
    EmptyContainer,
    InvalidAccentColor,
    InvalidSpacing,
    V2FlagRequired,
    ForbiddenLegacyContent,
    ImmutableV2,
    InvalidItemCount,
    InvalidItemLabel,
    TooManyComponents,
    DuplicateComponentId,
    DuplicateCustomId,
    InvalidComponentId,
    InvalidPlacement,
};

/// Validation may surface legacy component errors from embedded rows/buttons.
pub const ValidationError = Error || legacy.Error;

pub const Mode = enum { legacy, v2 };

/// V2 components are only valid with the flag. The flag cannot be removed from a
/// message that already has it.
pub fn validateMode(existing: ?Mode, requested: Mode, has_content: bool, embed_count: usize, sticker_count: usize, has_poll: bool) Error!void {
    if (existing == .v2 and requested == .legacy) return error.ImmutableV2;
    if (requested == .v2) {
        if (has_content or embed_count > 0 or sticker_count > 0 or has_poll) {
            return error.ForbiddenLegacyContent;
        }
    }
}

pub fn modeFromFlags(flags: u64) Mode {
    return if ((flags & is_components_v2) != 0) .v2 else .legacy;
}

pub const MediaItem = struct {
    url: []const u8,

    pub fn validate(self: MediaItem) Error!void {
        if (self.url.len == 0 or self.url.len > 2048) return error.InvalidUrl;
        for (self.url) |c| {
            if (c < 0x21 or c == 0x7f) return error.InvalidUrl;
        }
    }

    pub fn validateAttachment(self: MediaItem) Error!void {
        const prefix = "attachment://";
        if (!std.mem.startsWith(u8, self.url, prefix) or self.url.len == prefix.len) {
            return error.InvalidAttachmentReference;
        }
    }

    pub fn writeJson(self: MediaItem, writer: anytype) !void {
        try writer.writeAll("{\"url\":");
        try std.json.Stringify.value(self.url, .{}, writer);
        try writer.writeAll("}");
    }
};

pub const TextDisplay = struct {
    content: []const u8,
    id: ?i64 = null,

    pub fn validate(self: TextDisplay) Error!void {
        if (self.content.len == 0) return error.EmptyContent;
        if (self.content.len > 4000) return error.ContentTooLong;
    }

    pub fn writeJson(self: TextDisplay, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":10");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"content\":");
        try std.json.Stringify.value(self.content, .{}, writer);
        try writer.writeAll("}");
    }
};

pub const Thumbnail = struct {
    media: MediaItem,
    description: ?[]const u8 = null,
    spoiler: ?bool = null,
    id: ?i64 = null,
    size: ?protocol.models.components.ThumbnailSize = null,

    pub fn validate(self: Thumbnail) Error!void {
        try self.media.validate();
        try validateDescription(self.description);
    }

    pub fn writeJson(self: Thumbnail, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":11");
        if (self.size) |size| try writer.print(",\"size\":{d}", .{@backingInt(size)});
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"media\":");
        try self.media.writeJson(writer);
        if (self.description) |description| {
            try writer.writeAll(",\"description\":");
            try std.json.Stringify.value(description, .{}, writer);
        }
        if (self.spoiler) |spoiler| {
            try writer.writeAll(",\"spoiler\":");
            try writer.writeAll(if (spoiler) "true" else "false");
        }
        try writer.writeAll("}");
    }
};

pub const GalleryItem = struct {
    media: MediaItem,
    description: ?[]const u8 = null,
    spoiler: ?bool = null,

    pub fn validate(self: GalleryItem) Error!void {
        try self.media.validate();
        try validateDescription(self.description);
    }
};

pub const MediaGallery = struct {
    items: []const GalleryItem,
    id: ?i64 = null,

    pub fn validate(self: MediaGallery) Error!void {
        if (self.items.len == 0) return error.EmptyGallery;
        if (self.items.len > 10) return error.TooManyGalleryItems;
        for (self.items) |item| try item.validate();
    }

    pub fn writeJson(self: MediaGallery, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":12");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"items\":[");
        for (self.items, 0..) |item, index| {
            if (index != 0) try writer.writeAll(",");
            try writer.writeAll("{\"media\":");
            try item.media.writeJson(writer);
            if (item.description) |description| {
                try writer.writeAll(",\"description\":");
                try std.json.Stringify.value(description, .{}, writer);
            }
            if (item.spoiler) |spoiler| {
                try writer.writeAll(",\"spoiler\":");
                try writer.writeAll(if (spoiler) "true" else "false");
            }
            try writer.writeAll("}");
        }
        try writer.writeAll("]}");
    }
};

pub const File = struct {
    file: MediaItem,
    spoiler: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: File) Error!void {
        try self.file.validateAttachment();
    }

    pub fn writeJson(self: File, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":13");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"file\":");
        try self.file.writeJson(writer);
        if (self.spoiler) |spoiler| {
            try writer.writeAll(",\"spoiler\":");
            try writer.writeAll(if (spoiler) "true" else "false");
        }
        try writer.writeAll("}");
    }
};

pub const Separator = struct {
    divider: ?bool = null,
    spacing: ?u8 = null,
    id: ?i64 = null,

    pub fn validate(self: Separator) Error!void {
        if (self.spacing) |spacing| {
            if (spacing != 1 and spacing != 2) return error.InvalidSpacing;
        }
    }

    pub fn writeJson(self: Separator, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":14");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        if (self.divider) |divider| {
            try writer.writeAll(",\"divider\":");
            try writer.writeAll(if (divider) "true" else "false");
        }
        if (self.spacing) |spacing| try writer.print(",\"spacing\":{d}", .{spacing});
        try writer.writeAll("}");
    }
};

pub const Accessory = union(enum) {
    button: legacy.Button,
    thumbnail: Thumbnail,
    overflow_menu: legacy.OverflowMenu,
};

/// A collapsible cannot contain another collapsible or a container.
pub const CollapsibleItemChild = union(enum) {
    action_row: legacy.ActionRow,
    text: TextDisplay,
    section: Section,
    gallery: MediaGallery,
    separator: Separator,
    file: File,

    pub fn validate(self: CollapsibleItemChild) ValidationError!void {
        switch (self) {
            inline else => |value| try value.validate(),
        }
    }

    pub fn writeJson(self: CollapsibleItemChild, writer: anytype) !void {
        switch (self) {
            inline else => |value| try value.writeJson(writer),
        }
    }
};

pub const Collapsible = struct {
    items: []const Item,
    id: ?i64 = null,

    pub const Item = struct {
        label: []const u8,
        components: []const CollapsibleItemChild,
        description: ?[]const u8 = null,
        expanded: ?bool = null,
    };

    pub fn validate(self: Collapsible) ValidationError!void {
        if (self.items.len == 0 or self.items.len > 10) return error.InvalidItemCount;
        for (self.items) |item| {
            if (item.label.len == 0 or item.label.len > 100) return error.InvalidItemLabel;
            if (item.description) |text| {
                if (text.len == 0 or text.len > 100) return error.DescriptionTooLong;
            }
            if (item.components.len == 0) return error.EmptyContainer;
            if (item.components.len > 39) return error.TooManyComponents;
            for (item.components) |child| try child.validate();
        }
    }

    pub fn writeJson(self: Collapsible, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":24");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"items\":[");
        for (self.items, 0..) |item, index| {
            if (index != 0) try writer.writeAll(",");
            try writer.writeAll("{\"label\":");
            try std.json.Stringify.value(item.label, .{}, writer);
            if (item.description) |text| {
                try writer.writeAll(",\"description\":");
                try std.json.Stringify.value(text, .{}, writer);
            }
            if (item.expanded) |expanded| try writer.print(",\"expanded\":{s}", .{if (expanded) "true" else "false"});
            try writer.writeAll(",\"components\":[");
            for (item.components, 0..) |child, child_index| {
                if (child_index != 0) try writer.writeAll(",");
                try child.writeJson(writer);
            }
            try writer.writeAll("]}");
        }
        try writer.writeAll("]}");
    }
};

pub const Section = struct {
    components: []const TextDisplay,
    accessory: Accessory,
    id: ?i64 = null,

    pub fn validate(self: Section) ValidationError!void {
        if (self.components.len == 0) return error.EmptySection;
        if (self.components.len > 3) return error.TooManySectionChildren;
        for (self.components) |child| try child.validate();
        switch (self.accessory) {
            .button => |button| try button.validate(),
            .thumbnail => |thumbnail| try thumbnail.validate(),
            .overflow_menu => |menu| try menu.validate(),
        }
    }

    pub fn writeJson(self: Section, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":9");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        try writer.writeAll(",\"components\":[");
        for (self.components, 0..) |child, index| {
            if (index != 0) try writer.writeAll(",");
            try child.writeJson(writer);
        }
        try writer.writeAll("],\"accessory\":");
        switch (self.accessory) {
            .button => |button| try button.writeJson(writer),
            .thumbnail => |thumbnail| try thumbnail.writeJson(writer),
            .overflow_menu => |menu| try menu.writeJson(writer),
        }
        try writer.writeAll("}");
    }
};

/// Container children exclude thumbnails and nested containers by type.
pub const Child = union(enum) {
    action_row: legacy.ActionRow,
    text: TextDisplay,
    section: Section,
    gallery: MediaGallery,
    separator: Separator,
    file: File,
    collapsible: Collapsible,

    pub fn validate(self: Child) ValidationError!void {
        switch (self) {
            .action_row => |row| try row.validate(),
            .text => |text| try text.validate(),
            .section => |section| try section.validate(),
            .gallery => |gallery| try gallery.validate(),
            .separator => |separator| try separator.validate(),
            .file => |file| try file.validate(),
            .collapsible => |value| try value.validate(),
        }
    }

    pub fn writeJson(self: Child, writer: anytype) !void {
        switch (self) {
            .action_row => |row| try row.writeJson(writer),
            .text => |text| try text.writeJson(writer),
            .section => |section| try section.writeJson(writer),
            .gallery => |gallery| try gallery.writeJson(writer),
            .separator => |separator| try separator.writeJson(writer),
            .file => |file| try file.writeJson(writer),
            .collapsible => |value| try value.writeJson(writer),
        }
    }
};

pub const Container = struct {
    components: []const Child,
    accent_color: ?i64 = null,
    spoiler: ?bool = null,
    id: ?i64 = null,

    pub fn validate(self: Container) ValidationError!void {
        if (self.components.len == 0) return error.EmptyContainer;
        for (self.components) |child| try child.validate();
        if (self.accent_color) |color| {
            if (color < 0 or color > max_accent_color) return error.InvalidAccentColor;
        }
    }

    pub fn writeJson(self: Container, writer: anytype) !void {
        try self.validate();
        try writer.writeAll("{\"type\":17");
        if (self.id) |id| try writer.print(",\"id\":{d}", .{id});
        if (self.accent_color) |color| try writer.print(",\"accent_color\":{d}", .{color});
        if (self.spoiler) |spoiler| {
            try writer.writeAll(",\"spoiler\":");
            try writer.writeAll(if (spoiler) "true" else "false");
        }
        try writer.writeAll(",\"components\":[");
        for (self.components, 0..) |child, index| {
            if (index != 0) try writer.writeAll(",");
            try child.writeJson(writer);
        }
        try writer.writeAll("]}");
    }
};

pub const TopLevel = union(enum) {
    action_row: legacy.ActionRow,
    text: TextDisplay,
    section: Section,
    thumbnail: Thumbnail,
    gallery: MediaGallery,
    file: File,
    separator: Separator,
    container: Container,
    collapsible: Collapsible,

    pub fn validate(self: TopLevel) ValidationError!void {
        switch (self) {
            .action_row => |row| try row.validate(),
            .text => |text| try text.validate(),
            .section => |section| try section.validate(),
            .thumbnail => return error.InvalidPlacement,
            .gallery => |gallery| try gallery.validate(),
            .file => |file| try file.validate(),
            .separator => |separator| try separator.validate(),
            .container => |container| try container.validate(),
            .collapsible => |value| try value.validate(),
        }
    }

    pub fn writeJson(self: TopLevel, writer: anytype) !void {
        try self.validate();
        switch (self) {
            .action_row => |row| try row.writeJson(writer),
            .text => |text| try text.writeJson(writer),
            .section => |section| try section.writeJson(writer),
            .thumbnail => |thumbnail| try thumbnail.writeJson(writer),
            .gallery => |gallery| try gallery.writeJson(writer),
            .file => |file| try file.writeJson(writer),
            .separator => |separator| try separator.writeJson(writer),
            .container => |container| try container.writeJson(writer),
            .collapsible => |value| try value.writeJson(writer),
        }
    }
};

fn validateDescription(description: ?[]const u8) Error!void {
    if (description) |text| {
        if (text.len > 1024) return error.DescriptionTooLong;
    }
}

/// Checks the complete message, including descendant components and identifiers.
/// Borrowed slices are only inspected; validation allocates nothing.
pub fn validateComponents(components: []const TopLevel) ValidationError!void {
    if (components.len > 40) return error.TooManyComponents;
    var budget = ComponentBudget{};
    for (components) |component| {
        try budget.visit(component);
        try component.validate();
    }
}

const ComponentBudget = struct {
    count: usize = 0,
    text_bytes: usize = 0,
    ids: [40]?i64 = @splat(null),
    custom_ids: [40]?[]const u8 = @splat(null),

    fn add(self: *ComponentBudget, id: ?i64, custom_id: ?[]const u8) Error!void {
        if (self.count == 40) return error.TooManyComponents;
        if (id) |value| {
            if (value < 0 or value > std.math.maxInt(u32)) return error.InvalidComponentId;
            if (value != 0) for (self.ids[0..self.count]) |previous| {
                if (previous == value) return error.DuplicateComponentId;
            };
        }
        if (custom_id) |value| for (self.custom_ids[0..self.count]) |previous| {
            if (previous) |text| {
                if (std.mem.eql(u8, text, value)) return error.DuplicateCustomId;
            }
        };
        self.ids[self.count] = id;
        self.custom_ids[self.count] = custom_id;
        self.count += 1;
    }

    fn visit(self: *ComponentBudget, component: anytype) Error!void {
        const T = @TypeOf(component);
        if (T == legacy.ActionRow) {
            try self.add(null, null);
            switch (component) {
                .buttons => |buttons| for (buttons) |button| try self.visit(button),
                .mixed => |items| for (items) |item| try self.visit(item),
                .select => |select| try self.visit(select),
            }
        } else if (@typeInfo(T) == .@"union") {
            switch (component) {
                inline else => |value| try self.visit(value),
            }
        } else {
            if (T == TextDisplay) {
                self.text_bytes +|= component.content.len;
                if (self.text_bytes > 4000) return error.ContentTooLong;
            }
            if (T != Collapsible.Item and T != legacy.OverflowMenu.Group) {
                try self.add(if (@hasField(T, "id")) component.id else null, if (@hasField(T, "custom_id")) component.custom_id else null);
            }
            if (@hasField(T, "components")) for (component.components) |child| try self.visit(child);
            if (@hasField(T, "items") and T == Collapsible) for (component.items) |item| try self.visit(item);
            if (@hasField(T, "groups")) for (component.groups) |group| try self.visit(group);
            if (@hasField(T, "accessory")) try self.visit(component.accessory);
        }
    }
};

test "thumbnail sizes serialize numerically and omission stays unchanged" {
    const Size = protocol.models.components.ThumbnailSize;
    for ([_]Size{ .large_responsive, .large, .medium_responsive, .medium, .small }, 0..) |size, index| {
        var buffer: [256]u8 = undefined;
        var writer = std.Io.Writer.fixed(&buffer);
        try (Thumbnail{ .media = .{ .url = "https://example.com/a.avif" }, .size = size }).writeJson(&writer);
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, writer.buffered(), .{});
        defer parsed.deinit();
        try std.testing.expectEqual(@as(i64, @intCast(index)), parsed.value.object.get("size").?.integer);
    }
    var buffer: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try (Thumbnail{ .media = .{ .url = "https://example.com/a.png" } }).writeJson(&writer);
    try std.testing.expectEqualStrings("{\"type\":11,\"media\":{\"url\":\"https://example.com/a.png\"}}", writer.buffered());
}

test "collapsible groups are not components and descendants have a forty component budget" {
    const text = CollapsibleItemChild{ .text = .{ .content = "body" } };
    const children: [39]CollapsibleItemChild = @splat(text);
    const collapsible = TopLevel{ .collapsible = .{ .items = &.{.{ .label = "Details", .components = &children }} } };
    try validateComponents(&.{collapsible});
    try std.testing.expectError(error.TooManyComponents, validateComponents(&.{ collapsible, .{ .text = .{ .content = "extra" } } }));
    try std.testing.expectError(error.InvalidItemCount, (Collapsible{ .items = &.{} }).validate());
    try std.testing.expectError(error.EmptyContainer, (Collapsible{ .items = &.{.{ .label = "Empty", .components = &.{} }} }).validate());
    try std.testing.expect(!@hasField(CollapsibleItemChild, "collapsible"));
    try std.testing.expect(!@hasField(CollapsibleItemChild, "container"));
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try collapsible.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":24") != null);
}

test "text display budget includes all nested text" {
    const text: [2001]u8 = @splat('a');
    const components = [_]TopLevel{
        .{ .text = .{ .content = text[0..2000] } },
        .{ .container = .{ .components = &.{.{ .text = .{ .content = &text } }} } },
    };
    try std.testing.expectError(error.ContentTooLong, validateComponents(&components));
}

test "overflow mixed rows and accessories validate identifiers and descendant counts" {
    const menu = legacy.OverflowMenu{ .groups = &.{.{ .components = &.{
        .{ .label = "Action", .custom_id = "action", .disabled = true },
        .{ .label = "Docs", .style = .link, .url = "https://example.com" },
    } }} };
    const row = TopLevel{ .action_row = .{ .mixed = &.{
        .{ .button = .{ .style = .primary, .custom_id = "button" } },
        .{ .overflow_menu = menu },
    } } };
    try validateComponents(&.{row});
    const section = TopLevel{ .section = .{ .components = &.{.{ .content = "Choose" }}, .accessory = .{ .overflow_menu = menu } } };
    try validateComponents(&.{section});
    try std.testing.expectError(error.DuplicateCustomId, validateComponents(&.{ row, section }));
    try std.testing.expectError(error.DuplicateComponentId, validateComponents(&.{
        .{ .text = .{ .content = "one", .id = 1 } }, .{ .text = .{ .content = "two", .id = 1 } },
    }));
    var buffer: [2048]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try row.writeJson(&writer);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":25") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"disabled\":true") != null);
    const actions: [8]legacy.MenuActionItem = @splat(.{ .label = "Action", .custom_id = "id" });
    try std.testing.expectError(error.TooManyActions, (legacy.OverflowMenu{ .groups = &.{ .{ .components = &actions }, .{ .components = actions[0..1] } } }).validate());
    try std.testing.expectError(error.CustomIdNotAllowed, (legacy.MenuActionItem{ .label = "Link", .style = .link, .custom_id = "id", .url = "https://example.com" }).validate());
    try std.testing.expectError(error.FieldNotAllowed, (legacy.MenuActionItem{ .label = "Action", .custom_id = "id", .url = "https://example.com" }).validate());
}

test "text display, separator and media bounds" {
    try (TextDisplay{ .content = "hello" }).validate();
    try std.testing.expectError(error.EmptyContent, (TextDisplay{ .content = "" }).validate());
    const long_content: [4001]u8 = @splat('a');
    try std.testing.expectError(error.ContentTooLong, (TextDisplay{ .content = &long_content }).validate());

    try (Separator{ .spacing = 2 }).validate();
    try std.testing.expectError(error.InvalidSpacing, (Separator{ .spacing = 3 }).validate());

    try (MediaItem{ .url = "https://example.com/a.png" }).validate();
    try std.testing.expectError(error.InvalidUrl, (MediaItem{ .url = "" }).validate());
    try std.testing.expectError(
        error.InvalidAttachmentReference,
        (File{ .file = .{ .url = "https://example.com/a" } }).validate(),
    );
    try (File{ .file = .{ .url = "attachment://a.png" } }).validate();
}

test "gallery accepts one to ten items" {
    const one = [_]GalleryItem{.{ .media = .{ .url = "https://x/a.png" } }};
    try (MediaGallery{ .items = &one }).validate();
    try std.testing.expectError(error.EmptyGallery, (MediaGallery{ .items = &.{} }).validate());

    const eleven: [11]GalleryItem = @splat(.{ .media = .{ .url = "https://x/a.png" } });
    try std.testing.expectError(error.TooManyGalleryItems, (MediaGallery{ .items = &eleven }).validate());
}

test "section requires one to three text children and a valid accessory" {
    const children = [_]TextDisplay{ .{ .content = "a" }, .{ .content = "b" } };
    try (Section{
        .components = &children,
        .accessory = .{ .thumbnail = .{ .media = .{ .url = "attachment://t.png" } } },
    }).validate();

    const four: [4]TextDisplay = @splat(.{ .content = "a" });
    try std.testing.expectError(
        error.TooManySectionChildren,
        (Section{
            .components = &four,
            .accessory = .{ .thumbnail = .{ .media = .{ .url = "https://x/t.png" } } },
        }).validate(),
    );
    try std.testing.expectError(
        error.EmptySection,
        (Section{
            .components = &.{},
            .accessory = .{ .thumbnail = .{ .media = .{ .url = "https://x/t.png" } } },
        }).validate(),
    );
}

test "container validates children and accent colour" {
    const children = [_]Child{
        .{ .text = .{ .content = "hello" } },
        .{ .separator = .{} },
    };
    try (Container{ .components = &children, .accent_color = max_accent_color }).validate();
    try std.testing.expectError(
        error.InvalidAccentColor,
        (Container{ .components = &children, .accent_color = max_accent_color + 1 }).validate(),
    );
    try std.testing.expectError(error.EmptyContainer, (Container{ .components = &.{} }).validate());
}

test "v2 mode rejects legacy content and cannot be reversed" {
    try validateMode(null, .v2, false, 0, 0, false);
    try std.testing.expectError(error.ForbiddenLegacyContent, validateMode(null, .v2, true, 0, 0, false));
    try std.testing.expectError(error.ForbiddenLegacyContent, validateMode(.legacy, .v2, false, 1, 0, false));
    try std.testing.expectError(error.ImmutableV2, validateMode(.v2, .legacy, false, 0, 0, false));
}

test "top-level serialization keeps the documented type tags" {
    var buffer: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    const container = TopLevel{ .container = .{
        .components = &.{.{ .text = .{ .content = "hi" } }},
        .accent_color = 0x123456,
    } };
    try container.writeJson(&writer);
    try std.testing.expect(std.mem.startsWith(u8, writer.buffered(), "{\"type\":17"));
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"type\":10") != null);
    try std.testing.expect(std.mem.indexOf(u8, writer.buffered(), "\"accent_color\":1193046") != null);
}
