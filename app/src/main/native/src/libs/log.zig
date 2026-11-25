const std = @import("std");
const sync = @import("../core/sync.zig");

pub const PRIO_VERBOSE: c_int = 2;
pub const PRIO_DEBUG: c_int = 3;
pub const PRIO_INFO: c_int = 4;
pub const PRIO_WARN: c_int = 5;
pub const PRIO_ERROR: c_int = 6;

extern fn __android_log_print(prio: c_int, tag: [*:0]const u8, fmt: [*:0]const u8, ...) c_int;

const allocator = std.heap.page_allocator;

// ==================== 线程安全日志环形缓冲区（供 Ui.LogView 实时读取与启动早日志回放） ====================

const RING_CAP: usize = 512;
const RING_LINE_MAX: usize = 512;
const MAX_LOG_FILE_BYTES: usize = 16 * 1024 * 1024;

const RingSlot = struct {
    seq: u64 = 0,
    ts_ms: i64 = 0,
    prio: c_int = PRIO_INFO,
    tag_len: u8 = 0,
    tag_buf: [32]u8 = @splat(0),
    len: u16 = 0,
    buf: [RING_LINE_MAX]u8 = undefined,
};

var g_ring_lock: sync.SpinLock = .{};
var g_ring_slots: [RING_CAP]RingSlot = @splat(.{});
var g_ring_seq: u64 = 0;

// ==================== 持久化会话日志文件（直接 Linux 系统调用，免 libc Hook 递归） ====================
// 严格锁顺序：g_file_lock -> g_ring_lock（pushRingLine 先解锁 g_ring_lock 再加 g_file_lock，杜绝死锁）

var g_file_lock: sync.SpinLock = .{};
var g_log_fd: i32 = -1;
var g_log_path_buf: [512]u8 = @splat(0);
var g_log_path_len: usize = 0;
var g_tz_offset_sec: i64 = 0;
var g_file_replay_ceiling: u64 = 0;
var g_file_bytes_written: usize = 0;
var g_file_limit_hit: bool = false;
var g_file_disabled_by_user: bool = false;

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

fn nowRealtimeMs() i64 {
    var ts: std.os.linux.timespec = undefined;
    const rc = std.os.linux.clock_gettime(.REALTIME, &ts);
    if (std.os.linux.errno(rc) != .SUCCESS) return 0;
    return @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), 1_000_000);
}

fn formatTimestamp(buf: *[32]u8, ts_ms: i64, tz_offset_sec: i64) []const u8 {
    const total_sec: i64 = @divFloor(ts_ms, 1000) + tz_offset_sec;
    const ms: u16 = @intCast(@mod(ts_ms, 1000));
    const sec_u64: u64 = if (total_sec >= 0) @intCast(total_sec) else 0;
    const es = std.time.epoch.EpochSeconds{ .secs = sec_u64 };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}", .{
        yd.year,
        md.month.numeric(),
        @as(u8, md.day_index) + 1,
        ds.getHoursIntoDay(),
        ds.getMinutesIntoHour(),
        ds.getSecondsIntoMinute(),
        ms,
    }) catch "1970-01-01 00:00:00.000";
}

fn openAppendFd(path: []const u8) i32 {
    if (path.len == 0 or path.len >= g_log_path_buf.len) return -1;
    var path_z: [512:0]u8 = @splat(0);
    @memcpy(path_z[0..path.len], path);
    path_z[path.len] = 0;

    const flags = std.os.linux.O{
        .ACCMODE = .WRONLY,
        .CREAT = true,
        .APPEND = true,
        .CLOEXEC = true,
    };
    const rc = std.os.linux.openat(std.os.linux.AT.FDCWD, @ptrCast(&path_z), flags, 0o664);
    if (std.os.linux.errno(rc) != .SUCCESS) return -1;
    return @intCast(rc);
}

