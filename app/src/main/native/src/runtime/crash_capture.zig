//! L3 Native fatal signal crash capture (opt-in, disabled by default).
//! - Installed only when `Log.enableCrashCapture()` is explicitly called, leaving zero
//!   `sigaction` footprint in anti-tamper targets when unused.
//! - Uses a static BSS `sigaltstack` so stack-overflow SIGSEGV can execute safely.
//! - Calls Bionic `sigaction` so Android's `libsigchain` runs ART's FaultManager first.
//! - The signal handler is strictly async-signal-safe: zero heap allocations, zero `dladdr`
//!   (avoids `g_dl_mutex` deadlock), zero JNI/Lua calls, and zero spinlocks.
const std = @import("std");
const builtin = @import("builtin");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const watchpoint_ring = @import("../core/watchpoint_ring.zig");

pub const SLOT_SIGSEGV: usize = 0;
pub const SLOT_SIGBUS: usize = 1;
pub const SLOT_SIGILL: usize = 2;
pub const SLOT_SIGABRT: usize = 3;
pub const SLOT_SIGFPE: usize = 4;
pub const SLOT_SIGTRAP: usize = 5;

pub const MASK_SIGSEGV: u32 = 1 << SLOT_SIGSEGV;
pub const MASK_SIGBUS: u32 = 1 << SLOT_SIGBUS;
pub const MASK_SIGILL: u32 = 1 << SLOT_SIGILL;
pub const MASK_SIGABRT: u32 = 1 << SLOT_SIGABRT;
pub const MASK_SIGFPE: u32 = 1 << SLOT_SIGFPE;
pub const MASK_SIGTRAP: u32 = 1 << SLOT_SIGTRAP;

pub const DEFAULT_MASK: u32 = MASK_SIGSEGV | MASK_SIGBUS | MASK_SIGILL | MASK_SIGABRT | MASK_SIGFPE;
pub const MAX_BACKTRACE_FRAMES: usize = 16;

const MANAGED_SIGS = [_]c_int{
    bionic.SIGSEGV,
    bionic.SIGBUS,
    bionic.SIGILL,
    bionic.SIGABRT,
    bionic.SIGFPE,
    bionic.SIGTRAP,
};

pub const Config = struct {
    mask: u32 = DEFAULT_MASK,
    max_frames: u32 = 8,
};

pub const CaptureError = error{
    EmptySignalSet,
    SigactionFailed,
};

var g_alt_stack: [64 * 1024]u8 align(16) = undefined;
var g_prev_actions: [MANAGED_SIGS.len]bionic.Sigaction = @splat(.{});
var g_enabled: std.atomic.Value(bool) = .init(false);
var g_installed_mask: std.atomic.Value(u32) = .init(0);
var g_max_frames: std.atomic.Value(u32) = .init(8);
var g_in_crash: std.atomic.Value(bool) = .init(false);

pub fn isEnabled() bool {
    return g_enabled.load(.acquire);
}

pub fn installedMask() u32 {
    return g_installed_mask.load(.acquire);
}

pub fn signalBitForNumber(sig: c_int) ?u32 {
    return switch (sig) {
        bionic.SIGSEGV => MASK_SIGSEGV,
        bionic.SIGBUS => MASK_SIGBUS,
        bionic.SIGILL => MASK_SIGILL,
        bionic.SIGABRT => MASK_SIGABRT,
        bionic.SIGFPE => MASK_SIGFPE,
        bionic.SIGTRAP => MASK_SIGTRAP,
        else => null,
    };
}

pub fn signalBitForName(name: []const u8) ?u32 {
    if (std.ascii.eqlIgnoreCase(name, "SIGSEGV") or std.ascii.eqlIgnoreCase(name, "SEGV")) return MASK_SIGSEGV;
    if (std.ascii.eqlIgnoreCase(name, "SIGBUS") or std.ascii.eqlIgnoreCase(name, "BUS")) return MASK_SIGBUS;
    if (std.ascii.eqlIgnoreCase(name, "SIGILL") or std.ascii.eqlIgnoreCase(name, "ILL")) return MASK_SIGILL;
    if (std.ascii.eqlIgnoreCase(name, "SIGABRT") or std.ascii.eqlIgnoreCase(name, "ABRT")) return MASK_SIGABRT;
    if (std.ascii.eqlIgnoreCase(name, "SIGFPE") or std.ascii.eqlIgnoreCase(name, "FPE")) return MASK_SIGFPE;
    if (std.ascii.eqlIgnoreCase(name, "SIGTRAP") or std.ascii.eqlIgnoreCase(name, "TRAP")) return MASK_SIGTRAP;
    return null;
}

