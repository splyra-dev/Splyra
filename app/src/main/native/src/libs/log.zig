const std = @import("std");

const ANDROID_LOG_DEBUG: c_int = 3;
const ANDROID_LOG_INFO: c_int = 4;
const ANDROID_LOG_ERROR: c_int = 6;

extern fn __android_log_print(prio: c_int, tag: [*:0]const u8, fmt: [*:0]const u8, ...) c_int;

const allocator = std.heap.page_allocator;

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

pub fn d(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(ANDROID_LOG_DEBUG, tag, fmt, args);
}

pub fn i(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(ANDROID_LOG_INFO, tag, fmt, args);
}

pub fn e(tag: [*:0]const u8, comptime fmt: []const u8, args: anytype) void {
    _log_(ANDROID_LOG_ERROR, tag, fmt, args);
}
