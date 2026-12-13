//! 实验性页保护内存断点（Page-Guard Watchpoint）：
//! - 通过 `mprotect` 去掉目标页写/读写权限，并在 `SIGSEGV` 处理函数中异步安全地：
//!   1. 恢复目标页原始权限（让原指令立即重新执行，无需模拟指令）；
//!   2. 若命中目标地址范围 `[addr, addr + size)`，无锁写入环形缓冲区；
//!   3. 后台调度线程统一加全局 Lua 锁回调 Lua `cb(event)`（含 `pc`/`lr`/`tid`/符号与 ARM64 单条反汇编），并按间隔自动重新设防。
//! - 严格仅使用 32 位原子原语以兼容 32 位 Android ABI，并内置共享页误触发熔断与可执行/栈/引擎内部页安全校验。
const std = @import("std");
const builtin = @import("builtin");
const bionic = @import("../head/bionic.zig");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const memory = @import("../memory/mod.zig");
const ring_core = @import("../core/watchpoint_ring.zig");

const TAG: [*:0]const u8 = "Splyra";

pub const MAX_WATCHES = ring_core.MAX_WATCHES;
pub const EVENT_RING_CAP = ring_core.EVENT_RING_CAP;
pub const FALSE_HIT_LIMIT = ring_core.FALSE_HIT_LIMIT;
pub const WatchMode = ring_core.WatchMode;
pub const WatchEvent = ring_core.WatchEvent;
pub const EventRing = ring_core.EventRing;
pub const pageAlignedRange = ring_core.pageAlignedRange;
pub const rangesOverlap = ring_core.rangesOverlap;
pub const extractPcLr = ring_core.extractPcLr;
pub const untagUserAddr = ring_core.untagUserAddr;

comptime {
    const expected_sigaction_size: usize = if (@sizeOf(usize) == 8) 32 else 16;
    if (@sizeOf(bionic.Sigaction) != expected_sigaction_size) {
        @compileError("bionic.Sigaction size mismatch with Android NDK");
    }
}

pub const WatchError = error{
    InvalidAddress,
    InvalidSize,
    PageNotFound,
    ExecutablePageForbidden,
    InconsistentPagePerms,
    InternalOrStackPageForbidden,
    PageAlreadyWatched,
    NotWritable,
    SlotPoolFull,
    SigactionFailed,
    DispatcherThreadFailed,
    ProtectFailed,
};

pub const WatchSlot = struct {
    active: std.atomic.Value(bool) = .init(false),
    armed: std.atomic.Value(bool) = .init(false),
    needs_rearm: std.atomic.Value(bool) = .init(false),
    auto_paused: std.atomic.Value(bool) = .init(false),
    mode: WatchMode = .write,
    once: bool = false,
    addr: usize = 0,
    size: usize = 0,
    page_start: usize = 0,
    page_end: usize = 0,
    orig_prot: c_int = 0,
    guard_prot: c_int = 0,
    max_hits: u32 = 0,
    hit_count: std.atomic.Value(u32) = .init(0),
    false_hits: std.atomic.Value(u32) = .init(0),
    cb_ref: c_int = lua.LUA_NOREF,
};

var g_watches: [MAX_WATCHES]WatchSlot = @splat(.{});
var g_event_ring: EventRing = .{};
var g_sig_installed: std.atomic.Value(bool) = .init(false);
var g_dispatcher_started: std.atomic.Value(bool) = .init(false);
var g_prev_sigsegv: bionic.Sigaction = .{};

