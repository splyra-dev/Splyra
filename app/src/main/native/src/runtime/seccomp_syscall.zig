//! 纯 Zig seccomp-bpf + SIGSYS 用户态内联系统调用拦截引擎（ARM64 优先，其他架构安全降级）
//! - 通过固定地址的 64 字节对齐跳板 `splyraRawSyscall6Impl` 集中发起真实 `svc #0`。
//! - 每个生成的 cBPF 过滤器在首段直接比对 `seccomp_data.instruction_pointer` 是否落入跳板白名单窗口；
//!   命中白名单无条件 `SECCOMP_RET_ALLOW`，彻底防止 SIGSYS 回调放行/重入死循环。
//! - 声明式规则（matchArg / strArg / match / skip / ret）在信号处理函数内零锁完成，不进入 Lua VM。
const std = @import("std");
const builtin = @import("builtin");
const bionic = @import("../head/bionic.zig");
const lua = @import("../head/luajit.zig");
const sync = @import("../core/sync.zig");

pub const MAX_RULES: usize = 32;
pub const MAX_PATTERN_LEN: usize = 128;

pub const AUDIT_ARCH_AARCH64: u32 = 0xC00000B7;
pub const SECCOMP_RET_ALLOW: u32 = 0x7FFF0000;
pub const SECCOMP_RET_TRAP: u32 = 0x00030000;
pub const SPLYRA_TRAP_MAGIC: u16 = 0x5350; // "SP"
pub const SYS_SECCOMP_CODE: i32 = 1;

pub const PR_SET_SECCOMP: usize = 22;
pub const PR_SET_NO_NEW_PRIVS: usize = 38;
pub const SECCOMP_MODE_FILTER: usize = 2;
pub const SECCOMP_SET_MODE_FILTER: usize = 1;
pub const SECCOMP_FILTER_FLAG_TSYNC: usize = 1;

pub const NR_FACCESSAT: u32 = 48;
pub const NR_OPENAT: u32 = 56;
pub const NR_CLOSE: u32 = 57;
pub const NR_READ: u32 = 63;
pub const NR_WRITE: u32 = 64;
pub const NR_READLINKAT: u32 = 78;
pub const NR_NEWFSTATAT: u32 = 79;
pub const NR_PTRACE: u32 = 117;
pub const NR_KILL: u32 = 129;
pub const NR_TKILL: u32 = 130;
pub const NR_TGKILL: u32 = 131;
pub const NR_RT_SIGRETURN: u32 = 139;
pub const NR_UNAME: u32 = 160;
pub const NR_PRCTL: u32 = 167;
pub const NR_SOCKET: u32 = 198;
pub const NR_CONNECT: u32 = 203;
pub const NR_SENDTO: u32 = 206;
pub const NR_RECVFROM: u32 = 207;
pub const NR_EXECVE: u32 = 221;
pub const NR_MMAP: u32 = 222;
pub const NR_MPROTECT: u32 = 226;
pub const NR_SECCOMP: u32 = 277;
pub const NR_STATX: u32 = 291;

// cBPF opcodes
const BPF_LD: u16 = 0x00;
const BPF_W: u16 = 0x00;
const BPF_ABS: u16 = 0x20;
const BPF_JMP: u16 = 0x05;
const BPF_K: u16 = 0x00;
const BPF_JEQ: u16 = 0x10;
const BPF_JGT: u16 = 0x20;
const BPF_JGE: u16 = 0x30;
const BPF_RET: u16 = 0x06;

pub const SockFilter = extern struct {
    code: u16,
    jt: u8,
    jf: u8,
    k: u32,
};

pub const SockFprog = extern struct {
    len: u16,
    _pad: [6]u8 = @splat(0),
    filter: [*]const SockFilter,
};

pub const SeccompData = extern struct {
    nr: i32,
    arch: u32,
    instruction_pointer: u64,
    args: [6]u64,
};

