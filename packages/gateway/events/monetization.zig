//! Typed entitlement/subscription Gateway event decoding.

const std = @import("std");
const protocol = @import("protocol");
const models = protocol.events.monetization;

pub const Entitlement = models.Entitlement;
pub const Subscription = models.Subscription;

pub const Event = union(enum) {
    entitlement_create: Entitlement,
    entitlement_update: Entitlement,
    entitlement_delete: Entitlement,
    subscription_create: Subscription,
    subscription_update: Subscription,
    subscription_delete: Subscription,
};

pub fn decode(
    allocator: std.mem.Allocator,
    name: []const u8,
    envelope: []const u8,
    max_bytes: usize,
) !?Event {
    if (std.mem.eql(u8, name, "ENTITLEMENT_CREATE")) {
        return .{ .entitlement_create = try parseD(Entitlement, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "ENTITLEMENT_UPDATE")) {
        return .{ .entitlement_update = try parseD(Entitlement, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "ENTITLEMENT_DELETE")) {
        return .{ .entitlement_delete = try parseD(Entitlement, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "SUBSCRIPTION_CREATE")) {
        return .{ .subscription_create = try parseD(Subscription, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "SUBSCRIPTION_UPDATE")) {
        return .{ .subscription_update = try parseD(Subscription, allocator, envelope, max_bytes) };
    }
    if (std.mem.eql(u8, name, "SUBSCRIPTION_DELETE")) {
        return .{ .subscription_delete = try parseD(Subscription, allocator, envelope, max_bytes) };
    }
    return null;
}

fn parseD(
    comptime T: type,
    allocator: std.mem.Allocator,
    envelope: []const u8,
    max_bytes: usize,
) !T {
    if (envelope.len > max_bytes) return error.InputTooLarge;
    try protocol.json.checkDepth(envelope, 128);
    const Wire = struct { d: T };
    const wire = try std.json.parseFromSliceLeaky(Wire, allocator, envelope, .{
        .ignore_unknown_fields = true,
    });
    return wire.d;
}

test "monetization events decode" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const entitlement = (try decode(
        aa,
        "ENTITLEMENT_CREATE",
        "{\"op\":0,\"t\":\"ENTITLEMENT_CREATE\",\"s\":1,\"d\":{\"id\":\"1\",\"sku_id\":\"2\",\"application_id\":\"3\",\"type\":8,\"deleted\":false,\"starts_at\":null,\"ends_at\":null}}",
        1024,
    )).?;
    try std.testing.expect(entitlement == .entitlement_create);

    const subscription = (try decode(
        aa,
        "SUBSCRIPTION_UPDATE",
        "{\"op\":0,\"t\":\"SUBSCRIPTION_UPDATE\",\"s\":2,\"d\":{\"id\":\"1\",\"user_id\":\"2\",\"sku_ids\":[],\"entitlement_ids\":[],\"current_period_start\":\"a\",\"current_period_end\":\"b\",\"status\":0,\"canceled_at\":null}}",
        1024,
    )).?;
    try std.testing.expect(subscription == .subscription_update);
}
