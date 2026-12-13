//! 纯 Zig Watchpoint 无锁事件环、页对齐范围计算与 ucontext PC/LR 提取核心
const std = @import("std");
const builtin = @import("builtin");

pub const MAX_WATCHES: usize = 16;
pub const EVENT_RING_CAP: usize = 256;
pub const FALSE_HIT_LIMIT: u32 = 50_000;

pub const WatchMode = enum(u8) {
    write = 1,
    read = 2,
    read_write = 3,

    pub fn name(self: WatchMode) []const u8 {
        return switch (self) {
            .write => "w",
            .read => "r",
            .read_write => "rw",
        };
    }
};

pub const WatchEvent = struct {
    slot: u16 = 0,
    mode: WatchMode = .write,
    hit_seq: u32 = 0,
    tid: i32 = 0,
    watch_addr: usize = 0,
    watch_size: usize = 0,
    fault_addr: usize = 0,
    pc: usize = 0,
    lr: usize = 0,
};

pub const EventRing = struct {
    items: [EVENT_RING_CAP]WatchEvent = @splat(.{}),
    write_idx: std.atomic.Value(u32) = .init(0),
    read_idx: std.atomic.Value(u32) = .init(0),
    dropped: std.atomic.Value(u32) = .init(0),

    pub fn push(self: *EventRing, ev: WatchEvent) bool {
        const w = self.write_idx.load(.monotonic);
        const r = self.read_idx.load(.acquire);
        if (w -% r >= EVENT_RING_CAP) {
            _ = self.dropped.fetchAdd(1, .monotonic);
            return false;
        }
        self.items[w % EVENT_RING_CAP] = ev;
        self.write_idx.store(w +% 1, .release);
        return true;
    }

    pub fn pop(self: *EventRing) ?WatchEvent {
        const r = self.read_idx.load(.monotonic);
        const w = self.write_idx.load(.acquire);
        if (r == w) return null;
        const ev = self.items[r % EVENT_RING_CAP];
        self.read_idx.store(r +% 1, .release);
        return ev;
    }
};

pub const PcLr = struct {
    pc: usize = 0,
    lr: usize = 0,
};

pub fn extractPcLr(uctx_raw: ?*anyopaque) PcLr {
    const raw = uctx_raw orelse return .{};
    const base = @intFromPtr(raw);
    switch (builtin.cpu.arch) {
        .aarch64 => {
            // Android NDK <sys/ucontext.h>: aarch64 uc_mcontext starts at offset 176
            const mctx = base + 176;
            const lr = @as(*const u64, @ptrFromInt(mctx + 8 + 30 * 8)).*;
            const pc = @as(*const u64, @ptrFromInt(mctx + 264)).*;
            return .{ .pc = @intCast(pc), .lr = @intCast(lr) };
        },
        .x86_64 => {
            // Android NDK <sys/ucontext.h>: x86_64 uc_mcontext starts at offset 40; REG_RIP = 16
            const mctx = base + 40;
            const rip = @as(*const u64, @ptrFromInt(mctx + 16 * 8)).*;
            return .{ .pc = @intCast(rip), .lr = 0 };
        },
        .arm, .thumb => {
            // Android NDK <sys/ucontext.h>: arm uc_mcontext starts at offset 20
            const mctx = base + 20;
            const lr = @as(*const u32, @ptrFromInt(mctx + 17 * 4)).*;
            const pc = @as(*const u32, @ptrFromInt(mctx + 18 * 4)).*;
            return .{ .pc = pc, .lr = lr };
        },
        .x86 => {
            // Android NDK <sys/ucontext.h>: i386 uc_mcontext starts at offset 20; REG_EIP = 14
            const mctx = base + 20;
            const eip = @as(*const u32, @ptrFromInt(mctx + 14 * 4)).*;
            return .{ .pc = eip, .lr = 0 };
        },
        else => return .{},
    }
}

pub inline fn untagAarch64Addr(addr: u64) u64 {
    return addr & 0x00FF_FFFF_FFFF_FFFF;
}

pub inline fn untagUserAddr(addr: usize) usize {
    if (builtin.cpu.arch == .aarch64) {
        return @intCast(untagAarch64Addr(@intCast(addr)));
    }
    return addr;
}

pub fn pageAlignedRange(addr: usize, size: usize, page_size: usize) ?struct { start: usize, end: usize } {
    if (addr == 0 or size == 0 or page_size == 0) return null;
    const end_raw = std.math.add(usize, addr, size) catch return null;
    const pstart = addr & ~(page_size - 1);
    if (pstart == 0) return null;
    const pend = std.mem.alignForward(usize, end_raw, page_size);
    return .{ .start = pstart, .end = pend };
}

pub fn rangesOverlap(a_start: usize, a_end: usize, b_start: usize, b_end: usize) bool {
    return a_start < b_end and b_start < a_end;
}

test "watchpoint_ring untagAarch64Addr" {
    try std.testing.expectEqual(@as(u64, 0x0000_0072_f178_2800), untagAarch64Addr(0xb400_0072_f178_2800));
    try std.testing.expectEqual(@as(u64, 0x0000_0072_f178_2800), untagAarch64Addr(0x0000_0072_f178_2800));
}

test "watchpoint EventRing push/pop/wraparound and page range math" {
    var ring = EventRing{};
    for (0..EVENT_RING_CAP) |i| {
        try std.testing.expect(ring.push(.{ .slot = 1, .hit_seq = @intCast(i + 1) }));
    }
    try std.testing.expect(!ring.push(.{ .slot = 1, .hit_seq = 999 }));
    try std.testing.expectEqual(@as(u32, 1), ring.dropped.load(.monotonic));

    for (0..100) |i| {
        const ev = ring.pop() orelse return error.ExpectedEvent;
        try std.testing.expectEqual(@as(u32, @intCast(i + 1)), ev.hit_seq);
    }
    for (0..100) |i| {
        try std.testing.expect(ring.push(.{ .slot = 2, .hit_seq = @intCast(1000 + i) }));
    }
    var count: usize = 0;
    while (ring.pop()) |_| count += 1;
    try std.testing.expectEqual(EVENT_RING_CAP, count);

    const pr = pageAlignedRange(0x10004, 16, 4096) orelse return error.InvalidRange;
    try std.testing.expectEqual(@as(usize, 0x10000), pr.start);
    try std.testing.expectEqual(@as(usize, 0x11000), pr.end);
    try std.testing.expect(rangesOverlap(0x10000, 0x11000, 0x10800, 0x12000));
    try std.testing.expect(!rangesOverlap(0x10000, 0x11000, 0x11000, 0x12000));
}