fn writeRawAll(fd: i32, data: []const u8) usize {
    if (fd < 0 or data.len == 0) return 0;
    var written: usize = 0;
    while (written < data.len) {
        const rc = std.os.linux.write(fd, data[written..].ptr, data.len - written);
        const err = std.os.linux.errno(rc);
        if (err == .SUCCESS) {
            if (rc == 0) break;
            written += rc;
        } else if (err == .INTR) {
            continue;
        } else {
            break;
        }
    }
    return written;
}

fn writeSessionHeaderLocked(fd: i32, ts_ms: i64) void {
    var ts_buf: [32]u8 = undefined;
    const ts_str = formatTimestamp(&ts_buf, ts_ms, g_tz_offset_sec);
    var hdr_buf: [160]u8 = undefined;
    const hdr = std.fmt.bufPrint(&hdr_buf, "=== Splyra Session Log | pid={d} | started={s} ===\n", .{
        std.os.linux.getpid(),
        ts_str,
    }) catch "=== Splyra Session Log ===\n";
    g_file_bytes_written += writeRawAll(fd, hdr);
}

fn writeFormattedLineLocked(ts_ms: i64, prio: c_int, tag: []const u8, body: []const u8) void {
    if (g_log_fd < 0 or g_file_limit_hit) return;
    if (g_file_bytes_written >= MAX_LOG_FILE_BYTES) {
        g_file_limit_hit = true;
        const notice = "\n=== [Splyra] Log file reached 16MB cap; further lines muted ===\n";
        g_file_bytes_written += writeRawAll(g_log_fd, notice);
        return;
    }

    var ts_buf: [32]u8 = undefined;
    const ts_str = formatTimestamp(&ts_buf, ts_ms, g_tz_offset_sec);
    const clean_tag = if (tag.len > 0) tag else "Splyra";
    var prefix_buf: [96]u8 = undefined;
    const prefix = std.fmt.bufPrint(&prefix_buf, "{s} [{c}/{s}] ", .{
        ts_str,
        prioChar(prio),
        clean_tag,
    }) catch return;

    var stack_line: [1024]u8 = undefined;
    const total_len = prefix.len + body.len + 1;
    if (total_len <= stack_line.len) {
        const dst = stack_line[0..];
        @memcpy(dst[0..prefix.len], prefix);
        if (body.len > 0) @memcpy(dst[prefix.len..][0..body.len], body);
        dst[prefix.len + body.len] = '\n';
        g_file_bytes_written += writeRawAll(g_log_fd, dst[0..total_len]);
    } else {
        g_file_bytes_written += writeRawAll(g_log_fd, prefix);
        g_file_bytes_written += writeRawAll(g_log_fd, body);
        g_file_bytes_written += writeRawAll(g_log_fd, "\n");
    }
}

fn pushRingLine(priority: c_int, tag: [*:0]const u8, msg: []const u8) void {
    const ts_ms = nowRealtimeMs();
    const tag_span = std.mem.span(tag);

    g_ring_lock.lock();
    g_ring_seq += 1;
    const my_seq = g_ring_seq;
    const idx: usize = @intCast((my_seq - 1) % RING_CAP);
    var slot = &g_ring_slots[idx];
    slot.seq = my_seq;
    slot.ts_ms = ts_ms;
    slot.prio = priority;

    const tag_copy = @min(tag_span.len, slot.tag_buf.len);
    if (tag_copy > 0) {
        @memcpy(slot.tag_buf[0..tag_copy], tag_span[0..tag_copy]);
    }
    slot.tag_len = @intCast(tag_copy);

    // 前缀 "[I] " 共 4 字节（供 Ui.LogView 消费）
    slot.buf[0] = '[';
    slot.buf[1] = prioChar(priority);
    slot.buf[2] = ']';
    slot.buf[3] = ' ';

    // 注意：这里显式用 slice 赋值而非 @min + 索引切片。LLVM 曾把
    // `@memcpy(buf[4..4+copy_len], ...)` 的 copy_len 强度削减为 `(4+copy_len) & 511`，
    // 当 copy_len == 508（即 4+508 == 512）时回绕成 0，len 变成 0xFFFF_FFFC 触发 SEGV。
    // 用 dst slice + 显式长度规避该错误优化，同时保证不越过 buf 边界。
    const TRUNC_SUFFIX = "... [truncated]";
    const dst = slot.buf[4..];
    if (msg.len <= dst.len) {
        if (msg.len > 0) @memcpy(dst[0..msg.len], msg);
        slot.len = @intCast(4 + msg.len);
    } else {
        const keep = dst.len - TRUNC_SUFFIX.len;
        @memcpy(dst[0..keep], msg[0..keep]);
        @memcpy(dst[keep..][0..TRUNC_SUFFIX.len], TRUNC_SUFFIX);
        slot.len = @intCast(4 + dst.len);
    }
    g_ring_lock.unlock();

    g_file_lock.lock();
    defer g_file_lock.unlock();
    if (g_log_fd >= 0 and my_seq > g_file_replay_ceiling) {
        writeFormattedLineLocked(ts_ms, priority, tag_span, msg);
    }
}

