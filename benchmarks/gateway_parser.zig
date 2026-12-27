//! Comparable header parsing, including the peer's documented fallback.
//! The optional peer module is fetched and hash-verified by the CI runner;
//! no peer source is vendored or included in Diszig's package.
const std = @import("std");
const diszig = @import("diszig");
const peer = @import("parser_peer");

fn parse(comptime implementation: enum { diszig, peer }, allocator: std.mem.Allocator, bytes: []const u8) !u64 {
    if (implementation == .diszig) {
        const value = try diszig.gateway.session.parseEnvelope(allocator, bytes, 256 * 1024);
        if (value.op != 0 or value.sequence != 1 or !std.mem.eql(u8, value.name(), "MESSAGE_CREATE")) return error.WrongHeader;
    } else {
        const value = peer.scanEnvelopeHead(allocator, bytes) catch {
            var fallback = try peer.decodeHead(allocator, bytes);
            defer fallback.deinit();
            if (fallback.value.op != 0 or fallback.value.s != 1 or !std.mem.eql(u8, fallback.value.t orelse "", "MESSAGE_CREATE")) return error.WrongHeader;
            return 1;
        };
        if (value.op != 0 or value.s != 1 or !std.mem.eql(u8, value.t orelse "", "MESSAGE_CREATE")) return error.WrongHeader;
    }
    return 1;
}

pub fn main(init: std.process.Init) !void {
    const ordinary = "{\"op\":0,\"s\":1,\"t\":\"MESSAGE_CREATE\",\"d\":{\"content\":\"hello\"}}";
    const escaped = "{\"op\":0,\"s\":1,\"t\":\"MESSAGE_\\u0043REATE\",\"d\":{}}";
    const padding: [65536]u8 = @splat('x');
    const large = "{\"op\":0,\"s\":1,\"t\":\"MESSAGE_CREATE\",\"d\":{\"content\":\"" ++ padding ++ "\"}}";
    const malformed = "{\"op\":0,\"s\":1,\"t\":\"MESSAGE_CREATE\",\"d\":[}";
    const trailing = ordinary ++ "null";
    const workloads = [_][]const u8{ ordinary, escaped, large, malformed, trailing };
    inline for (.{ .diszig, .peer }) |implementation| {
        for (workloads, 0..) |bytes, case| {
            // One warmup; then five independent trials, including failures.
            _ = parse(implementation, std.heap.page_allocator, bytes) catch 0;
            for (0..5) |trial| {
                var counting = std.testing.FailingAllocator.init(std.heap.page_allocator, .{});
                var accepted: u64 = 0;
                const start = std.Io.Clock.awake.now(init.io).nanoseconds;
                for (0..1000) |_| accepted += parse(implementation, counting.allocator(), bytes) catch 0;
                const elapsed = std.Io.Clock.awake.now(init.io).nanoseconds - start;
                if (counting.allocated_bytes != counting.freed_bytes) return error.LeakedAllocation;
                if (case < 3 and accepted != 1000) return error.ValidPayloadRejected;
                if (implementation == .diszig and case >= 3 and accepted != 0) return error.MalformedPayloadAccepted;
                std.debug.print("parser={s} case={d} trial={d} ops=1000 accepted={d} allocations={d} bytes={d} elapsed_ns={d}\n", .{ @tagName(implementation), case, trial, accepted, counting.allocations, counting.allocated_bytes, elapsed });
            }
        }
    }
}
