const std = @import("std");
const builtin = @import("builtin");
const sync = @import("../core/sync.zig");

const is_android = builtin.abi == .android or builtin.abi == .androideabi;

pub const PRIO_VERBOSE: c_int = 2;
pub const PRIO_DEBUG: c_int = 3;
pub const PRIO_INFO: c_int = 4;
pub const PRIO_WARN: c_int = 5;
pub const PRIO_ERROR: c_int = 6;

extern fn __android_log_print(prio: c_int, tag: [*:0]const u8, fmt: [*:0]const u8, ...) c_int;

const allocator = std.heap.page_allocator;

// ==================== 线程安全日志环形缓冲区（供 Ui.LogView 实时读取与启动早日志回放） ====================

const RING_CAP: usize = 512;
const RING_LINE_MAX: usize = 2048;
const MAX_LOG_FILE_BYTES: usize = 16 * 1024 * 1024;
const LOGCAT_CHUNK_MAX: usize = 3600;
const LOGCAT_MAX_CHUNKS: usize = 64;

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
var g_emergency_fd: std.atomic.Value(i32) = .init(-1);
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
    g_emergency_fd.store(new_fd, .release);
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
        g_emergency_fd.store(-1, .release);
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

    const old_fd = g_log_fd;
    g_log_fd = new_fd;
    g_emergency_fd.store(new_fd, .release);
    if (old_fd >= 0) {
        _ = std.os.linux.close(old_fd);
    }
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

/// Lock-free, async-signal-safe emergency write directly to the active session log fd.
/// Intentionally bypasses `g_file_lock`, `g_ring_lock`, and the 16MB soft cap so crash details
/// are preserved even when locks are contended or a noisy script filled the log cap.
pub fn writeEmergencyRaw(data: []const u8) void {
    const fd = g_emergency_fd.load(.acquire);
    if (fd < 0 or data.len == 0) return;
    _ = writeRawAll(fd, data);
}

/// Write a crash/emergency block straight to the session log file and mirror chunks to logcat.
pub fn writeEmergencyBlock(tag: [*:0]const u8, body: []const u8) void {
    if (body.len == 0) return;
    writeEmergencyRaw(body);
    if (body[body.len - 1] != '\n') {
        writeEmergencyRaw("\n");
    }
    if (!is_android) return;

    var offset: usize = 0;
    var chunks: usize = 0;
    while (offset < body.len) {
        if (chunks >= LOGCAT_MAX_CHUNKS) {
            writeAndroidLogLine(PRIO_ERROR, tag, "... [logcat chunk limit reached; full crash block in session .log]");
            break;
        }
        const remaining = body.len - offset;
        if (remaining <= LOGCAT_CHUNK_MAX) {
            writeAndroidLogLine(PRIO_ERROR, tag, body[offset..]);
            break;
        }
        var cut = LOGCAT_CHUNK_MAX;
        const window = body[offset .. offset + LOGCAT_CHUNK_MAX];
        if (std.mem.lastIndexOfScalar(u8, window[LOGCAT_CHUNK_MAX / 2 ..], '\n')) |rel_nl| {
            cut = LOGCAT_CHUNK_MAX / 2 + rel_nl;
            writeAndroidLogLine(PRIO_ERROR, tag, body[offset .. offset + cut]);
            offset += cut + 1;
        } else {
            writeAndroidLogLine(PRIO_ERROR, tag, body[offset .. offset + cut]);
            offset += cut;
        }
        chunks += 1;
    }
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

fn appendJsonStr(out: *std.ArrayList(u8), a: std.mem.Allocator, s: []const u8) !void {
    try out.append(a, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try out.appendSlice(a, "\\\""),
            '\\' => try out.appendSlice(a, "\\\\"),
            '\n' => try out.appendSlice(a, "\\n"),
            '\r' => try out.appendSlice(a, "\\r"),
            '\t' => try out.appendSlice(a, "\\t"),
            else => {
                if (ch < 0x20) {
                    var b: [6]u8 = undefined;
                    const esc = std.fmt.bufPrint(&b, "\\u{x:0>4}", .{ch}) catch "\\u0020";
                    try out.appendSlice(a, esc);
                } else {
                    try out.append(a, ch);
                }
            },
        }
    }
    try out.append(a, '"');
}

