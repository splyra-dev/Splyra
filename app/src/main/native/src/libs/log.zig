const std = @import("std");
const sync = @import("../core/sync.zig");

pub const PRIO_VERBOSE: c_int = 2;
pub const PRIO_DEBUG: c_int = 3;
pub const PRIO_INFO: c_int = 4;
pub const PRIO_WARN: c_int = 5;
pub const PRIO_ERROR: c_int = 6;

extern fn __android_log_print(prio: c_int, tag: [*:0]const u8, fmt: [*:0]const u8, ...) c_int;

const allocator = std.heap.page_allocator;

// ==================== 线程安全日志环形缓冲区（供 Ui.LogView 实时读取） ====================

const RING_CAP: usize = 256;
const RING_LINE_MAX: usize = 512;

const RingSlot = struct {
    seq: u64 = 0,
    len: u16 = 0,
    buf: [RING_LINE_MAX]u8 = undefined,
};

var g_ring_lock: sync.SpinLock = .{};
var g_ring_slots: [RING_CAP]RingSlot = @splat(.{});
var g_ring_seq: u64 = 0;

fn prioChar(priority: c_int) u8 {
    return switch (priority) {
        PRIO_VERBOSE => 'V',
        PRIO_DEBUG => 'D',
        PRIO_INFO => 'I',
        PRIO_WARN => 'W',
        PRIO_ERROR => 'E',
        else => 'I',
    };
}

fn pushRingLine(priority: c_int, msg: []const u8) void {
    g_ring_lock.lock();
    defer g_ring_lock.unlock();

    g_ring_seq += 1;
    const idx: usize = @intCast((g_ring_seq - 1) % RING_CAP);
    var slot = &g_ring_slots[idx];
    slot.seq = g_ring_seq;

    // 前缀 "[I] " 共 4 字节
    slot.buf[0] = '[';
    slot.buf[1] = prioChar(priority);
    slot.buf[2] = ']';
    slot.buf[3] = ' ';

    const max_body = RING_LINE_MAX - 4;
    const copy_len = @min(msg.len, max_body);
    if (copy_len > 0) {
        @memcpy(slot.buf[4 .. 4 + copy_len], msg[0..copy_len]);
    }
    slot.len = @intCast(4 + copy_len);
}

pub fn clearRing() void {
    g_ring_lock.lock();
    defer g_ring_lock.unlock();
    for (&g_ring_slots) |*slot| {
        slot.seq = 0;
        slot.len = 0;
    }
}

pub const RingBatch = struct {
    latest_seq: u64,
    /// 按 `[u16 len][bytes...]` 紧凑打包，由调用方用 `allocator.free(packed_bytes)` 释放
    packed_bytes: []u8,
};

pub fn copyRingSince(alloc: std.mem.Allocator, since_seq: u64) RingBatch {
    var out: std.ArrayList(u8) = .empty;

    g_ring_lock.lock();
    const latest = g_ring_seq;
    if (latest > since_seq) {
        const start_seq = if (latest > RING_CAP and since_seq < latest - RING_CAP)
            latest - RING_CAP + 1
        else
            since_seq + 1;
        var s = start_seq;
        while (s <= latest) : (s += 1) {
            const idx: usize = @intCast((s - 1) % RING_CAP);
            const slot = &g_ring_slots[idx];
            if (slot.seq == s and slot.len > 0) {
                var len_bytes: [2]u8 = undefined;
                std.mem.writeInt(u16, &len_bytes, slot.len, .little);
                out.appendSlice(alloc, &len_bytes) catch break;
                out.appendSlice(alloc, slot.buf[0..slot.len]) catch break;
            }
        }
    }
    g_ring_lock.unlock();

    return .{
        .latest_seq = latest,
        .packed_bytes = out.toOwnedSlice(alloc) catch &.{},
    };
}

pub fn printRaw(priority: c_int, tag: [*:0]const u8, msg: []const u8) void {
    pushRingLine(priority, msg);

    var stack_buf: [1024]u8 = undefined;
    if (msg.len < stack_buf.len) {
        @memcpy(stack_buf[0..msg.len], msg);
        stack_buf[msg.len] = 0;
        _ = __android_log_print(priority, tag, "%s", @as([*:0]const u8, @ptrCast(&stack_buf)));
        return;
    }

    const heap_msg = allocator.dupeSentinel(u8, msg, 0) catch return;
    defer allocator.free(heap_msg);
    _ = __android_log_print(priority, tag, "%s", heap_msg.ptr);
}

fn _log_(
    priority: c_int,
    tag: [*:0]const u8,
    comptime fmt: []const u8,
    args: anytype,
) void {
    const message = std.fmt.allocPrintSentinel(
        allocator,
        fmt,
        args,
        0,
    ) catch {
        return;
    };
    defer allocator.free(message);

    pushRingLine(priority, message);

    _ = __android_log_print(
        priority,
        tag,
        "%s",
        message.ptr,
    );
}

pub fn v(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(PRIO_VERBOSE, tag, fmt, args);
}

pub fn d(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(PRIO_DEBUG, tag, fmt, args);
}

pub fn i(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(PRIO_INFO, tag, fmt, args);
}

pub fn w(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(PRIO_WARN, tag, fmt, args);
}

pub fn e(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(PRIO_ERROR, tag, fmt, args);
}