comptime {
    if (@sizeOf(SockFilter) != 8) @compileError("SockFilter size must be 8");
    if (@offsetOf(SeccompData, "nr") != 0) @compileError("SeccompData.nr offset mismatch");
    if (@offsetOf(SeccompData, "arch") != 4) @compileError("SeccompData.arch offset mismatch");
    if (@offsetOf(SeccompData, "instruction_pointer") != 8) @compileError("SeccompData.ip offset mismatch");
}

fn bpfStmt(code: u16, k: u32) SockFilter {
    return .{ .code = code, .jt = 0, .jf = 0, .k = k };
}

fn bpfJump(code: u16, k: u32, jt: u8, jf: u8) SockFilter {
    return .{ .code = code, .jt = jt, .jf = jf, .k = k };
}

/// 生成单系统调用号的 cBPF 规则（[11]SockFilter）：
/// 1) 校验 ARM64 架构；2) 匹配 target_nr；
/// 3) 检查 instruction_pointer 是否落入 [wl_start, wl_end] 白名单窗口（需同一 4GB 区间，64B 对齐跳板天然满足）。
pub fn buildNrTrapFilter(target_nr: u32, wl_start: u64, wl_end: u64) [11]SockFilter {
    const wl_hi: u32 = @truncate(wl_start >> 32);
    const wl_lo_start: u32 = @truncate(wl_start);
    const wl_lo_end: u32 = @truncate(wl_end);
    return .{
        // [0] LD W [4] -> arch
        bpfStmt(BPF_LD | BPF_W | BPF_ABS, 4),
        // [1] JEQ AUDIT_ARCH_AARCH64 -> next [2], else ALLOW [10] (+8)
        bpfJump(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_AARCH64, 0, 8),
        // [2] LD W [0] -> nr
        bpfStmt(BPF_LD | BPF_W | BPF_ABS, 0),
        // [3] JEQ target_nr -> next [4], else ALLOW [10] (+6)
        bpfJump(BPF_JMP | BPF_JEQ | BPF_K, target_nr, 0, 6),
        // [4] LD W [12] -> ip high 32-bit (little-endian)
        bpfStmt(BPF_LD | BPF_W | BPF_ABS, 12),
        // [5] JEQ wl_hi -> next [6], else TRAP [9] (+3)
        bpfJump(BPF_JMP | BPF_JEQ | BPF_K, wl_hi, 0, 3),
        // [6] LD W [8] -> ip low 32-bit
        bpfStmt(BPF_LD | BPF_W | BPF_ABS, 8),
        // [7] JGE wl_lo_start -> next [8], else TRAP [9] (+1)
        bpfJump(BPF_JMP | BPF_JGE | BPF_K, wl_lo_start, 0, 1),
        // [8] JGT wl_lo_end -> TRAP [9] (+0), else ALLOW [10] (+1)
        bpfJump(BPF_JMP | BPF_JGT | BPF_K, wl_lo_end, 0, 1),
        // [9] RET TRAP | MAGIC
        bpfStmt(BPF_RET | BPF_K, SECCOMP_RET_TRAP | @as(u32, SPLYRA_TRAP_MAGIC)),
        // [10] RET ALLOW
        bpfStmt(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
    };
}

/// 纯 Zig cBPF 解释器（仅用于宿主机单元测试验证 BPF 指令逻辑）
pub fn evalBpf(prog: []const SockFilter, data: *const SeccompData) u32 {
    const bytes: [*]const u8 = @ptrCast(data);
    var a: u32 = 0;
    var pc: usize = 0;
    var steps: usize = 0;
    while (pc < prog.len and steps < 256) : (steps += 1) {
        const insn = prog[pc];
        switch (insn.code) {
            BPF_LD | BPF_W | BPF_ABS => {
                const off: usize = insn.k;
                if (off + 4 > @sizeOf(SeccompData)) return 0;
                a = std.mem.readInt(u32, bytes[off..][0..4], .little);
                pc += 1;
            },
            BPF_JMP | BPF_JEQ | BPF_K => {
                pc += 1 + @as(usize, if (a == insn.k) insn.jt else insn.jf);
            },
            BPF_JMP | BPF_JGT | BPF_K => {
                pc += 1 + @as(usize, if (a > insn.k) insn.jt else insn.jf);
            },
            BPF_JMP | BPF_JGE | BPF_K => {
                pc += 1 + @as(usize, if (a >= insn.k) insn.jt else insn.jf);
            },
            BPF_RET | BPF_K => return insn.k,
            else => return 0,
        }
    }
    return 0;
}

// ==================== ARM64 固定白名单 syscall 跳板 ====================

comptime {
    if (builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux) {
        asm (
            \\.text
            \\.balign 64
            \\.globl splyra_raw_syscall6_asm
            \\.hidden splyra_raw_syscall6_asm
            \\.type splyra_raw_syscall6_asm, %function
            \\splyra_raw_syscall6_asm:
            \\mov x8, x0
            \\mov x0, x1
            \\mov x1, x2
            \\mov x2, x3
            \\mov x3, x4
            \\mov x4, x5
            \\mov x5, x6
            \\.globl splyra_raw_syscall6_svc
            \\.hidden splyra_raw_syscall6_svc
            \\splyra_raw_syscall6_svc:
            \\svc #0
            \\.globl splyra_raw_syscall6_ret
            \\.hidden splyra_raw_syscall6_ret
            \\splyra_raw_syscall6_ret:
            \\ret
            \\.size splyra_raw_syscall6_asm, . - splyra_raw_syscall6_asm
        );
    }
}

extern fn splyra_raw_syscall6_asm(
    nr: usize,
    a0: usize,
    a1: usize,
    a2: usize,
    a3: usize,
    a4: usize,
    a5: usize,
) callconv(.c) isize;
extern const splyra_raw_syscall6_svc: u8;
extern const splyra_raw_syscall6_ret: u8;

pub fn whitelistBounds() struct { start: u64, end: u64 } {
    if (builtin.cpu.arch != .aarch64 or builtin.os.tag != .linux) return .{ .start = 0, .end = 0 };
    return .{
        .start = @intFromPtr(&splyra_raw_syscall6_svc),
        .end = @intFromPtr(&splyra_raw_syscall6_ret) + 4,
    };
}

pub fn splyraRawSyscall6(
    nr: u32,
    a0: usize,
    a1: usize,
    a2: usize,
    a3: usize,
    a4: usize,
    a5: usize,
) isize {
    if (builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux) {
        return splyra_raw_syscall6_asm(nr, a0, a1, a2, a3, a4, a5);
    }
    if (builtin.os.tag == .linux) {
        const raw = std.os.linux.syscall6(
            @enumFromInt(nr),
            a0,
            a1,
            a2,
            a3,
            a4,
            a5,
        );
        return @bitCast(raw);
    }
    return -38; // -ENOSYS
}

// ==================== 规则表与无锁信号分发 ====================

pub const SyscallRule = struct {
    active: std.atomic.Value(bool) = .init(false),
    enabled: std.atomic.Value(bool) = .init(false),
    nr: u32 = 0,
    is_lua: bool = false,
    skip: bool = false,
    match_str_active: bool = false,
    match_arg_active: bool = false,
    str_arg_idx: i8 = -1,
    match_arg_idx: i8 = -1,
    match_arg_val: u64 = 0,
    ret_val: i64 = 0,
    match_buf: [MAX_PATTERN_LEN]u8 = @splat(0),
    match_len: usize = 0,
    cb_ref: c_int = lua.LUA_NOREF,
    hits: std.atomic.Value(u32) = .init(0),
};

pub const TrapContext = struct {
    nr: u32 = 0,
    args: [6]u64 = @splat(0),
    pc: u64 = 0,
    lr: u64 = 0,
    sp: u64 = 0,
    proceeded: bool = false,
    handled: bool = false,
    result: i64 = 0,
};

pub const LuaDispatchFn = *const fn (ctx: *TrapContext, cb_ref: c_int) void;

pub const SyscallError = error{
    UnsupportedArch,
    InvalidSyscallNr,
    RulePoolFull,
    SigactionFailed,
    SeccompNoNewPrivsFailed,
    SeccompFilterFailed,
};

var g_rules: [MAX_RULES]SyscallRule = @splat(.{});
var g_write_lock: sync.SpinLock = .{};
var g_sig_installed: std.atomic.Value(bool) = .init(false);
var g_tsync_fallback: std.atomic.Value(bool) = .init(false);
var g_prev_sigsys: bionic.Sigaction = .{};
var g_trapped_nrs: [16]std.atomic.Value(u32) = @splat(.init(0)); // 512 个 syscall nr 位图
var g_lua_dispatch_fn: ?LuaDispatchFn = null;
threadlocal var tl_in_sigsys: bool = false;

pub fn isSupported() bool {
    return builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux;
}

pub fn tsyncFallbackUsed() bool {
    return g_tsync_fallback.load(.acquire);
}

pub fn setLuaDispatchFn(cb: ?LuaDispatchFn) void {
    g_lua_dispatch_fn = cb;
}

fn isNrTrapped(nr: u32) bool {
    if (nr >= 512) return false;
    const word = g_trapped_nrs[nr >> 5].load(.acquire);
    return (word & (@as(u32, 1) << @intCast(nr & 31))) != 0;
}

fn markNrTrapped(nr: u32) void {
    if (nr >= 512) return;
    _ = g_trapped_nrs[nr >> 5].fetchOr(@as(u32, 1) << @intCast(nr & 31), .release);
}

pub fn containsFoldFast(haystack_addr: u64, needle: []const u8) bool {
    if (needle.len == 0) return false;
    const raw_addr = haystack_addr & 0x00FF_FFFF_FFFF_FFFF; // 解 TBI / MTE 标签
    if (raw_addr < 0x1000) return false;
    const ptr: [*]const u8 = @ptrFromInt(@as(usize, @intCast(raw_addr)));

    var hlen: usize = 0;
    while (hlen < 512 and ptr[hlen] != 0) : (hlen += 1) {}
    if (hlen < needle.len) return false;

    const hay = ptr[0..hlen];
    return std.mem.indexOf(u8, hay, needle) != null;
}

fn readUserCStringLenZero(addr: u64, out_buf: []u8) ?[]const u8 {
    const raw_addr = addr & 0x00FF_FFFF_FFFF_FFFF;
    if (raw_addr < 0x1000 or out_buf.len == 0) return null;
    const ptr: [*]const u8 = @ptrFromInt(@as(usize, @intCast(raw_addr)));
    var i: usize = 0;
    while (i < out_buf.len and ptr[i] != 0) : (i += 1) {
        out_buf[i] = ptr[i];
    }
    return out_buf[0..i];
}

pub fn readUserStringSafe(addr: u64, out_buf: []u8) ?[]const u8 {
    return readUserCStringLenZero(addr, out_buf);
}

fn argValueMatches(actual: u64, expected: u64) bool {
    if (actual == expected) return true;
    const exp_signed: i64 = @bitCast(expected);
    if (exp_signed < 0 and exp_signed >= -2147483648) {
        const low32: u32 = @truncate(@as(u64, @bitCast(@as(i64, @as(i32, @intCast(exp_signed))))));
        if ((actual & 0xFFFF_FFFF_0000_0000) == 0 and @as(u32, @truncate(actual)) == low32) {
            return true;
        }
    }
    return false;
}

fn forwardToPreviousHandler(sig: c_int, info: *const std.os.linux.siginfo_t, uctx: ?*anyopaque) void {
    const prev_fn_ptr = g_prev_sigsys.sa_action orelse {
        const dfl: bionic.Sigaction = .{ .sa_action = null };
        _ = bionic.sigaction(bionic.SIGSYS, &dfl, null);
        return;
    };
    const raw_addr = @intFromPtr(prev_fn_ptr);
    if (raw_addr == 0 or raw_addr == 1) {
        const dfl: bionic.Sigaction = .{ .sa_action = null };
        _ = bionic.sigaction(bionic.SIGSYS, &dfl, null);
        return;
    }
    if ((g_prev_sigsys.sa_flags & bionic.SA_SIGINFO) != 0) {
        const FnSigAction = *const fn (c_int, *const std.os.linux.siginfo_t, ?*anyopaque) callconv(.c) void;
        const cb: FnSigAction = @ptrCast(@alignCast(prev_fn_ptr));
        cb(sig, info, uctx);
    } else {
        const FnHandler = *const fn (c_int) callconv(.c) void;
        const cb: FnHandler = @ptrCast(@alignCast(prev_fn_ptr));
        cb(sig);
    }
}

fn writeArm64Ret(uctx: ?*anyopaque, ret_val: i64) void {
    if (builtin.cpu.arch != .aarch64) return;
    const raw = uctx orelse return;
    const mctx = @intFromPtr(raw) + 176;
    @as(*u64, @ptrFromInt(mctx + 8)).* = @bitCast(ret_val); // regs[0]
}

fn readArm64Context(uctx: ?*anyopaque, ctx: *TrapContext) bool {
    if (builtin.cpu.arch != .aarch64) return false;
    const raw = uctx orelse return false;
    const mctx = @intFromPtr(raw) + 176;
    for (0..6) |i| {
        ctx.args[i] = @as(*const u64, @ptrFromInt(mctx + 8 + i * 8)).*;
    }
    ctx.nr = @truncate(@as(*const u64, @ptrFromInt(mctx + 8 + 8 * 8)).*);
    ctx.lr = @as(*const u64, @ptrFromInt(mctx + 8 + 30 * 8)).*;
    ctx.sp = @as(*const u64, @ptrFromInt(mctx + 256)).*;
    ctx.pc = @as(*const u64, @ptrFromInt(mctx + 264)).*;
    return true;
}

fn executeRawContext(ctx: *TrapContext) i64 {
    const res = splyraRawSyscall6(
        ctx.nr,
        @intCast(ctx.args[0]),
        @intCast(ctx.args[1]),
        @intCast(ctx.args[2]),
        @intCast(ctx.args[3]),
        @intCast(ctx.args[4]),
        @intCast(ctx.args[5]),
    );
    ctx.proceeded = true;
    ctx.result = res;
    return res;
}

pub fn proceedTrapContext(ctx: *TrapContext) i64 {
    return executeRawContext(ctx);
}

fn sigsysHandler(sig: c_int, info: *const std.os.linux.siginfo_t, uctx: ?*anyopaque) callconv(.c) void {
    if (sig != bionic.SIGSYS or info.code != SYS_SECCOMP_CODE or info.errno != SPLYRA_TRAP_MAGIC) {
        forwardToPreviousHandler(sig, info, uctx);
        return;
    }

    var ctx: TrapContext = .{};
    if (!readArm64Context(uctx, &ctx)) {
        forwardToPreviousHandler(sig, info, uctx);
        return;
    }

    if (tl_in_sigsys) {
        const res = executeRawContext(&ctx);
        writeArm64Ret(uctx, res);
        return;
    }

    tl_in_sigsys = true;
    defer tl_in_sigsys = false;

    for (&g_rules) |*rule| {
        if (!rule.active.load(.acquire)) continue;
        if (!rule.enabled.load(.acquire)) continue;
        if (rule.nr != ctx.nr) continue;

        if (rule.match_arg_active) {
            if (rule.match_arg_idx < 0 or rule.match_arg_idx >= 6) continue;
            if (!argValueMatches(ctx.args[@intCast(rule.match_arg_idx)], rule.match_arg_val)) continue;
        }
        if (rule.match_str_active) {
            if (rule.str_arg_idx < 0 or rule.str_arg_idx >= 6) continue;
            const needle = rule.match_buf[0..rule.match_len];
            if (!containsFoldFast(ctx.args[@intCast(rule.str_arg_idx)], needle)) continue;
        }

        _ = rule.hits.fetchAdd(1, .monotonic);

        if (!rule.is_lua) {
            if (rule.skip) {
                writeArm64Ret(uctx, rule.ret_val);
                return;
            }
            continue;
        }

        if (g_lua_dispatch_fn) |dfn| {
            ctx.handled = false;
            ctx.proceeded = false;
            ctx.result = 0;
            dfn(&ctx, rule.cb_ref);
            if (ctx.handled or ctx.proceeded) {
                writeArm64Ret(uctx, ctx.result);
                return;
            }
        }
    }

    const res = executeRawContext(&ctx);
    writeArm64Ret(uctx, res);
}

fn ensureSigsysHandlerLocked() SyscallError!void {
    if (g_sig_installed.load(.acquire)) return;
    const act = bionic.Sigaction{
        .sa_flags = bionic.SA_SIGINFO | bionic.SA_ONSTACK,
        .sa_action = @ptrCast(&sigsysHandler),
    };
    if (bionic.sigaction(bionic.SIGSYS, &act, &g_prev_sigsys) != 0) {
        return error.SigactionFailed;
    }
    g_sig_installed.store(true, .release);
}

fn ensureFilterForNrLocked(nr: u32) SyscallError!void {
    if (nr >= 512 or nr == NR_RT_SIGRETURN) return error.InvalidSyscallNr;
    if (isNrTrapped(nr)) return;

    const bounds = whitelistBounds();
    const filter = buildNrTrapFilter(nr, bounds.start, bounds.end);
    const prog = SockFprog{
        .len = filter.len,
        .filter = &filter,
    };

    const nnp_rc = splyraRawSyscall6(NR_PRCTL, PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0, 0);
    if (nnp_rc != 0) return error.SeccompNoNewPrivsFailed;

    const tsync_rc = splyraRawSyscall6(
        NR_SECCOMP,
        SECCOMP_SET_MODE_FILTER,
        SECCOMP_FILTER_FLAG_TSYNC,
        @intFromPtr(&prog),
        0,
        0,
        0,
    );
    if (tsync_rc != 0) {
        const pr_rc = splyraRawSyscall6(
            NR_PRCTL,
            PR_SET_SECCOMP,
            SECCOMP_MODE_FILTER,
            @intFromPtr(&prog),
            0,
            0,
            0,
        );
        if (pr_rc != 0) return error.SeccompFilterFailed;
        g_tsync_fallback.store(true, .release);
    }

    markNrTrapped(nr);
}

pub const RuleSpec = struct {
    nr: u32,
    is_lua: bool = false,
    skip: bool = true,
    str_arg_idx: i8 = -1,
    match_str: []const u8 = "",
    match_arg_idx: i8 = -1,
    match_arg_val: u64 = 0,
    ret_val: i64 = -2,
    cb_ref: c_int = lua.LUA_NOREF,
};

pub fn addRule(spec: RuleSpec) SyscallError!usize {
    if (!isSupported()) return error.UnsupportedArch;
    if (spec.nr >= 512 or spec.nr == NR_RT_SIGRETURN) return error.InvalidSyscallNr;

    g_write_lock.lock();
    defer g_write_lock.unlock();

    try ensureSigsysHandlerLocked();

    var found_slot: ?usize = null;
    for (&g_rules, 0..) |*slot, idx| {
        if (!slot.active.load(.acquire)) {
            found_slot = idx;
            break;
        }
    }
    const idx = found_slot orelse return error.RulePoolFull;

    try ensureFilterForNrLocked(spec.nr);

    const slot = &g_rules[idx];
    slot.nr = spec.nr;
    slot.is_lua = spec.is_lua;
    slot.skip = spec.skip;
    slot.str_arg_idx = spec.str_arg_idx;
    slot.match_str_active = spec.match_str.len > 0 and spec.str_arg_idx >= 0 and spec.str_arg_idx < 6;
    const copy_len = @min(spec.match_str.len, MAX_PATTERN_LEN);
    @memset(&slot.match_buf, 0);
    if (copy_len > 0) @memcpy(slot.match_buf[0..copy_len], spec.match_str[0..copy_len]);
    slot.match_len = copy_len;
    slot.match_arg_idx = spec.match_arg_idx;
    slot.match_arg_active = spec.match_arg_idx >= 0 and spec.match_arg_idx < 6;
    slot.match_arg_val = spec.match_arg_val;
    slot.ret_val = spec.ret_val;
    slot.cb_ref = spec.cb_ref;
    slot.hits.store(0, .monotonic);
    slot.enabled.store(true, .release);
    slot.active.store(true, .release);
    return idx;
}

pub fn setRuleEnabled(slot_idx: usize, en: bool) bool {
    if (slot_idx >= MAX_RULES) return false;
    g_write_lock.lock();
    defer g_write_lock.unlock();
    const slot = &g_rules[slot_idx];
    if (!slot.active.load(.acquire)) return false;
    slot.enabled.store(en, .release);
    return true;
}

pub fn isRuleEnabled(slot_idx: usize) bool {
    if (slot_idx >= MAX_RULES) return false;
    const slot = &g_rules[slot_idx];
    return slot.active.load(.acquire) and slot.enabled.load(.acquire);
}

pub fn isRuleRemoved(slot_idx: usize) bool {
    if (slot_idx >= MAX_RULES) return true;
    return !g_rules[slot_idx].active.load(.acquire);
}

pub fn ruleHits(slot_idx: usize) u32 {
    if (slot_idx >= MAX_RULES) return 0;
    return g_rules[slot_idx].hits.load(.monotonic);
}

pub fn removeRule(slot_idx: usize, L_opt: ?*lua.lua_State) bool {
    if (slot_idx >= MAX_RULES) return false;
    var old_ref: c_int = lua.LUA_NOREF;
    {
        g_write_lock.lock();
        defer g_write_lock.unlock();
        const slot = &g_rules[slot_idx];
        if (!slot.active.load(.acquire)) return false;
        slot.active.store(false, .release);
        slot.enabled.store(false, .release);
        old_ref = slot.cb_ref;
        slot.cb_ref = lua.LUA_NOREF;
    }
    if (old_ref != lua.LUA_NOREF) {
        if (L_opt) |L| {
            lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, old_ref);
        }
    }
    return true;
}