pub fn copyRingJsonSince(alloc: std.mem.Allocator, since_seq: u64) []u8 {
    var out: std.ArrayList(u8) = .empty;

    g_ring_lock.lock();
    const latest = g_ring_seq;
    var hdr_buf: [64]u8 = undefined;
    const hdr = std.fmt.bufPrint(&hdr_buf, "{{\"lastSeq\":{d},\"lines\":[", .{latest}) catch "{\"lastSeq\":0,\"lines\":[";
    out.appendSlice(alloc, hdr) catch {
        g_ring_lock.unlock();
        return out.toOwnedSlice(alloc) catch &.{};
    };

    if (latest > since_seq) {
        const start_seq = if (latest > RING_CAP and since_seq < latest - RING_CAP)
            latest - RING_CAP + 1
        else
            since_seq + 1;
        var s = start_seq;
        var first = true;
        while (s <= latest) : (s += 1) {
            const idx: usize = @intCast((s - 1) % RING_CAP);
            const slot = &g_ring_slots[idx];
            if (slot.seq == s and slot.len > 0) {
                if (!first) out.append(alloc, ',') catch break;
                first = false;
                var row_hdr: [96]u8 = undefined;
                const lvl = prioChar(slot.prio);
                const rh = std.fmt.bufPrint(&row_hdr, "{{\"seq\":{d},\"level\":\"{c}\",\"tag\":", .{ s, lvl }) catch break;
                out.appendSlice(alloc, rh) catch break;
                appendJsonStr(&out, alloc, slot.tag_buf[0..slot.tag_len]) catch break;
                out.appendSlice(alloc, ",\"msg\":") catch break;
                appendJsonStr(&out, alloc, slot.buf[0..slot.len]) catch break;
                out.append(alloc, '}') catch break;
            }
        }
    }
    g_ring_lock.unlock();

    out.appendSlice(alloc, "]}") catch {};
    return out.toOwnedSlice(alloc) catch &.{};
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

fn writeAndroidLogLine(priority: c_int, tag: [*:0]const u8, text: []const u8) void {
    if (!is_android) return;
    var stack_buf: [4096]u8 = undefined;
    if (text.len < stack_buf.len) {
        @memcpy(stack_buf[0..text.len], text);
        stack_buf[text.len] = 0;
        _ = __android_log_print(priority, tag, "%s", @as([*:0]const u8, @ptrCast(stack_buf[0..].ptr)));
        return;
    }
    const heap_msg = allocator.dupeSentinel(u8, text, 0) catch return;
    defer allocator.free(heap_msg);
    _ = __android_log_print(priority, tag, "%s", heap_msg.ptr);
}

pub fn printRaw(priority: c_int, tag: [*:0]const u8, msg: []const u8) void {
    const san = sanitizeNul(msg);
    defer san.deinit();
    const clean = san.slice;

    pushRingLine(priority, tag, clean);
    if (!is_android) return;

    if (clean.len <= LOGCAT_CHUNK_MAX) {
        writeAndroidLogLine(priority, tag, clean);
        return;
    }

    var offset: usize = 0;
    var chunks: usize = 0;
    while (offset < clean.len) {
        if (chunks >= LOGCAT_MAX_CHUNKS) {
            writeAndroidLogLine(priority, tag, "... [logcat chunk limit reached; full output in session .log]");
            break;
        }
        const remaining = clean.len - offset;
        if (remaining <= LOGCAT_CHUNK_MAX) {
            writeAndroidLogLine(priority, tag, clean[offset..]);
            break;
        }
        var cut = LOGCAT_CHUNK_MAX;
        const window = clean[offset .. offset + LOGCAT_CHUNK_MAX];
        if (std.mem.lastIndexOfScalar(u8, window[LOGCAT_CHUNK_MAX / 2 ..], '\n')) |rel_nl| {
            cut = LOGCAT_CHUNK_MAX / 2 + rel_nl;
            writeAndroidLogLine(priority, tag, clean[offset .. offset + cut]);
            offset += cut + 1;
        } else {
            writeAndroidLogLine(priority, tag, clean[offset .. offset + cut]);
            offset += cut;
        }
        chunks += 1;
    }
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
    if (!is_android) return;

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

// ==================== 高频 Hook 报错折叠节流 ====================

const ERROR_BUCKETS: usize = 16;
const FOLD_WINDOW_MS: i64 = 5000;
const FOLD_MAX_SUPPRESSED: u32 = 1000;

const ErrorBucket = struct {
    in_use: bool = false,
    hash: u64 = 0,
    count: u64 = 0,
    suppressed: u32 = 0,
    last_emit_ms: i64 = 0,
    last_seen_seq: u64 = 0,
};

const ErrorThrottleAction = enum {
    emit_full,
    emit_folding_notice,
    suppress,
    emit_summary,
};

const ErrorThrottleResult = struct {
    action: ErrorThrottleAction,
    suppressed_count: u32 = 0,
    total_count: u64 = 0,
};

var g_err_throttle_lock: sync.SpinLock = .{};
var g_err_buckets: [ERROR_BUCKETS]ErrorBucket = @splat(.{});
var g_err_seen_seq: u64 = 0;

fn hashErrorKey(source: []const u8, err_msg: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (source) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    h ^= 0xff;
    h *%= 0x100000001b3;
    const prefix = err_msg[0..@min(err_msg.len, 256)];
    for (prefix) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

fn decideThrottle(
    buckets: []ErrorBucket,
    seq_counter: *u64,
    hash: u64,
    now_ms: i64,
) ErrorThrottleResult {
    seq_counter.* += 1;
    const seq = seq_counter.*;

    var target_idx: ?usize = null;
    var empty_idx: ?usize = null;
    var oldest_idx: usize = 0;
    var oldest_seq: u64 = std.math.maxInt(u64);

    for (buckets, 0..) |b, idx| {
        if (b.in_use) {
            if (b.hash == hash) {
                target_idx = idx;
                break;
            }
            if (b.last_seen_seq < oldest_seq) {
                oldest_seq = b.last_seen_seq;
                oldest_idx = idx;
            }
        } else if (empty_idx == null) {
            empty_idx = idx;
        }
    }

    const slot_idx = target_idx orelse (empty_idx orelse oldest_idx);
    var b = &buckets[slot_idx];
    if (!b.in_use or b.hash != hash) {
        b.* = .{
            .in_use = true,
            .hash = hash,
            .count = 0,
            .suppressed = 0,
            .last_emit_ms = now_ms,
            .last_seen_seq = seq,
        };
    }

    b.count += 1;
    b.last_seen_seq = seq;

    if (b.count <= 3) {
        b.last_emit_ms = now_ms;
        return .{ .action = .emit_full, .total_count = b.count };
    }
    if (b.count == 4) {
        b.last_emit_ms = now_ms;
        return .{ .action = .emit_folding_notice, .total_count = b.count };
    }

    b.suppressed += 1;
    if ((now_ms - b.last_emit_ms) >= FOLD_WINDOW_MS or b.suppressed >= FOLD_MAX_SUPPRESSED) {
        const sup = b.suppressed;
        b.suppressed = 0;
        b.last_emit_ms = now_ms;
        return .{
            .action = .emit_summary,
            .suppressed_count = sup,
            .total_count = b.count,
        };
    }
    return .{ .action = .suppress, .total_count = b.count };
}

fn firstLinePreview(msg: []const u8) []const u8 {
    const nl = std.mem.indexOfAny(u8, msg, "\r\n") orelse msg.len;
    return msg[0..@min(nl, 160)];
}

pub fn eThrottled(tag: [*:0]const u8, source: []const u8, err_msg: []const u8) void {
    const h = hashErrorKey(source, err_msg);
    const now_ms = nowRealtimeMs();

    g_err_throttle_lock.lock();
    const res = decideThrottle(&g_err_buckets, &g_err_seen_seq, h, now_ms);
    g_err_throttle_lock.unlock();

    switch (res.action) {
        .emit_full => e(tag, "{s}: {s}", .{ source, err_msg }),
        .emit_folding_notice => e(tag, "{s}: {s} [repeated 4x; folding identical errors for 5s]", .{ source, err_msg }),
        .emit_summary => {
            const preview = firstLinePreview(err_msg);
            e(tag, "{s}: (folded {d} identical error(s), total={d}) {s}", .{
                source,
                res.suppressed_count,
                res.total_count,
                preview,
            });
        },
        .suppress => {},
    }
}

test "log error throttle folds repeated identical errors" {
    var buckets: [ERROR_BUCKETS]ErrorBucket = @splat(.{});
    var seq: u64 = 0;
    const h = hashErrorKey("Java hook error", "attempt to index nil value\nstack traceback:\n\tfoo:1");

    try std.testing.expectEqual(ErrorThrottleAction.emit_full, decideThrottle(&buckets, &seq, h, 1000).action);
    try std.testing.expectEqual(ErrorThrottleAction.emit_full, decideThrottle(&buckets, &seq, h, 1010).action);
    try std.testing.expectEqual(ErrorThrottleAction.emit_full, decideThrottle(&buckets, &seq, h, 1020).action);
    try std.testing.expectEqual(ErrorThrottleAction.emit_folding_notice, decideThrottle(&buckets, &seq, h, 1030).action);
    try std.testing.expectEqual(ErrorThrottleAction.suppress, decideThrottle(&buckets, &seq, h, 1500).action);
    try std.testing.expectEqual(ErrorThrottleAction.suppress, decideThrottle(&buckets, &seq, h, 2000).action);

    const summary = decideThrottle(&buckets, &seq, h, 6500);
    try std.testing.expectEqual(ErrorThrottleAction.emit_summary, summary.action);
    try std.testing.expectEqual(@as(u32, 3), summary.suppressed_count);
    try std.testing.expectEqual(@as(u64, 7), summary.total_count);
}

test "writeEmergencyRaw writes lock-free to active fd and no-ops when unset" {
    const prev = g_emergency_fd.swap(-1, .acq_rel);
    defer g_emergency_fd.store(prev, .release);

    // Safe no-op when no fd is active
    writeEmergencyRaw("should-not-crash\n");

    var pipe_fds: [2]i32 = undefined;
    const prc = std.os.linux.pipe2(&pipe_fds, .{ .CLOEXEC = true });
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(prc));
    defer _ = std.os.linux.close(pipe_fds[0]);
    defer _ = std.os.linux.close(pipe_fds[1]);

    g_emergency_fd.store(pipe_fds[1], .release);
    const payload = "=== CRASH TEST ===\n";
    writeEmergencyRaw(payload);

    var buf: [64]u8 = undefined;
    const n = std.os.linux.read(pipe_fds[0], &buf, buf.len);
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(n));
    try std.testing.expectEqualStrings(payload, buf[0..n]);
}