fn forwardToPreviousHandler(sig: c_int, info: *const std.os.linux.siginfo_t, uctx: ?*anyopaque) void {
    const prev_fn_ptr = g_prev_sigsegv.sa_action orelse {
        const dfl: bionic.Sigaction = .{ .sa_action = null };
        _ = bionic.sigaction(bionic.SIGSEGV, &dfl, null);
        return;
    };
    const raw_addr = @intFromPtr(prev_fn_ptr);
    if (raw_addr == 0 or raw_addr == 1) {
        // SIG_DFL (0) / SIG_IGN (1)
        const dfl: bionic.Sigaction = .{ .sa_action = null };
        _ = bionic.sigaction(bionic.SIGSEGV, &dfl, null);
        return;
    }
    if ((g_prev_sigsegv.sa_flags & bionic.SA_SIGINFO) != 0) {
        const FnSigAction = *const fn (c_int, *const std.os.linux.siginfo_t, ?*anyopaque) callconv(.c) void;
        const cb: FnSigAction = @ptrCast(@alignCast(prev_fn_ptr));
        cb(sig, info, uctx);
    } else {
        const FnHandler = *const fn (c_int) callconv(.c) void;
        const cb: FnHandler = @ptrCast(@alignCast(prev_fn_ptr));
        cb(sig);
    }
}

fn rawMprotect(start: usize, len: usize, prot: c_int) void {
    if (builtin.os.tag == .linux) {
        _ = std.os.linux.mprotect(@ptrFromInt(start), len, @bitCast(prot));
    }
}

fn sigsegvHandler(sig: c_int, info: *const std.os.linux.siginfo_t, uctx: ?*anyopaque) callconv(.c) void {
    const fault_addr = untagUserAddr(@intFromPtr(info.fields.sigfault.addr));

    for (&g_watches, 0..) |*w, slot_idx| {
        if (!w.active.load(.acquire)) continue;
        if (fault_addr < w.page_start or fault_addr >= w.page_end) continue;

        // 立刻还原页面原始权限，使原指令从 handler 返回后无感重执行
        rawMprotect(w.page_start, w.page_end - w.page_start, w.orig_prot);
        w.armed.store(false, .release);

        const in_target = fault_addr >= w.addr and fault_addr < (w.addr +% w.size);
        if (in_target) {
            const hit_num = w.hit_count.fetchAdd(1, .monotonic) + 1;
            const pc_lr = extractPcLr(uctx);
            const tid: i32 = if (builtin.os.tag == .linux) @intCast(std.os.linux.gettid()) else 0;
            _ = g_event_ring.push(.{
                .slot = @intCast(slot_idx),
                .mode = w.mode,
                .hit_seq = hit_num,
                .tid = tid,
                .watch_addr = w.addr,
                .watch_size = w.size,
                .fault_addr = fault_addr,
                .pc = pc_lr.pc,
                .lr = pc_lr.lr,
            });
            const hit_limit_reached = w.once or (w.max_hits > 0 and hit_num >= w.max_hits);
            if (hit_limit_reached) {
                w.active.store(false, .release);
                w.needs_rearm.store(false, .release);
            } else {
                w.needs_rearm.store(true, .release);
            }
        } else {
            const fhits = w.false_hits.fetchAdd(1, .monotonic) + 1;
            if (fhits >= FALSE_HIT_LIMIT) {
                w.auto_paused.store(true, .release);
                w.needs_rearm.store(false, .release);
            } else {
                w.needs_rearm.store(true, .release);
            }
        }
        return;
    }

    forwardToPreviousHandler(sig, info, uctx);
}

pub const DispatchFn = *const fn (ev: WatchEvent, cb_ref: c_int) void;
var g_dispatch_fn: ?DispatchFn = null;

pub fn setDispatcherHandler(cb: DispatchFn) void {
    g_dispatch_fn = cb;
}

fn watchDispatcherThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    while (true) {
        var any_active = false;
        while (g_event_ring.pop()) |ev| {
            const w = &g_watches[ev.slot];
            if (g_dispatch_fn) |dfn| {
                dfn(ev, w.cb_ref);
            }
        }

        for (&g_watches) |*w| {
            if (!w.active.load(.acquire)) continue;
            any_active = true;
            if (w.needs_rearm.swap(false, .acq_rel) and !w.auto_paused.load(.acquire)) {
                if (w.active.load(.acquire)) {
                    _ = bionic.mprotect(@ptrFromInt(w.page_start), w.page_end - w.page_start, w.guard_prot);
                    w.armed.store(true, .release);
                }
            }
        }

        const ts = bionic.Timespec{
            .tv_sec = 0,
            .tv_nsec = if (any_active) 5_000_000 else 40_000_000,
        };
        _ = bionic.nanosleep(&ts, null);
    }
    return null;
}