fn signalName(sig: c_int) []const u8 {
    return switch (sig) {
        bionic.SIGILL => "SIGILL",
        bionic.SIGTRAP => "SIGTRAP",
        bionic.SIGABRT => "SIGABRT",
        bionic.SIGBUS => "SIGBUS",
        bionic.SIGFPE => "SIGFPE",
        bionic.SIGSEGV => "SIGSEGV",
        else => "UNKNOWN",
    };
}

fn signalCodeName(sig: c_int, code: i32) []const u8 {
    return switch (sig) {
        bionic.SIGSEGV => switch (code) {
            1 => "SEGV_MAPERR",
            2 => "SEGV_ACCERR",
            8 => "SEGV_MTEAERR",
            9 => "SEGV_MTESERR",
            else => "",
        },
        bionic.SIGBUS => switch (code) {
            1 => "BUS_ADRALN",
            2 => "BUS_ADRERR",
            3 => "BUS_OBJERR",
            else => "",
        },
        bionic.SIGILL => switch (code) {
            1 => "ILL_ILLOPC",
            2 => "ILL_ILLOPN",
            3 => "ILL_ILLADR",
            4 => "ILL_ILLTRP",
            else => "",
        },
        bionic.SIGFPE => switch (code) {
            1 => "FPE_INTDIV",
            2 => "FPE_INTOVF",
            else => "",
        },
        bionic.SIGTRAP => switch (code) {
            1 => "TRAP_BRKPT",
            2 => "TRAP_TRACE",
            else => "",
        },
        else => if (code == -6) "SI_TKILL" else if (code == -1) "SI_QUEUE" else "",
    };
}

fn slotIndexForSignal(sig: c_int) ?usize {
    for (MANAGED_SIGS, 0..) |s, i| {
        if (s == sig) return i;
    }
    return null;
}

const StackBuf = struct {
    buf: []u8,
    len: usize = 0,

    fn append(self: *StackBuf, s: []const u8) void {
        if (self.len >= self.buf.len) return;
        const n = @min(s.len, self.buf.len - self.len);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            self.buf[self.len + i] = s[i];
        }
        self.len += n;
    }

    fn appendByte(self: *StackBuf, c: u8) void {
        if (self.len < self.buf.len) {
            self.buf[self.len] = c;
            self.len += 1;
        }
    }

    fn appendDecU64(self: *StackBuf, val: u64) void {
        var tmp: [24]u8 = undefined;
        var v = val;
        var i: usize = tmp.len;
        if (v == 0) {
            self.appendByte('0');
            return;
        }
        while (v > 0 and i > 0) {
            i -= 1;
            tmp[i] = '0' + @as(u8, @intCast(v % 10));
            v /= 10;
        }
        self.append(tmp[i..]);
    }

    fn appendDecI64(self: *StackBuf, val: i64) void {
        if (val < 0) {
            self.appendByte('-');
            const mag: u64 = @intCast(-%val);
            self.appendDecU64(mag);
        } else {
            self.appendDecU64(@intCast(val));
        }
    }

    fn appendHex(self: *StackBuf, val: u64) void {
        const hex = "0123456789abcdef";
        var tmp: [16]u8 = undefined;
        var v = val;
        var i: usize = tmp.len;
        if (v == 0) {
            self.append("0x0");
            return;
        }
        while (v > 0 and i > 0) {
            i -= 1;
            tmp[i] = hex[@intCast(v & 0xf)];
            v >>= 4;
        }
        self.append("0x");
        self.append(tmp[i..]);
    }

    fn slice(self: *const StackBuf) []const u8 {
        return self.buf[0..self.len];
    }
};

const RegSnapshot = struct {
    pc: u64 = 0,
    lr: u64 = 0,
    sp: u64 = 0,
    fp: u64 = 0,
    x: [4]u64 = @splat(0),
    has_x: bool = false,
};