pub fn clearAllRules(L_opt: ?*lua.lua_State) usize {
    var removed: usize = 0;
    for (0..MAX_RULES) |i| {
        if (removeRule(i, L_opt)) removed += 1;
    }
    return removed;
}

pub const RuleSnapshot = struct {
    slot: usize,
    nr: u32,
    enabled: bool,
    is_lua: bool,
    skip: bool,
    hits: u32,
    pattern: [MAX_PATTERN_LEN]u8 = @splat(0),
    pattern_len: usize = 0,
};

pub fn snapshotActiveRules(out: []RuleSnapshot) usize {
    var count: usize = 0;
    for (&g_rules, 0..) |*slot, idx| {
        if (count >= out.len) break;
        if (!slot.active.load(.acquire)) continue;
        var item = RuleSnapshot{
            .slot = idx,
            .nr = slot.nr,
            .enabled = slot.enabled.load(.acquire),
            .is_lua = slot.is_lua,
            .skip = slot.skip,
            .hits = slot.hits.load(.monotonic),
            .pattern_len = slot.match_len,
        };
        if (slot.match_len > 0) {
            @memcpy(item.pattern[0..slot.match_len], slot.match_buf[0..slot.match_len]);
        }
        out[count] = item;
        count += 1;
    }
    return count;
}