pub fn initAutoFileSink(path: []const u8, tz_offset_sec: i64) bool {
    {
        g_file_lock.lock();
        const skip = g_file_disabled_by_user or g_log_fd >= 0;
        g_file_lock.unlock();
        if (skip) return false;
    }

    const new_fd = openAppendFd(path);
    if (new_fd < 0) return false;

    g_file_lock.lock();
    defer g_file_lock.unlock();

    if (g_file_disabled_by_user or g_log_fd >= 0) {
        _ = std.os.linux.close(new_fd);
        return false;
    }

    g_log_fd = new_fd;
    g_tz_offset_sec = tz_offset_sec;
    @memcpy(g_log_path_buf[0..path.len], path);
    g_log_path_buf[path.len] = 0;
    g_log_path_len = path.len;
    g_file_bytes_written = 0;
    g_file_limit_hit = false;

    writeSessionHeaderLocked(new_fd, nowRealtimeMs());

    // 按顺序回放启动至今缓存在环形区中的早日志（<=512 行）
    g_ring_lock.lock();
    const latest = g_ring_seq;
    if (latest > 0) {
        const start_seq = if (latest > RING_CAP) latest - RING_CAP + 1 else 1;
        var s = start_seq;
        while (s <= latest) : (s += 1) {
            const idx: usize = @intCast((s - 1) % RING_CAP);
            const slot = &g_ring_slots[idx];
            if (slot.seq == s and slot.len >= 4) {
                const slot_tag = slot.tag_buf[0..slot.tag_len];
                const slot_body = slot.buf[4..slot.len];
                writeFormattedLineLocked(slot.ts_ms, slot.prio, slot_tag, slot_body);
            }
        }
    }
    g_file_replay_ceiling = latest;
    g_ring_lock.unlock();

    return true;
}

pub fn setFileSink(path: ?[]const u8) bool {
    const clean = if (path) |p| (if (p.len > 0) p else null) else null;
    if (clean == null) {
        g_file_lock.lock();
        defer g_file_lock.unlock();
        if (g_log_fd >= 0) {
            _ = std.os.linux.close(g_log_fd);
            g_log_fd = -1;
        }
        g_log_path_len = 0;
        g_file_disabled_by_user = true;
        return true;
    }

    const p = clean.?;
    const new_fd = openAppendFd(p);
    if (new_fd < 0) return false;

    g_file_lock.lock();
    defer g_file_lock.unlock();

    if (g_log_fd >= 0) {
        _ = std.os.linux.close(g_log_fd);
    }
    g_log_fd = new_fd;
    @memcpy(g_log_path_buf[0..p.len], p);
    g_log_path_buf[p.len] = 0;
    g_log_path_len = p.len;
    g_file_disabled_by_user = false;
    g_file_bytes_written = 0;
    g_file_limit_hit = false;

    g_ring_lock.lock();
    g_file_replay_ceiling = g_ring_seq;
    g_ring_lock.unlock();

    writeSessionHeaderLocked(new_fd, nowRealtimeMs());
    return true;
}