fn readRegisters(uctx_raw: ?*anyopaque) RegSnapshot {
    var snap = RegSnapshot{};
    const raw = uctx_raw orelse return snap;
    if (builtin.cpu.arch == .aarch64) {
        // Android NDK <sys/ucontext.h>: aarch64 uc_mcontext starts at offset 176
        const mctx = @intFromPtr(raw) + 176;
        snap.has_x = true;
        inline for (0..4) |i| {
            snap.x[i] = @as(*const u64, @ptrFromInt(mctx + 8 + i * 8)).*;
        }
        snap.fp = @as(*const u64, @ptrFromInt(mctx + 8 + 29 * 8)).*;
        snap.lr = @as(*const u64, @ptrFromInt(mctx + 8 + 30 * 8)).*;
        snap.sp = @as(*const u64, @ptrFromInt(mctx + 8 + 31 * 8)).*;
        snap.pc = @as(*const u64, @ptrFromInt(mctx + 264)).*;
    } else {
        const pl = watchpoint_ring.extractPcLr(uctx_raw);
        snap.pc = @intCast(pl.pc);
        snap.lr = @intCast(pl.lr);
    }
    return snap;
}

const MapsEntry = struct {
    start: u64 = 0,
    end: u64 = 0,
    file_off: u64 = 0,
    name: []const u8 = "",
};

fn parseHexToken(s: []const u8) ?struct { val: u64, rest: []const u8 } {
    var i: usize = 0;
    var val: u64 = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        const d: u64 = if (c >= '0' and c <= '9')
            c - '0'
        else if (c >= 'a' and c <= 'f')
            10 + (c - 'a')
        else if (c >= 'A' and c <= 'F')
            10 + (c - 'A')
        else
            break;
        val = (val << 4) | d;
    }
    if (i == 0) return null;
    return .{ .val = val, .rest = s[i..] };
}

fn pathBasename(path: []const u8) []const u8 {
    var last_slash: ?usize = null;
    for (path, 0..) |c, i| {
        if (c == '/') last_slash = i;
    }
    if (last_slash) |idx| {
        if (idx + 1 < path.len) return path[idx + 1 ..];
    }
    return path;
}

pub fn parseMapsLine(line: []const u8) ?MapsEntry {
    const start_tok = parseHexToken(line) orelse return null;
    if (start_tok.rest.len == 0 or start_tok.rest[0] != '-') return null;
    const end_tok = parseHexToken(start_tok.rest[1..]) orelse return null;
    if (end_tok.rest.len == 0 or end_tok.rest[0] != ' ') return null;

    // Skip permissions token
    var rest = end_tok.rest[1..];
    const sp1 = std.mem.indexOfScalar(u8, rest, ' ') orelse return null;
    rest = rest[sp1 + 1 ..];

    const off_tok = parseHexToken(rest) orelse return null;
    rest = off_tok.rest;

    // Skip dev and inode tokens
    var skipped: usize = 0;
    while (skipped < 2) : (skipped += 1) {
        while (rest.len > 0 and rest[0] == ' ') rest = rest[1..];
        const next_sp = std.mem.indexOfScalar(u8, rest, ' ') orelse {
            rest = "";
            break;
        };
        rest = rest[next_sp..];
    }
    while (rest.len > 0 and rest[0] == ' ') rest = rest[1..];
    return .{
        .start = start_tok.val,
        .end = end_tok.val,
        .file_off = off_tok.val,
        .name = if (rest.len > 0) pathBasename(rest) else "",
    };
}

const ResolvedFrame = struct {
    found: bool = false,
    offset: u64 = 0,
    name_len: usize = 0,
    name_buf: [64]u8 = undefined,
};

fn copyShortName(dst: *[64]u8, src: []const u8) usize {
    const n = @min(src.len, dst.len);
    var i: usize = 0;
    while (i < n) : (i += 1) dst[i] = src[i];
    return n;
}

const MapsScanResult = struct {
    stack_lo: u64 = 0,
    stack_hi: u64 = 0,
};