// ==================== 宿主机单元测试 ====================

test "seccomp BPF filter matches NR_OPENAT and enforces whitelist IP range" {
    const wl_start: u64 = 0x0000_0078_1234_501C;
    const wl_end: u64 = 0x0000_0078_1234_5024;
    const prog = buildNrTrapFilter(NR_OPENAT, wl_start, wl_end);

    // 1. 非 target syscall 直接 ALLOW
    var d = SeccompData{
        .nr = @intCast(NR_READ),
        .arch = AUDIT_ARCH_AARCH64,
        .instruction_pointer = 0x0000_0071_0000_1000,
        .args = @splat(0),
    };
    try std.testing.expectEqual(SECCOMP_RET_ALLOW, evalBpf(&prog, &d));

    // 2. 非 ARM64 架构直接 ALLOW
    d = .{
        .nr = @intCast(NR_OPENAT),
        .arch = 0x40000028,
        .instruction_pointer = 0x1000,
        .args = @splat(0),
    };
    try std.testing.expectEqual(SECCOMP_RET_ALLOW, evalBpf(&prog, &d));

    // 3. 外部内联 svc #0 (任意 PC) 命中 TRAP | SPLYRA_TRAP_MAGIC
    d.arch = AUDIT_ARCH_AARCH64;
    d.instruction_pointer = 0x0000_0071_0000_1234;
    try std.testing.expectEqual(SECCOMP_RET_TRAP | @as(u32, SPLYRA_TRAP_MAGIC), evalBpf(&prog, &d));

    // 4. 高 32 位不同但低 32 位巧合相等的地址，仍须被拦截
    d.instruction_pointer = 0x0000_0079_1234_5020;
    try std.testing.expectEqual(SECCOMP_RET_TRAP | @as(u32, SPLYRA_TRAP_MAGIC), evalBpf(&prog, &d));

    // 5. 白名单闭区间 [wl_start, wl_end] 精准放行，避免 sigsys -> svc 递归死循环
    d.instruction_pointer = wl_start;
    try std.testing.expectEqual(SECCOMP_RET_ALLOW, evalBpf(&prog, &d));
    d.instruction_pointer = wl_start + 4;
    try std.testing.expectEqual(SECCOMP_RET_ALLOW, evalBpf(&prog, &d));
    d.instruction_pointer = wl_end;
    try std.testing.expectEqual(SECCOMP_RET_ALLOW, evalBpf(&prog, &d));

    // 6. 紧邻窗口之外的地址必须拦截
    d.instruction_pointer = wl_start - 4;
    try std.testing.expectEqual(SECCOMP_RET_TRAP | @as(u32, SPLYRA_TRAP_MAGIC), evalBpf(&prog, &d));
    d.instruction_pointer = wl_end + 4;
    try std.testing.expectEqual(SECCOMP_RET_TRAP | @as(u32, SPLYRA_TRAP_MAGIC), evalBpf(&prog, &d));
}

test "seccomp substring matcher untags MTE pointers safely" {
    const sample = "/data/local/tmp/magisk_probe\x00";
    const raw_addr: u64 = @intFromPtr(sample.ptr);
    const tagged_addr: u64 = raw_addr | (@as(u64, 0xB4) << 56);

    try std.testing.expect(containsFoldFast(tagged_addr, "magisk"));
    try std.testing.expect(!containsFoldFast(tagged_addr, "frida"));
    try std.testing.expect(!containsFoldFast(0x100, "magisk"));
}