pub fn getFileSinkPath(out_buf: []u8) []const u8 {
    g_file_lock.lock();
    defer g_file_lock.unlock();
    if (g_log_fd < 0 or g_log_path_len == 0) return &.{};
    const n = @min(g_log_path_len, out_buf.len);
    @memcpy(out_buf[0..n], g_log_path_buf[0..n]);
    return out_buf[0..n];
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

const SanitizedMsg = struct {
    slice: []const u8,
    owned: ?[]u8,

    fn deinit(self: SanitizedMsg) void {
        if (self.owned) |buf| allocator.free(buf);
    }
};

fn sanitizeNul(msg: []const u8) SanitizedMsg {
    const first = std.mem.indexOfScalar(u8, msg, 0) orelse {
        return .{ .slice = msg, .owned = null };
    };
    var nul_count: usize = 1;
    for (msg[first + 1 ..]) |c| {
        if (c == 0) nul_count += 1;
    }
    const buf = allocator.alloc(u8, msg.len + nul_count) catch {
        return .{ .slice = msg[0..first], .owned = null };
    };
    var out_i: usize = 0;
    for (msg) |c| {
        if (c == 0) {
            buf[out_i] = '\\';
            buf[out_i + 1] = '0';
            out_i += 2;
        } else {
            buf[out_i] = c;
            out_i += 1;
        }
    }
    return .{ .slice = buf[0..out_i], .owned = buf };
}

pub fn printRaw(priority: c_int, tag: [*:0]const u8, msg: []const u8) void {
    const san = sanitizeNul(msg);
    defer san.deinit();
    const clean = san.slice;

    pushRingLine(priority, tag, clean);

    const LOGCAT_SAFE_MAX: usize = 940;
    const LOGCAT_TRUNC_SUFFIX = " ... [logcat truncated; see session .log]";

    if (clean.len > LOGCAT_SAFE_MAX) {
        const buf = allocator.allocSentinel(u8, LOGCAT_SAFE_MAX + LOGCAT_TRUNC_SUFFIX.len, 0) catch return;
        defer allocator.free(buf);
        @memcpy(buf[0..LOGCAT_SAFE_MAX], clean[0..LOGCAT_SAFE_MAX]);
        @memcpy(buf[LOGCAT_SAFE_MAX..][0..LOGCAT_TRUNC_SUFFIX.len], LOGCAT_TRUNC_SUFFIX);
        _ = __android_log_print(priority, tag, "%s", buf.ptr);
        return;
    }

    var stack_buf: [1024]u8 = undefined;
    if (clean.len < stack_buf.len) {
        const dst = stack_buf[0..];
        @memcpy(dst[0..clean.len], clean);
        dst[clean.len] = 0;
        _ = __android_log_print(priority, tag, "%s", @as([*:0]const u8, @ptrCast(dst.ptr)));
        return;
    }

    const heap_msg = allocator.dupeSentinel(u8, clean, 0) catch return;
    defer allocator.free(heap_msg);
    _ = __android_log_print(priority, tag, "%s", heap_msg.ptr);
}

fn _log_(
    priority: c_int,
    tag: [*:0]const u8,
    comptime fmt: []const u8,
    args: anytype,
) void {
    const message = std.fmt.allocPrint(
        allocator,
        fmt,
        args,
    ) catch {
        return;
    };
    defer allocator.free(message);

    const san = sanitizeNul(message);
    defer san.deinit();
    const clean = san.slice;

    pushRingLine(priority, tag, clean);

    const z_msg = allocator.dupeSentinel(u8, clean, 0) catch return;
    defer allocator.free(z_msg);

    _ = __android_log_print(
        priority,
        tag,
        "%s",
        z_msg.ptr,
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