fn scanMaps(
    addrs: []const u64,
    resolved: []ResolvedFrame,
    stack_probe: u64,
) MapsScanResult {
    var result = MapsScanResult{};
    if (builtin.os.tag != .linux) return result;

    const path_z = "/proc/self/maps\x00";
    const fd_rc = std.os.linux.openat(
        std.os.linux.AT.FDCWD,
        @ptrCast(path_z),
        .{ .ACCMODE = .RDONLY, .CLOEXEC = true },
        0,
    );
    if (std.os.linux.errno(fd_rc) != .SUCCESS) return result;
    const fd: i32 = @intCast(fd_rc);
    defer _ = std.os.linux.close(fd);

    var read_buf: [4096]u8 = undefined;
    var line_buf: [512]u8 = undefined;
    var line_len: usize = 0;
    var discard_line = false;

    while (true) {
        const n_rc = std.os.linux.read(fd, &read_buf, read_buf.len);
        const err = std.os.linux.errno(n_rc);
        if (err == .INTR) continue;
        if (err != .SUCCESS or n_rc == 0) break;

        for (read_buf[0..n_rc]) |ch| {
            if (ch == '\n') {
                if (!discard_line and line_len > 0) {
                    if (parseMapsLine(line_buf[0..line_len])) |entry| {
                        if (stack_probe != 0 and result.stack_lo == 0 and
                            stack_probe >= entry.start and stack_probe < entry.end)
                        {
                            result.stack_lo = entry.start;
                            result.stack_hi = entry.end;
                        }
                        for (addrs, 0..) |raw_addr, i| {
                            if (resolved[i].found or raw_addr == 0) continue;
                            const clean = watchpoint_ring.untagAarch64Addr(raw_addr);
                            if (clean >= entry.start and clean < entry.end) {
                                resolved[i].found = true;
                                resolved[i].offset = (clean - entry.start) + entry.file_off;
                                const label = if (entry.name.len > 0) entry.name else "<anon>";
                                resolved[i].name_len = copyShortName(&resolved[i].name_buf, label);
                            }
                        }
                    }
                }
                line_len = 0;
                discard_line = false;
            } else if (!discard_line) {
                if (line_len < line_buf.len) {
                    line_buf[line_len] = ch;
                    line_len += 1;
                } else {
                    discard_line = true;
                }
            }
        }
    }
    return result;
}

fn appendAddrLine(out: *StackBuf, addr: u64, res: *const ResolvedFrame) void {
    out.appendHex(addr);
    if (res.found) {
        out.append(" (");
        out.append(res.name_buf[0..res.name_len]);
        out.append("+");
        out.appendHex(res.offset);
        out.append(")");
    }
}

fn restoreAndForward(sig: c_int, info: *const std.os.linux.siginfo_t, uctx: ?*anyopaque) void {
    const idx = slotIndexForSignal(sig) orelse {
        const dfl: bionic.Sigaction = .{ .sa_action = null };
        _ = bionic.sigaction(sig, &dfl, null);
        return;
    };
    const prev = g_prev_actions[idx];
    _ = bionic.sigaction(sig, &prev, null);

    const prev_fn_ptr = prev.sa_action orelse {
        // SIG_DFL: SIGABRT/SIGTRAP won't re-fault on handler return, so re-raise to self tid.
        if (builtin.os.tag == .linux and (sig == bionic.SIGABRT or sig == bionic.SIGTRAP)) {
            const pid: i32 = @intCast(std.os.linux.getpid());
            const tid: i32 = @intCast(std.os.linux.gettid());
            _ = std.os.linux.tgkill(pid, tid, @enumFromInt(@as(u32, @intCast(sig))));
        }
        return;
    };
    const raw_addr = @intFromPtr(prev_fn_ptr);
    if (raw_addr == 0 or raw_addr == 1) {
        if (raw_addr == 0 and builtin.os.tag == .linux and (sig == bionic.SIGABRT or sig == bionic.SIGTRAP)) {
            const pid: i32 = @intCast(std.os.linux.getpid());
            const tid: i32 = @intCast(std.os.linux.gettid());
            _ = std.os.linux.tgkill(pid, tid, @enumFromInt(@as(u32, @intCast(sig))));
        }
        return;
    }
    if ((prev.sa_flags & bionic.SA_SIGINFO) != 0) {
        const FnSigAction = *const fn (c_int, *const std.os.linux.siginfo_t, ?*anyopaque) callconv(.c) void;
        const cb: FnSigAction = @ptrCast(@alignCast(prev_fn_ptr));
        cb(sig, info, uctx);
    } else {
        const FnHandler = *const fn (c_int) callconv(.c) void;
        const cb: FnHandler = @ptrCast(@alignCast(prev_fn_ptr));
        cb(sig);
    }
}

