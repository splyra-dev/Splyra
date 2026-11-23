const std = @import("std");

pub const PRIO_VERBOSE: c_int = 2;
pub const PRIO_DEBUG: c_int = 3;
pub const PRIO_INFO: c_int = 4;
pub const PRIO_WARN: c_int = 5;
pub const PRIO_ERROR: c_int = 6;

extern fn __android_log_print(prio: c_int, tag: [*:0]const u8, fmt: [*:0]const u8, ...) c_int;

const allocator = std.heap.page_allocator;

pub fn printRaw(priority: c_int, tag: [*:0]const u8, msg: []const u8) void {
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