fn ensureSignalAndDispatcher() WatchError!void {
    if (!g_sig_installed.load(.acquire)) {
        const act = bionic.Sigaction{
            .sa_flags = bionic.SA_SIGINFO | bionic.SA_ONSTACK,
            .sa_action = @ptrCast(&sigsegvHandler),
        };
        if (bionic.sigaction(bionic.SIGSEGV, &act, &g_prev_sigsegv) != 0) {
            return error.SigactionFailed;
        }
        g_sig_installed.store(true, .release);
    }

    if (!g_dispatcher_started.load(.acquire)) {
        var tid: usize = 0;
        if (bionic.pthread_create(&tid, null, watchDispatcherThread, null) != 0) {
            return error.DispatcherThreadFailed;
        }
        _ = bionic.pthread_detach(tid);
        g_dispatcher_started.store(true, .release);
    }
}

pub fn addWatch(
    addr_raw: usize,
    size: usize,
    mode: WatchMode,
    once: bool,
    max_hits: u32,
    cb_ref: c_int,
) WatchError!usize {
    const addr = untagUserAddr(addr_raw);
    if (addr == 0) return error.InvalidAddress;
    if (size == 0 or size > 65536) return error.InvalidSize;

    const ps = memory.io.pageSize();
    const pr = pageAlignedRange(addr, size, ps) orelse return error.InvalidAddress;

    // 禁止监控自身全局表、事件环或当前调用栈所在邻近页面，防止处理器重入触发双重缺页崩溃
    var stack_probe: usize = 0;
    const stack_addr = @intFromPtr(&stack_probe);
    const stack_lo = stack_addr -| 65536;
    const stack_hi = stack_addr +| 65536;
    if (rangesOverlap(pr.start, pr.end, stack_lo, stack_hi)) {
        return error.InternalOrStackPageForbidden;
    }
    const self_lo = memory.io.pageAlignDown(@intFromPtr(&g_watches), ps);
    const self_hi = std.mem.alignForward(usize, @intFromPtr(&g_prev_sigsegv) + @sizeOf(bionic.Sigaction), ps);
    if (rangesOverlap(pr.start, pr.end, self_lo, self_hi)) {
        return error.InternalOrStackPageForbidden;
    }

    // 校验目标范围内每一页均有映射、权限一致、且不含可执行代码页
    var cur = pr.start;
    var expected_prot: ?c_int = null;
    while (cur < pr.end) {
        const m = memory.maps.findMapByAddress(cur) orelse return error.PageNotFound;
        if (m.isExecutable()) return error.ExecutablePageForbidden;
        const m_prot = m.toProt();
        if (expected_prot) |ep| {
            if (ep != m_prot) return error.InconsistentPagePerms;
        } else {
            expected_prot = m_prot;
        }
        cur = m.end;
    }

    const orig_prot = expected_prot orelse return error.PageNotFound;
    if (mode == .write and (orig_prot & memory.maps.PROT_WRITE) == 0) {
        return error.NotWritable;
    }
    const guard_prot: c_int = switch (mode) {
        .write => orig_prot & ~memory.maps.PROT_WRITE,
        .read, .read_write => memory.io.PROT_NONE,
    };

    var free_slot: ?usize = null;
    for (&g_watches, 0..) |*w, i| {
        if (w.active.load(.acquire)) {
            if (rangesOverlap(pr.start, pr.end, w.page_start, w.page_end)) {
                return error.PageAlreadyWatched;
            }
        } else if (free_slot == null) {
            free_slot = i;
        }
    }
    const slot_idx = free_slot orelse return error.SlotPoolFull;

    try ensureSignalAndDispatcher();

    const w = &g_watches[slot_idx];
    w.mode = mode;
    w.once = once;
    w.addr = addr;
    w.size = size;
    w.page_start = pr.start;
    w.page_end = pr.end;
    w.orig_prot = orig_prot;
    w.guard_prot = guard_prot;
    w.max_hits = max_hits;
    w.hit_count.store(0, .release);
    w.false_hits.store(0, .release);
    w.auto_paused.store(false, .release);
    w.needs_rearm.store(false, .release);
    w.cb_ref = cb_ref;
    w.active.store(true, .release);

    if (bionic.mprotect(@ptrFromInt(pr.start), pr.end - pr.start, guard_prot) != 0) {
        w.active.store(false, .release);
        return error.ProtectFailed;
    }
    w.armed.store(true, .release);
    log.i(TAG, "[Native.watch] armed slot={d} addr=0x{x}..0x{x} page=0x{x}..0x{x} mode={s}", .{
        slot_idx,
        addr,
        addr + size,
        pr.start,
        pr.end,
        mode.name(),
    });
    return slot_idx;
}