fn crashSignalHandler(sig: c_int, info: *const std.os.linux.siginfo_t, uctx: ?*anyopaque) callconv(.c) void {
    if (g_in_crash.swap(true, .acq_rel)) {
        const dfl: bionic.Sigaction = .{ .sa_action = null };
        _ = bionic.sigaction(sig, &dfl, null);
        return;
    }

    const regs = readRegisters(uctx);
    const max_frames = @min(@as(usize, g_max_frames.load(.monotonic)), MAX_BACKTRACE_FRAMES);

    var frames: [MAX_BACKTRACE_FRAMES]u64 = @splat(0);
    var frame_cnt: usize = 0;
    if (max_frames > 0 and regs.pc != 0) {
        frames[frame_cnt] = regs.pc;
        frame_cnt += 1;
    }
    if (frame_cnt < max_frames and regs.lr != 0 and regs.lr != regs.pc) {
        frames[frame_cnt] = regs.lr;
        frame_cnt += 1;
    }

    // First scan resolves pc/lr and discovers the current thread stack bounds for safe FP walking.
    var resolved: [MAX_BACKTRACE_FRAMES]ResolvedFrame = @splat(.{});
    const probe_sp = watchpoint_ring.untagAarch64Addr(regs.sp);
    const stack_info = scanMaps(frames[0..frame_cnt], resolved[0..frame_cnt], probe_sp);

    if (builtin.cpu.arch == .aarch64 and stack_info.stack_lo != 0 and frame_cnt < max_frames) {
        var fp = watchpoint_ring.untagAarch64Addr(regs.fp);
        var walks: usize = 0;
        while (frame_cnt < max_frames and walks < MAX_BACKTRACE_FRAMES) : (walks += 1) {
            if ((fp & 7) != 0) break;
            if (fp < stack_info.stack_lo or fp > stack_info.stack_hi or (stack_info.stack_hi - fp) < 16) break;
            const next_fp_raw = @as(*const u64, @ptrFromInt(@as(usize, @intCast(fp)))).*;
            const saved_lr_raw = @as(*const u64, @ptrFromInt(@as(usize, @intCast(fp + 8)))).*;
            const next_fp = watchpoint_ring.untagAarch64Addr(next_fp_raw);
            if (saved_lr_raw != 0 and saved_lr_raw != frames[frame_cnt - 1]) {
                frames[frame_cnt] = saved_lr_raw;
                frame_cnt += 1;
            }
            if (next_fp <= fp) break;
            fp = next_fp;
        }
        // Resolve newly collected FP-walk frames in one extra pass if any were added.
        if (frame_cnt > 2) {
            _ = scanMaps(frames[0..frame_cnt], resolved[0..frame_cnt], 0);
        }
    }

    // Ensure pc/lr standalone display uses frame[0] / frame[1] when available.
    var pc_res = ResolvedFrame{};
    var lr_res = ResolvedFrame{};
    if (frame_cnt >= 1 and frames[0] == regs.pc) {
        pc_res = resolved[0];
    }
    if (frame_cnt >= 2 and frames[1] == regs.lr) {
        lr_res = resolved[1];
    } else if (regs.lr == regs.pc and pc_res.found) {
        lr_res = pc_res;
    }

    var raw_out: [4096]u8 = undefined;
    var out = StackBuf{ .buf = &raw_out };

    out.append("==================== [Splyra] NATIVE FATAL SIGNAL ====================\n");
    out.append("signal=");
    out.appendDecI64(sig);
    out.append("(");
    out.append(signalName(sig));
    out.append(") code=");
    out.appendDecI64(info.code);
    const cname = signalCodeName(sig, info.code);
    if (cname.len > 0) {
        out.append("(");
        out.append(cname);
        out.append(")");
    }
    if (sig == bionic.SIGSEGV or sig == bionic.SIGBUS or sig == bionic.SIGILL or sig == bionic.SIGFPE) {
        out.append(" fault_addr=");
        out.appendHex(@intFromPtr(info.fields.sigfault.addr));
    }
    out.append("\npid=");
    if (builtin.os.tag == .linux) {
        out.appendDecI64(std.os.linux.getpid());
        out.append(" tid=");
        out.appendDecI64(std.os.linux.gettid());
    } else {
        out.append("0 tid=0");
    }
    out.append("\npc=");
    appendAddrLine(&out, regs.pc, &pc_res);
    out.append("\nlr=");
    appendAddrLine(&out, regs.lr, &lr_res);
    out.append("\nsp=");
    out.appendHex(regs.sp);
    out.append(" fp=");
    out.appendHex(regs.fp);
    if (regs.has_x) {
        out.append("\nregs: x0=");
        out.appendHex(regs.x[0]);
        out.append(" x1=");
        out.appendHex(regs.x[1]);
        out.append(" x2=");
        out.appendHex(regs.x[2]);
        out.append(" x3=");
        out.appendHex(regs.x[3]);
    }
    if (frame_cnt > 0) {
        out.append("\nbacktrace:\n");
        var fi: usize = 0;
        while (fi < frame_cnt) : (fi += 1) {
            out.append("  #");
            if (fi < 10) out.appendByte('0');
            out.appendDecU64(fi);
            out.append(" pc ");
            appendAddrLine(&out, frames[fi], &resolved[fi]);
            out.appendByte('\n');
        }
    } else {
        out.appendByte('\n');
    }
    out.append("======================================================================\n");

    log.writeEmergencyRaw(out.slice());
    restoreAndForward(sig, info, uctx);
}