pub fn setWatchEnabled(slot_idx: usize, enable: bool) bool {
    if (slot_idx >= MAX_WATCHES) return false;
    const w = &g_watches[slot_idx];
    if (w.page_end <= w.page_start) return false;

    if (!enable) {
        w.active.store(false, .release);
        w.needs_rearm.store(false, .release);
        w.armed.store(false, .release);
        _ = bionic.mprotect(@ptrFromInt(w.page_start), w.page_end - w.page_start, w.orig_prot);
        return true;
    }

    w.auto_paused.store(false, .release);
    w.false_hits.store(0, .release);
    w.needs_rearm.store(false, .release);
    w.active.store(true, .release);
    if (bionic.mprotect(@ptrFromInt(w.page_start), w.page_end - w.page_start, w.guard_prot) == 0) {
        w.armed.store(true, .release);
        return true;
    }
    w.active.store(false, .release);
    return false;
}

pub fn rearmWatch(slot_idx: usize) bool {
    if (slot_idx >= MAX_WATCHES) return false;
    const w = &g_watches[slot_idx];
    if (!w.active.load(.acquire) or w.page_end <= w.page_start) return false;
    w.auto_paused.store(false, .release);
    w.false_hits.store(0, .release);
    w.needs_rearm.store(false, .release);
    if (bionic.mprotect(@ptrFromInt(w.page_start), w.page_end - w.page_start, w.guard_prot) == 0) {
        w.armed.store(true, .release);
        return true;
    }
    return false;
}

pub fn removeWatch(slot_idx: usize, L: ?*lua.lua_State) bool {
    if (slot_idx >= MAX_WATCHES) return false;
    const w = &g_watches[slot_idx];
    const had_page = w.page_end > w.page_start;
    w.active.store(false, .release);
    w.needs_rearm.store(false, .release);
    w.armed.store(false, .release);
    if (had_page) {
        _ = bionic.mprotect(@ptrFromInt(w.page_start), w.page_end - w.page_start, w.orig_prot);
    }
    if (L) |state| {
        if (w.cb_ref != lua.LUA_NOREF) {
            lua.luaL_unref(state, lua.LUA_REGISTRYINDEX, w.cb_ref);
            w.cb_ref = lua.LUA_NOREF;
        }
    }
    w.page_start = 0;
    w.page_end = 0;
    w.addr = 0;
    w.size = 0;
    return had_page;
}

pub fn isWatchActive(slot_idx: usize) bool {
    if (slot_idx >= MAX_WATCHES) return false;
    return g_watches[slot_idx].active.load(.acquire);
}

pub fn isWatchRemoved(slot_idx: usize) bool {
    if (slot_idx >= MAX_WATCHES) return true;
    const w = &g_watches[slot_idx];
    return w.page_end <= w.page_start;
}

pub fn watchHits(slot_idx: usize) u32 {
    if (slot_idx >= MAX_WATCHES) return 0;
    return g_watches[slot_idx].hit_count.load(.acquire);
}