fn installAltStackIfLinux() void {
    if (builtin.os.tag != .linux) return;
    var ss = std.os.linux.stack_t{
        .sp = @ptrCast(&g_alt_stack),
        .flags = 0,
        .size = g_alt_stack.len,
    };
    _ = std.os.linux.sigaltstack(&ss, null);
}

pub fn enable(cfg: Config) CaptureError!void {
    const valid_mask = cfg.mask & (MASK_SIGSEGV | MASK_SIGBUS | MASK_SIGILL | MASK_SIGABRT | MASK_SIGFPE | MASK_SIGTRAP);
    if (valid_mask == 0) return error.EmptySignalSet;

    if (g_enabled.load(.acquire)) {
        _ = disable();
    }

    installAltStackIfLinux();
    g_max_frames.store(@min(cfg.max_frames, MAX_BACKTRACE_FRAMES), .release);
    g_in_crash.store(false, .release);

    const act = bionic.Sigaction{
        .sa_flags = bionic.SA_SIGINFO | bionic.SA_ONSTACK,
        .sa_action = @ptrCast(&crashSignalHandler),
    };

    var installed: u32 = 0;
    for (MANAGED_SIGS, 0..) |sig, i| {
        const bit: u32 = @as(u32, 1) << @intCast(i);
        if ((valid_mask & bit) == 0) continue;
        var prev: bionic.Sigaction = .{};
        if (bionic.sigaction(sig, &act, &prev) != 0) {
            // Roll back already installed signals cleanly
            for (MANAGED_SIGS, 0..) |rb_sig, rb_i| {
                const rb_bit: u32 = @as(u32, 1) << @intCast(rb_i);
                if ((installed & rb_bit) != 0) {
                    _ = bionic.sigaction(rb_sig, &g_prev_actions[rb_i], null);
                }
            }
            return error.SigactionFailed;
        }
        g_prev_actions[i] = prev;
        installed |= bit;
    }

    g_installed_mask.store(installed, .release);
    g_enabled.store(true, .release);
}

pub fn disable() bool {
    if (!g_enabled.swap(false, .acq_rel)) return false;
    const mask = g_installed_mask.swap(0, .acq_rel);
    for (MANAGED_SIGS, 0..) |sig, i| {
        const bit: u32 = @as(u32, 1) << @intCast(i);
        if ((mask & bit) != 0) {
            _ = bionic.sigaction(sig, &g_prev_actions[i], null);
            g_prev_actions[i] = .{};
        }
    }
    return true;
}

test "parseMapsLine extracts range, offset and basename" {
    const e1 = parseMapsLine("7323a50000-7323b6a000 r-xp 00042000 fe:09 12345 /apex/com.android.runtime/lib64/bionic/libc.so") orelse return error.ExpectedEntry;
    try std.testing.expectEqual(@as(u64, 0x7323a50000), e1.start);
    try std.testing.expectEqual(@as(u64, 0x7323b6a000), e1.end);
    try std.testing.expectEqual(@as(u64, 0x42000), e1.file_off);
    try std.testing.expectEqualStrings("libc.so", e1.name);

    const e2 = parseMapsLine("7f00000000-7f00010000 rw-p 00000000 00:00 0") orelse return error.ExpectedEntry;
    try std.testing.expectEqualStrings("", e2.name);
}

test "signalBitForName handles full and short names" {
    try std.testing.expectEqual(@as(?u32, MASK_SIGSEGV), signalBitForName("SIGSEGV"));
    try std.testing.expectEqual(@as(?u32, MASK_SIGSEGV), signalBitForName("segv"));
    try std.testing.expectEqual(@as(?u32, MASK_SIGABRT), signalBitForName("ABRT"));
    try std.testing.expectEqual(@as(?u32, MASK_SIGTRAP), signalBitForName("trap"));
    try std.testing.expectEqual(@as(?u32, null), signalBitForName("SIGKILL"));
}
