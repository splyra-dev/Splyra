//! require("Kernel") 模块：通过私有 prctl + Session Token 与常驻 splyra_bridge.kpm 内核模块通信
const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const jni = @import("../head/jni.zig");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "SplyraKernel";

const SPLYRA_PRCTL_MAGIC: usize = 0x53504C59;
const CMD_PING: usize = 1;
const CMD_HIDE_ADD: usize = 2;
const CMD_HIDE_DEL: usize = 3;
const CMD_CLEAR: usize = 4;
const CMD_LIST: usize = 5;
const CMD_REDIRECT_ADD: usize = 6;
const CMD_REDIRECT_DEL: usize = 7;
const CMD_MAPS_ADD: usize = 8;
const CMD_MAPS_DEL: usize = 9;
const CMD_POLICY_SET: usize = 10;
const CMD_POLICY_GET: usize = 11;
const CMD_SC_RULE_ADD: usize = 12;
const CMD_SC_RULE_ADD_V2: usize = 26;
const CMD_SC_RULE_DEL: usize = 13;
const CMD_POLL_EVENTS: usize = 14;
const CMD_RING_STATS: usize = 15;
const CMD_MEM_READ: usize = 16;
const CMD_MEM_WRITE: usize = 17;
const CMD_HWBP_ADD: usize = 18;
const CMD_HWBP_DEL: usize = 19;
const CMD_HWBP_ATTACH_TID: usize = 27;
const CMD_RULE_SET_ENABLED: usize = 20;
const CMD_DIAG: usize = 21;
const CMD_FD_HIDE_ADD: usize = 22;
const CMD_FD_HIDE_DEL: usize = 23;
const CMD_UNAME_SET: usize = 24;
const CMD_UNAME_CLEAR: usize = 25;
const CMD_EXIT_WATCH_ADD: usize = 28;
const CMD_EXIT_WATCH_DEL: usize = 29;
const CMD_EXIT_HISTORY: usize = 30;

const CMD_ADMIN_STATUS: usize = 0x100;
const CMD_ADMIN_GRANT: usize = 0x101;
const CMD_ADMIN_REVOKE: usize = 0x102;
const CMD_ADMIN_CLEAR_ALL: usize = 0x103;
const CMD_ADMIN_GRANT_PROXY: usize = 0x104;

const RULE_PERSIST_UID: usize = 1;
const POLICY_ENABLE_BIT: usize = 0x100;
const POLICY_HIDE_TRACER_PID: usize = 1 << 0;
const POLICY_BLOCK_PTRACE: usize = 1 << 1;
const POLICY_BLOCK_SELF_KILL: usize = 1 << 2;
const POLICY_BLOCK_EXIT_GRP: usize = 1 << 3;

const SC_FLAG_TRACE: u32 = 1 << 0;
const SC_FLAG_SKIP: u32 = 1 << 1;
const SC_FLAG_SET_RET: u32 = 1 << 2;
const SC_FLAG_PERSIST_UID: u32 = 1 << 3;
const SC_FLAG_MATCH_STR: u32 = 1 << 4;
const SC_FLAG_MATCH_ARG: u32 = 1 << 5;
const SC_FLAG_SET_ARGS: u32 = 1 << 6;

const EV_FLAG_SKIPPED: u32 = 1 << 0;
const EV_FLAG_HAS_RET: u32 = 1 << 1;
const EV_KIND_EXIT: u32 = 4;

const EXIT_FLAG_INCLUDE_THREADS: u32 = 1 << 0;
const EXIT_FLAG_PERSIST_UID: u32 = 1 << 1;
const EXIT_FLAG_GROUP_LEADER: u32 = 1 << 2;
const EXIT_FLAG_COREDUMP: u32 = 1 << 3;
const MAX_EXIT_HISTORY: usize = 32;

const MAX_PATTERN_LEN: usize = 63;
const MAX_REDIRECT_TO_LEN: usize = 191;
const MAX_OUT_LEN: usize = 512;
const MAX_CALLBACKS: usize = 64;
const MAX_POLL_BATCH: usize = 64;
const EV_STR_LEN: usize = 256;
const MEM_MAX_LEN: usize = 256 * 1024;
const MEM_FLAG_FORCE: u32 = 1 << 0;

const HW_TYPE_R: u32 = 1;
const HW_TYPE_W: u32 = 2;
const HW_TYPE_RW: u32 = 3;
const HW_TYPE_X: u32 = 4;
const HW_FLAG_ONCE: u32 = 1 << 0;
const HW_FLAG_ALL_THREADS: u32 = 1 << 2;
const HW_FLAG_SET_REG: u32 = 1 << 1;
const HW_MAX_REG_OPS: usize = 4;
const HW_REG_SP: i32 = 31;
const HW_REG_PC: i32 = 32;
const HW_REG_PC_TO_LR: i32 = 33;

const UNAME_FIELD_LEN: usize = 65;
const UNAME_F_SYSNAME: u32 = 1 << 0;
const UNAME_F_NODENAME: u32 = 1 << 1;
const UNAME_F_RELEASE: u32 = 1 << 2;
const UNAME_F_VERSION: u32 = 1 << 3;
const UNAME_F_MACHINE: u32 = 1 << 4;

const DIAG_FLAG_EXIT_HOOK: u32 = 1 << 0;
const DIAG_FLAG_BUF_OPS: u32 = 1 << 1;
const DIAG_FLAG_MEM_OPS: u32 = 1 << 2;
const DIAG_FLAG_HWBP_OPS: u32 = 1 << 3;
const DIAG_FLAG_OPENAT2: u32 = 1 << 4;
const DIAG_FLAG_FACCESSAT2: u32 = 1 << 5;
const DIAG_FLAG_STATX: u32 = 1 << 6;
const DIAG_FLAG_INOTIFY: u32 = 1 << 7;
const DIAG_FLAG_UNAME: u32 = 1 << 8;
const DIAG_FLAG_PROXY_OPS: u32 = 1 << 9;
const DIAG_FLAG_EXIT_WATCH: u32 = 1 << 10;

pub const ExitWatchReq = extern struct {
    flags: u32 = 0,
    _pad: u32 = 0,
};

pub const ExitRecord = extern struct {
    seq: u64 = 0,
    ts_ns: u64 = 0,
    uid: u32 = 0,
    tgid: i32 = 0,
    pid: i32 = 0,
    exit_code: i32 = 0,
    signal: u32 = 0,
    status: u32 = 0,
    flags: u32 = 0,
    _pad: u32 = 0,
};

pub const ProxyGrantReq = extern struct {
    controller_uid: u32 = 0,
    target_uid: u32 = 0,
    controller_tgid: i32 = 0,
    flags: u32 = 0,
    token: u64 = 0,
};

const KERNEL_SCAN_MAX_LIMIT: usize = 1024;

pub const ScRuleReq = extern struct {
    nr: u32 = 0,
    flags: u32 = 0,
    str_arg_idx: i32 = -1,
    match_arg_idx: i32 = -1,
    match_arg_val: u64 = 0,
    ret_val: i64 = 0,
    match_str: [64]u8 = @splat(0),
};

pub const ScRuleReqV2 = extern struct {
    nr: u32 = 0,
    flags: u32 = 0,
    str_arg_idx: i32 = -1,
    match_arg_idx: i32 = -1,
    match_arg_val: u64 = 0,
    ret_val: i64 = 0,
    match_str: [64]u8 = @splat(0),
    set_arg_mask: u32 = 0,
    _pad: u32 = 0,
    set_args: [6]u64 = @splat(0),
};

pub const KernelEvent = extern struct {
    seq: u64 = 0,
    ts_ns: u64 = 0,
    rule_id: u32 = 0,
    kind: u32 = 0,
    nr: u32 = 0,
    uid: u32 = 0,
    tgid: i32 = 0,
    tid: i32 = 0,
    args: [6]u64 = @splat(0),
    ret: i64 = 0,
    pc: u64 = 0,
    lr: u64 = 0,
    sp: u64 = 0,
    str_arg_idx: i32 = -1,
    flags: u32 = 0,
    str: [EV_STR_LEN]u8 = @splat(0),
};

pub const RingStats = extern struct {
    dropped: u64 = 0,
    pending: u32 = 0,
    capacity: u32 = 0,
};

pub const MemReq = extern struct {
    pid: i32 = 0,
    flags: u32 = 0,
    addr: u64 = 0,
    buf: u64 = 0,
    len: u64 = 0,
};

pub const HwbpRegOp = extern struct {
    reg_idx: i32 = -1,
    _pad: u32 = 0,
    val: u64 = 0,
};

pub const HwbpAttachTidReq = extern struct {
    rule_id: u32 = 0,
    tid: i32 = 0,
};

pub const HwbpReq = extern struct {
    addr: u64 = 0,
    bp_type: u32 = 0,
    bp_len: u32 = 0,
    tid: i32 = 0,
    flags: u32 = 0,
    reg_op_cnt: u32 = 0,
    _pad: u32 = 0,
    reg_ops: [HW_MAX_REG_OPS]HwbpRegOp = @splat(.{}),
};

pub const UnameReq = extern struct {
    mask: u32 = 0,
    _pad: u32 = 0,
    sysname: [UNAME_FIELD_LEN]u8 = @splat(0),
    nodename: [UNAME_FIELD_LEN]u8 = @splat(0),
    release: [UNAME_FIELD_LEN]u8 = @splat(0),
    version: [UNAME_FIELD_LEN]u8 = @splat(0),
    machine: [UNAME_FIELD_LEN]u8 = @splat(0),
    _pad2: [3]u8 = @splat(0),
};

pub const DiagInfo = extern struct {
    version: [16]u8 = @splat(0),
    kpver: u32 = 0,
    flags: u32 = 0,
    hwbp_mode: i32 = 0,
    brp_slots: u32 = 0,
    wrp_slots: u32 = 0,
    ring_cap: u32 = 0,
    mdscr_el1: u64 = 0,
    total_hits: u64 = 0,
    sessions: u32 = 0,
    active_rules: u32 = 0,
    log_count: u32 = 0,
    log_seq: u32 = 0,
    logs: [2048]u8 = @splat(0),
};

comptime {
    if (@sizeOf(ProxyGrantReq) != 24) @compileError("ProxyGrantReq ABI size mismatch");
    if (@sizeOf(ScRuleReq) != 96) @compileError("ScRuleReq ABI size mismatch");
    if (@sizeOf(ScRuleReqV2) != 152) @compileError("ScRuleReqV2 ABI size mismatch");
    if (@sizeOf(KernelEvent) != 384) @compileError("KernelEvent ABI size mismatch");
    if (@sizeOf(RingStats) != 16) @compileError("RingStats ABI size mismatch");
    if (@sizeOf(MemReq) != 32) @compileError("MemReq ABI size mismatch");
    if (@sizeOf(HwbpReq) != 96) @compileError("HwbpReq ABI size mismatch");
    if (@sizeOf(HwbpAttachTidReq) != 8) @compileError("HwbpAttachTidReq ABI size mismatch");
    if (@sizeOf(UnameReq) != 336) @compileError("UnameReq ABI size mismatch");
    if (@sizeOf(DiagInfo) != 2120) @compileError("DiagInfo ABI size mismatch");
    if (@offsetOf(KernelEvent, "args") != 40) @compileError("KernelEvent args offset mismatch");
    if (@offsetOf(KernelEvent, "pc") != 96) @compileError("KernelEvent pc offset mismatch");
    if (@offsetOf(KernelEvent, "lr") != 104) @compileError("KernelEvent lr offset mismatch");
    if (@offsetOf(KernelEvent, "sp") != 112) @compileError("KernelEvent sp offset mismatch");
    if (@offsetOf(KernelEvent, "str") != 128) @compileError("KernelEvent str offset mismatch");
}

const SyscallDef = struct {
    nr: u32,
    name: []const u8,
    str_arg: i32 = -1,
};

const ARM64_SYSCALLS = [_]SyscallDef{
    .{ .nr = 21, .name = "epoll_ctl" },
    .{ .nr = 22, .name = "epoll_pwait" },
    .{ .nr = 23, .name = "dup" },
    .{ .nr = 24, .name = "dup3" },
    .{ .nr = 25, .name = "fcntl" },
    .{ .nr = 26, .name = "inotify_init1" },
    .{ .nr = 27, .name = "inotify_add_watch", .str_arg = 1 },
    .{ .nr = 29, .name = "ioctl" },
    .{ .nr = 33, .name = "mknodat", .str_arg = 1 },
    .{ .nr = 34, .name = "mkdirat", .str_arg = 1 },
    .{ .nr = 35, .name = "unlinkat", .str_arg = 1 },
    .{ .nr = 36, .name = "symlinkat", .str_arg = 0 },
    .{ .nr = 37, .name = "linkat", .str_arg = 1 },
    .{ .nr = 38, .name = "renameat", .str_arg = 1 },
    .{ .nr = 39, .name = "umount2", .str_arg = 0 },
    .{ .nr = 40, .name = "mount", .str_arg = 0 },
    .{ .nr = 48, .name = "faccessat", .str_arg = 1 },
    .{ .nr = 49, .name = "chdir", .str_arg = 0 },
    .{ .nr = 50, .name = "fchdir" },
    .{ .nr = 52, .name = "fchmod" },
    .{ .nr = 53, .name = "fchmodat", .str_arg = 1 },
    .{ .nr = 54, .name = "fchownat", .str_arg = 1 },
    .{ .nr = 56, .name = "openat", .str_arg = 1 },
    .{ .nr = 57, .name = "close" },
    .{ .nr = 59, .name = "pipe2" },
    .{ .nr = 61, .name = "getdents64" },
    .{ .nr = 62, .name = "lseek" },
    .{ .nr = 63, .name = "read" },
    .{ .nr = 64, .name = "write" },
    .{ .nr = 65, .name = "readv" },
    .{ .nr = 66, .name = "writev" },
    .{ .nr = 67, .name = "pread64" },
    .{ .nr = 68, .name = "pwrite64" },
    .{ .nr = 73, .name = "ppoll" },
    .{ .nr = 78, .name = "readlinkat", .str_arg = 1 },
    .{ .nr = 79, .name = "newfstatat", .str_arg = 1 },
    .{ .nr = 80, .name = "fstat" },
    .{ .nr = 93, .name = "exit" },
    .{ .nr = 94, .name = "exit_group" },
    .{ .nr = 95, .name = "waitid" },
    .{ .nr = 98, .name = "futex" },
    .{ .nr = 101, .name = "nanosleep" },
    .{ .nr = 113, .name = "clock_gettime" },
    .{ .nr = 117, .name = "ptrace" },
    .{ .nr = 129, .name = "kill" },
    .{ .nr = 130, .name = "tkill" },
    .{ .nr = 131, .name = "tgkill" },
    .{ .nr = 134, .name = "rt_sigaction" },
    .{ .nr = 135, .name = "rt_sigprocmask" },
    .{ .nr = 160, .name = "uname" },
    .{ .nr = 167, .name = "prctl" },
    .{ .nr = 169, .name = "gettimeofday" },
    .{ .nr = 172, .name = "getpid" },
    .{ .nr = 173, .name = "getppid" },
    .{ .nr = 174, .name = "getuid" },
    .{ .nr = 175, .name = "geteuid" },
    .{ .nr = 176, .name = "getgid" },
    .{ .nr = 177, .name = "getegid" },
    .{ .nr = 178, .name = "gettid" },
    .{ .nr = 179, .name = "sysinfo" },
    .{ .nr = 198, .name = "socket" },
    .{ .nr = 199, .name = "socketpair" },
    .{ .nr = 200, .name = "bind" },
    .{ .nr = 201, .name = "listen" },
    .{ .nr = 202, .name = "accept" },
    .{ .nr = 203, .name = "connect" },
    .{ .nr = 204, .name = "getsockname" },
    .{ .nr = 205, .name = "getpeername" },
    .{ .nr = 206, .name = "sendto" },
    .{ .nr = 207, .name = "recvfrom" },
    .{ .nr = 208, .name = "setsockopt" },
    .{ .nr = 209, .name = "getsockopt" },
    .{ .nr = 210, .name = "shutdown" },
    .{ .nr = 211, .name = "sendmsg" },
    .{ .nr = 212, .name = "recvmsg" },
    .{ .nr = 214, .name = "brk" },
    .{ .nr = 215, .name = "munmap" },
    .{ .nr = 216, .name = "mremap" },
    .{ .nr = 220, .name = "clone" },
    .{ .nr = 221, .name = "execve", .str_arg = 0 },
    .{ .nr = 222, .name = "mmap" },
    .{ .nr = 226, .name = "mprotect" },
    .{ .nr = 233, .name = "madvise" },
    .{ .nr = 242, .name = "accept4" },
    .{ .nr = 260, .name = "wait4" },
    .{ .nr = 276, .name = "renameat2", .str_arg = 1 },
    .{ .nr = 277, .name = "seccomp" },
    .{ .nr = 278, .name = "getrandom" },
    .{ .nr = 279, .name = "memfd_create", .str_arg = 0 },
    .{ .nr = 280, .name = "bpf" },
    .{ .nr = 281, .name = "execveat", .str_arg = 1 },
    .{ .nr = 291, .name = "statx", .str_arg = 1 },
    .{ .nr = 435, .name = "clone3" },
    .{ .nr = 437, .name = "openat2", .str_arg = 1 },
    .{ .nr = 439, .name = "faccessat2", .str_arg = 1 },
};

fn resolveSyscallByName(name: []const u8) ?SyscallDef {
    for (ARM64_SYSCALLS) |entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry;
    }
    return null;
}

fn findSyscallByNr(nr: u32) ?SyscallDef {
    for (ARM64_SYSCALLS) |entry| {
        if (entry.nr == nr) return entry;
    }
    return null;
}

var g_session_token: u64 = 0;

const CallbackEntry = struct {
    active: bool = false,
    rule_id: u32 = 0,
    lua_ref: c_int = lua.LUA_NOREF,
};

var g_cb_lock: sync.SpinLock = .{};
var g_callbacks: [MAX_CALLBACKS]CallbackEntry = @splat(.{});
var g_active_cb_count: std.atomic.Value(usize) = .init(0);
var g_poller_started: std.atomic.Value(bool) = .init(false);

fn sleepMs(ms: u64) void {
    const ts = std.os.linux.timespec{
        .sec = @intCast(ms / 1000),
        .nsec = @intCast((ms % 1000) * 1_000_000),
    };
    _ = std.os.linux.nanosleep(&ts, null);
}

fn registerCallbackRef(L: ?*lua.lua_State, rule_id: u32, fn_idx: c_int) bool {
    const abs_idx = if (fn_idx < 0) lua.lua_gettop(L) + fn_idx + 1 else fn_idx;
    lua.lua_pushvalue(L, abs_idx);
    const ref_id = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    if (ref_id == lua.LUA_REFNIL or ref_id == lua.LUA_NOREF) {
        return false;
    }

    g_cb_lock.lock();
    for (&g_callbacks) |*slot| {
        if (!slot.active) {
            slot.* = .{
                .active = true,
                .rule_id = rule_id,
                .lua_ref = ref_id,
            };
            _ = g_active_cb_count.fetchAdd(1, .acq_rel);
            g_cb_lock.unlock();
            ensurePollerStarted();
            return true;
        }
    }
    g_cb_lock.unlock();

    lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, ref_id);
    return false;
}

fn unregisterCallbackRef(L: ?*lua.lua_State, rule_id: u32) void {
    var removed_ref: c_int = lua.LUA_NOREF;
    g_cb_lock.lock();
    for (&g_callbacks) |*slot| {
        if (slot.active and slot.rule_id == rule_id) {
            removed_ref = slot.lua_ref;
            slot.* = .{};
            _ = g_active_cb_count.fetchSub(1, .acq_rel);
            break;
        }
    }
    g_cb_lock.unlock();
    if (removed_ref != lua.LUA_NOREF and L != null) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, removed_ref);
    }
}

fn clearAllCallbackRefs(L: ?*lua.lua_State) void {
    var refs: [MAX_CALLBACKS]c_int = @splat(lua.LUA_NOREF);
    var n: usize = 0;

    g_cb_lock.lock();
    for (&g_callbacks) |*slot| {
        if (slot.active) {
            if (slot.lua_ref != lua.LUA_NOREF) {
                refs[n] = slot.lua_ref;
                n += 1;
            }
            slot.* = .{};
        }
    }
    g_active_cb_count.store(0, .release);
    g_cb_lock.unlock();

    if (L != null) {
        for (refs[0..n]) |r| {
            lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, r);
        }
    }
}

fn lookupCallbackRef(rule_id: u32) c_int {
    g_cb_lock.lock();
    defer g_cb_lock.unlock();
    for (g_callbacks) |slot| {
        if (slot.active and slot.rule_id == rule_id) {
            return slot.lua_ref;
        }
    }
    return lua.LUA_NOREF;
}

fn hwModeName(bp_type: u32) ?[]const u8 {
    return switch (bp_type) {
        HW_TYPE_R => "r",
        HW_TYPE_W => "w",
        HW_TYPE_RW => "rw",
        HW_TYPE_X => "x",
        else => null,
    };
}

fn parseKvHexU64(text: []const u8, key: []const u8) ?u64 {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    while (it.next()) |tok| {
        if (std.mem.startsWith(u8, tok, key)) {
            return std.fmt.parseInt(u64, tok[key.len..], 16) catch null;
        }
    }
    return null;
}

fn parseKvDecU64(text: []const u8, key: []const u8) ?u64 {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    while (it.next()) |tok| {
        if (std.mem.startsWith(u8, tok, key)) {
            return std.fmt.parseInt(u64, tok[key.len..], 10) catch null;
        }
    }
    return null;
}

fn signalName(sig: u32) ?[]const u8 {
    return switch (sig) {
        1 => "SIGHUP",
        2 => "SIGINT",
        4 => "SIGILL",
        5 => "SIGTRAP",
        6 => "SIGABRT",
        7 => "SIGBUS",
        8 => "SIGFPE",
        9 => "SIGKILL",
        11 => "SIGSEGV",
        13 => "SIGPIPE",
        14 => "SIGALRM",
        15 => "SIGTERM",
        31 => "SIGSYS",
        else => null,
    };
}

fn pushEventTable(L: ?*lua.lua_State, ev: *const KernelEvent) void {
    lua.lua_createtable(L, 0, 24);
    const t = lua.lua_gettop(L);

    lua.lua_pushnumber(L, @floatFromInt(ev.seq));
    lua.lua_setfield(L, t, "seq");
    lua.lua_pushnumber(L, @floatFromInt(ev.ts_ns));
    lua.lua_setfield(L, t, "tsNs");
    lua.lua_pushinteger(L, @intCast(ev.rule_id));
    lua.lua_setfield(L, t, "ruleId");
    const kind_str: [*:0]const u8 = switch (ev.kind) {
        2 => "hook",
        3 => "hwbp",
        4 => "exit",
        else => "trace",
    };
    lua.lua_pushstring(L, kind_str);
    lua.lua_setfield(L, t, "kind");
    lua.lua_pushinteger(L, @intCast(ev.nr));
    lua.lua_setfield(L, t, "nr");
    if (ev.kind == 3) {
        if (hwModeName(ev.nr)) |mname| {
            lua.lua_pushlstring(L, mname.ptr, mname.len);
        } else {
            lua.lua_pushnil(L);
        }
        lua.lua_setfield(L, t, "mode");
        lua.lua_pushnil(L);
    } else if (ev.kind == EV_KIND_EXIT) {
        if (signalName(ev.nr)) |sname| {
            lua.lua_pushlstring(L, sname.ptr, sname.len);
        } else {
            lua.lua_pushstring(L, "EXIT");
        }
    } else if (findSyscallByNr(ev.nr)) |def| {
        lua.lua_pushlstring(L, def.name.ptr, def.name.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, t, "name");
    lua.lua_pushinteger(L, @intCast(ev.uid));
    lua.lua_setfield(L, t, "uid");
    lua.lua_pushinteger(L, @intCast(ev.tgid));
    lua.lua_setfield(L, t, "tgid");
    lua.lua_pushinteger(L, @intCast(ev.tid));
    lua.lua_setfield(L, t, "tid");
    lua.lua_pushinteger(L, @intCast(ev.ret));
    lua.lua_setfield(L, t, "ret");
    lua.lua_pushboolean(L, if ((ev.flags & EV_FLAG_SKIPPED) != 0) 1 else 0);
    lua.lua_setfield(L, t, "skipped");
    lua.lua_pushboolean(L, if ((ev.flags & EV_FLAG_HAS_RET) != 0) 1 else 0);
    lua.lua_setfield(L, t, "hasRet");

    lua.lua_createtable(L, 6, 0);
    const args_tbl = lua.lua_gettop(L);
    for (ev.args, 0..) |a, idx| {
        lua.lua_pushnumber(L, @floatFromInt(a));
        lua.lua_rawseti(L, args_tbl, @intCast(idx + 1));
    }
    lua.lua_setfield(L, t, "args");

    lua.lua_createtable(L, 0, 9);
    const regs_tbl = lua.lua_gettop(L);
    const reg_names = [_][*:0]const u8{ "x0", "x1", "x2", "x3", "x4", "x5" };
    for (ev.args, 0..) |a, idx| {
        lua.lua_pushnumber(L, @floatFromInt(a));
        lua.lua_setfield(L, regs_tbl, reg_names[idx]);
    }
    if (ev.sp != 0 or ev.kind == 3) {
        _ = helpers.pushPtr(L, @truncate(ev.sp));
        lua.lua_setfield(L, regs_tbl, "sp");
    }
    if (ev.lr != 0 or ev.kind == 3) {
        _ = helpers.pushPtr(L, @truncate(ev.lr));
        lua.lua_setfield(L, regs_tbl, "lr");
    }
    if (ev.pc != 0 or ev.kind == 3) {
        _ = helpers.pushPtr(L, @truncate(ev.pc));
        lua.lua_setfield(L, regs_tbl, "pc");
    }
    lua.lua_setfield(L, t, "regs");

    if (ev.pc != 0 or ev.kind == 3) {
        _ = helpers.pushPtr(L, @truncate(ev.pc));
        lua.lua_setfield(L, t, "pc");
    }
    if (ev.lr != 0 or ev.kind == 3) {
        _ = helpers.pushPtr(L, @truncate(ev.lr));
        lua.lua_setfield(L, t, "lr");
    }
    if (ev.sp != 0 or ev.kind == 3) {
        _ = helpers.pushPtr(L, @truncate(ev.sp));
        lua.lua_setfield(L, t, "sp");
    }

    const str_slice = std.mem.sliceTo(&ev.str, 0);
    if (str_slice.len > 0) {
        lua.lua_pushlstring(L, str_slice.ptr, str_slice.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, t, "str");

    if (ev.kind == 3) {
        lua.lua_pushinteger(L, @intCast(ev.str_arg_idx));
        lua.lua_setfield(L, t, "size");
        if (parseKvHexU64(str_slice, "addr=")) |a| {
            _ = helpers.pushPtr(L, @truncate(a));
            lua.lua_setfield(L, t, "addr");
        }
        if (parseKvDecU64(str_slice, "hits=")) |hits_v| {
            lua.lua_pushinteger(L, @intCast(hits_v));
            lua.lua_setfield(L, t, "hits");
        }
    } else if (ev.kind == EV_KIND_EXIT) {
        const eflags: u32 = @truncate(ev.args[2]);
        lua.lua_pushinteger(L, @intCast(ev.nr));
        lua.lua_setfield(L, t, "signal");
        if (signalName(ev.nr)) |sname| {
            lua.lua_pushlstring(L, sname.ptr, sname.len);
        } else {
            lua.lua_pushnil(L);
        }
        lua.lua_setfield(L, t, "signalName");
        lua.lua_pushinteger(L, @intCast(ev.args[0]));
        lua.lua_setfield(L, t, "status");
        lua.lua_pushinteger(L, @intCast(ev.ret));
        lua.lua_setfield(L, t, "exitCode");
        lua.lua_pushboolean(L, if ((eflags & EXIT_FLAG_GROUP_LEADER) != 0) 1 else 0);
        lua.lua_setfield(L, t, "isGroupLeader");
        lua.lua_pushboolean(L, if ((eflags & EXIT_FLAG_COREDUMP) != 0) 1 else 0);
        lua.lua_setfield(L, t, "coredump");
        lua.lua_pushboolean(L, if (ev.nr != 0) 1 else 0);
        lua.lua_setfield(L, t, "isCrash");
    }
}

fn kernelPollerThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    const batch = std.heap.c_allocator.alloc(KernelEvent, MAX_POLL_BATCH) catch {
        log.e(TAG, "Kernel poller thread OOM allocating event batch", .{});
        g_poller_started.store(false, .release);
        return null;
    };
    defer std.heap.c_allocator.free(batch);
    while (true) {
        if (g_active_cb_count.load(.acquire) == 0 or g_session_token == 0) {
            sleepMs(30);
            continue;
        }
        const cnt = switch (callBridgePrctlRaw(CMD_POLL_EVENTS, MAX_POLL_BATCH, @intFromPtr(batch.ptr))) {
            .ok => |n| @min(n, MAX_POLL_BATCH),
            .err => 0,
        };
        if (cnt == 0) {
            sleepMs(10);
            continue;
        }

        lua_engine.lock();
        if (lua_engine.getThreadState()) |L| {
            for (batch[0..cnt]) |*ev| {
                const cb_ref = lookupCallbackRef(ev.rule_id);
                if (cb_ref == lua.LUA_NOREF) continue;
                lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, cb_ref);
                if (!lua.lua_isfunction(L, -1)) {
                    lua.lua_pop(L, 1);
                    continue;
                }
                pushEventTable(L, ev);
                if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
                    var elen: usize = 0;
                    const eptr = lua.lua_tolstring(L, -1, &elen);
                    const emsg = if (eptr != null and elen > 0) eptr[0..elen] else "unknown error";
                    log.e(TAG, "Kernel event callback error: {s}", .{emsg});
                    lua.lua_pop(L, 1);
                }
                if (ev.kind == 3 and (ev.flags & EV_FLAG_SKIPPED) != 0) {
                    unregisterCallbackRef(L, ev.rule_id);
                }
            }
        }
        lua_engine.unlock();
    }
    return null;
}

fn ensurePollerStarted() void {
    if (g_poller_started.swap(true, .acq_rel)) return;
    var tid: usize = 0;
    const rc = bionic.pthread_create(&tid, null, kernelPollerThread, null);
    if (rc == 0) {
        _ = bionic.pthread_detach(tid);
    } else {
        g_poller_started.store(false, .release);
        log.e(TAG, "Failed to spawn Kernel event poller thread: errno={d}", .{rc});
    }
}

pub fn setSessionTokenFromHex(slice: []const u8) bool {
    const trimmed = std.mem.trim(u8, slice, " \t\r\n");
    if (trimmed.len == 0) {
        g_session_token = 0;
        return true;
    }
    const tok = parseHexToken(trimmed) orelse return false;
    g_session_token = tok;
    return true;
}

fn callAdminPrctl(cmd: usize, arg2: usize, arg3: usize, out_buf: ?[]u8) ?[]const u8 {
    if (comptime builtin.cpu.arch != .aarch64) return null;
    if (out_buf) |b| {
        if (b.len < 2) return null;
        @memset(b, 0);
        const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, arg2, arg3, @intFromPtr(b.ptr));
        if (std.os.linux.errno(rc) != .SUCCESS) return null;
        b[b.len - 1] = 0;
        return std.mem.sliceTo(b, 0);
    } else {
        const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, arg2, arg3, 0);
        if (std.os.linux.errno(rc) != .SUCCESS) return null;
        return "";
    }
}

pub fn adminStatus(out_buf: []u8) ?[]const u8 {
    return callAdminPrctl(CMD_ADMIN_STATUS, 0, 0, out_buf);
}

pub fn adminGrant(target_uid: u32, out_buf: []u8) ?[]const u8 {
    if (target_uid == 0) return null;
    return callAdminPrctl(CMD_ADMIN_GRANT, @as(usize, target_uid), 0, out_buf);
}

pub fn adminGrantProxy(controller_uid: u32, target_uid: u32, controller_tgid: i32, out_buf: []u8) ?[]const u8 {
    if (controller_uid == 0 or target_uid == 0 or controller_tgid < 0) return null;
    var req = ProxyGrantReq{
        .controller_uid = controller_uid,
        .target_uid = target_uid,
        .controller_tgid = controller_tgid,
        .flags = 0,
        .token = 0,
    };
    return callAdminPrctl(CMD_ADMIN_GRANT_PROXY, 0, @intFromPtr(&req), out_buf);
}

pub fn adminRevoke(target_uid: u32) bool {
    return callAdminPrctl(CMD_ADMIN_REVOKE, @as(usize, target_uid), 0, null) != null;
}

pub fn adminClearAll() bool {
    return callAdminPrctl(CMD_ADMIN_CLEAR_ALL, 0, 0, null) != null;
}

// ==================== Host RootService JNI Bridge & Default Target Context ====================

var g_host_bridge_lock: sync.SpinLock = .{};
var g_host_vm: [*c]jni.JavaVM = null;
var g_kpm_ctrl_cls: jni.jclass = null;
var g_mid_find_pids: jni.jmethodID = null;
var g_mid_read_maps: jni.jmethodID = null;
var g_mid_list_tids: jni.jmethodID = null;

var g_target_lock: sync.SpinLock = .{};
var g_target_pkg_buf: [192]u8 = @splat(0);
var g_target_pkg_len: usize = 0;
var g_target_uid: u32 = 0;
var g_target_pid: i32 = 0;

fn clearJniException(env: [*c]jni.JNIEnv) void {
    if (env == null) return;
    if (env.*.*.ExceptionCheck) |exc_check| {
        if (exc_check(env) != 0) {
            if (env.*.*.ExceptionClear) |exc_clear| exc_clear(env);
        }
    }
}

pub fn initHostJniBridge(vm: [*c]jni.JavaVM, env: [*c]jni.JNIEnv, is_host_app: bool) void {
    if (vm == null or env == null) return;
    const find_class = env.*.*.FindClass orelse return;
    const new_global_ref = env.*.*.NewGlobalRef orelse return;
    const get_static_method = env.*.*.GetStaticMethodID orelse return;

    const local_cls = find_class(env, "com/kulipai/splyra/runtime/KpmBridgeController");
    if (local_cls == null) {
        clearJniException(env);
        if (is_host_app) log.w(TAG, "initHostJniBridge: KpmBridgeController class not found", .{});
        return;
    }
    defer if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, local_cls);

    const mid_find = get_static_method(env, local_cls, "nativeBridgeFindPids", "(Ljava/lang/String;I)[I");
    if (mid_find == null) {
        clearJniException(env);
        if (is_host_app) log.w(TAG, "initHostJniBridge: nativeBridgeFindPids method not found", .{});
        return;
    }
    const mid_maps = get_static_method(env, local_cls, "nativeBridgeReadProcMaps", "(I)Ljava/lang/String;");
    if (mid_maps == null) {
        clearJniException(env);
        if (is_host_app) log.w(TAG, "initHostJniBridge: nativeBridgeReadProcMaps method not found", .{});
        return;
    }
    const mid_tids = get_static_method(env, local_cls, "nativeBridgeListTids", "(I)[I");
    if (mid_tids == null) {
        clearJniException(env);
        if (is_host_app) log.w(TAG, "initHostJniBridge: nativeBridgeListTids method not found", .{});
        return;
    }

    const global_cls = new_global_ref(env, local_cls);
    if (global_cls == null) {
        clearJniException(env);
        if (is_host_app) log.w(TAG, "initHostJniBridge: NewGlobalRef failed", .{});
        return;
    }

    g_host_bridge_lock.lock();
    const old_cls = g_kpm_ctrl_cls;
    g_host_vm = vm;
    g_kpm_ctrl_cls = global_cls;
    g_mid_find_pids = mid_find;
    g_mid_read_maps = mid_maps;
    g_mid_list_tids = mid_tids;
    g_host_bridge_lock.unlock();

    if (old_cls != null) {
        if (env.*.*.DeleteGlobalRef) |del_gref| del_gref(env, old_cls);
    }
}

fn acquireHostBridgeEnv(vm: [*c]jni.JavaVM) ?[*c]jni.JNIEnv {
    if (vm == null) return null;
    const get_env = vm.*.*.GetEnv orelse return null;
    var raw_env: ?*anyopaque = null;
    if (get_env(vm, &raw_env, jni.JNI_VERSION_1_6) == jni.JNI_OK and raw_env != null) {
        return @as([*c]jni.JNIEnv, @ptrCast(@alignCast(raw_env.?)));
    }
    const attach = vm.*.*.AttachCurrentThreadAsDaemon orelse return null;
    var attached: [*c]jni.JNIEnv = null;
    if (attach(vm, &attached, null) == jni.JNI_OK and attached != null) {
        return attached;
    }
    return null;
}

fn copyIntArrayFromJni(allocator: std.mem.Allocator, env: [*c]jni.JNIEnv, arr_obj: jni.jobject) ?[]i32 {
    if (arr_obj == null) return null;
    defer if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, arr_obj);
    const get_len = env.*.*.GetArrayLength orelse return null;
    const n_raw = get_len(env, arr_obj);
    if (n_raw <= 0) {
        return allocator.alloc(i32, 0) catch null;
    }
    const n: usize = @intCast(n_raw);
    const get_elems = env.*.*.GetIntArrayElements orelse return null;
    const rel_elems = env.*.*.ReleaseIntArrayElements orelse return null;
    const elems = get_elems(env, arr_obj, null) orelse return null;
    defer rel_elems(env, arr_obj, elems, jni.JNI_ABORT);

    const out = allocator.alloc(i32, n) catch return null;
    for (0..n) |i| {
        out[i] = @intCast(elems[i]);
    }
    return out;
}

fn bridgeFindPids(allocator: std.mem.Allocator, pkg: []const u8, uid_hint: u32) ?[]i32 {
    if (pkg.len == 0) return null;
    g_host_bridge_lock.lock();
    const vm = g_host_vm;
    const cls = g_kpm_ctrl_cls;
    const mid = g_mid_find_pids;
    g_host_bridge_lock.unlock();
    if (vm == null or cls == null or mid == null) return null;

    const env = acquireHostBridgeEnv(vm) orelse return null;
    const new_str = env.*.*.NewStringUTF orelse return null;
    const call_static = env.*.*.CallStaticObjectMethodA orelse return null;

    const pkg_z = allocator.dupeSentinel(u8, pkg, 0) catch return null;
    defer allocator.free(pkg_z);
    const jpkg = new_str(env, pkg_z.ptr);
    if (jpkg == null) {
        clearJniException(env);
        return null;
    }
    defer if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, jpkg);

    var jargs = [_]jni.jvalue{
        .{ .l = jpkg },
        .{ .i = @bitCast(uid_hint) },
    };
    const res_obj = call_static(env, cls, mid, &jargs);
    if (env.*.*.ExceptionCheck) |exc_check| {
        if (exc_check(env) != 0) {
            clearJniException(env);
            if (res_obj != null) {
                if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, res_obj);
            }
            return null;
        }
    }
    return copyIntArrayFromJni(allocator, env, res_obj);
}

fn bridgeReadProcMaps(allocator: std.mem.Allocator, pid: i32) ?[]u8 {
    if (pid <= 0) return null;
    g_host_bridge_lock.lock();
    const vm = g_host_vm;
    const cls = g_kpm_ctrl_cls;
    const mid = g_mid_read_maps;
    g_host_bridge_lock.unlock();
    if (vm == null or cls == null or mid == null) return null;

    const env = acquireHostBridgeEnv(vm) orelse return null;
    const call_static = env.*.*.CallStaticObjectMethodA orelse return null;
    const get_utf = env.*.*.GetStringUTFChars orelse return null;
    const rel_utf = env.*.*.ReleaseStringUTFChars orelse return null;

    var jargs = [_]jni.jvalue{
        .{ .i = pid },
    };
    const jstr = call_static(env, cls, mid, &jargs);
    if (env.*.*.ExceptionCheck) |exc_check| {
        if (exc_check(env) != 0) {
            clearJniException(env);
            if (jstr != null) {
                if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, jstr);
            }
            return null;
        }
    }
    if (jstr == null) return null;
    defer if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, jstr);

    const cstr = get_utf(env, jstr, null) orelse return null;
    defer rel_utf(env, jstr, cstr);
    const slice = std.mem.span(@as([*:0]const u8, @ptrCast(cstr)));
    return allocator.dupe(u8, slice) catch null;
}

fn bridgeListTids(allocator: std.mem.Allocator, pid: i32) ?[]i32 {
    if (pid <= 0) return null;
    g_host_bridge_lock.lock();
    const vm = g_host_vm;
    const cls = g_kpm_ctrl_cls;
    const mid = g_mid_list_tids;
    g_host_bridge_lock.unlock();
    if (vm == null or cls == null or mid == null) return null;

    const env = acquireHostBridgeEnv(vm) orelse return null;
    const call_static = env.*.*.CallStaticObjectMethodA orelse return null;

    var jargs = [_]jni.jvalue{
        .{ .i = pid },
    };
    const res_obj = call_static(env, cls, mid, &jargs);
    if (env.*.*.ExceptionCheck) |exc_check| {
        if (exc_check(env) != 0) {
            clearJniException(env);
            if (res_obj != null) {
                if (env.*.*.DeleteLocalRef) |del_ref| del_ref(env, res_obj);
            }
            return null;
        }
    }
    return copyIntArrayFromJni(allocator, env, res_obj);
}

fn findPidsByPackageDirect(allocator: std.mem.Allocator, pkg: []const u8) ?[]i32 {
    if (pkg.len == 0) return null;
    const dir = bionic.opendir("/proc") orelse return null;
    defer _ = bionic.closedir(dir);

    var exact: std.ArrayList(i32) = .empty;
    defer exact.deinit(allocator);
    var subproc: std.ArrayList(i32) = .empty;
    defer subproc.deinit(allocator);

    while (true) {
        const ent = bionic.readdir(dir) orelse break;
        const name = std.mem.sliceTo(&ent.d_name, 0);
        if (name.len == 0 or name[0] < '0' or name[0] > '9') continue;
        const pid = std.fmt.parseInt(i32, name, 10) catch continue;
        if (pid <= 0) continue;

        var pbuf: [64]u8 = @splat(0);
        const cpath = std.fmt.bufPrint(pbuf[0 .. pbuf.len - 1], "/proc/{d}/cmdline", .{pid}) catch continue;
        pbuf[cpath.len] = 0;
        const fd = bionic.open(@ptrCast(pbuf[0..cpath.len :0].ptr), bionic.O_RDONLY, @as(c_int, 0));
        if (fd < 0) continue;
        var cmd_buf: [256]u8 = undefined;
        const nr = bionic.read(fd, &cmd_buf, cmd_buf.len);
        _ = bionic.close(fd);
        if (nr <= 0) continue;
        const raw = cmd_buf[0..@intCast(nr)];
        const proc_name = std.mem.sliceTo(raw, 0);
        if (std.mem.eql(u8, proc_name, pkg)) {
            exact.append(allocator, pid) catch return null;
        } else if (proc_name.len > pkg.len and std.mem.startsWith(u8, proc_name, pkg) and proc_name[pkg.len] == ':') {
            subproc.append(allocator, pid) catch return null;
        }
    }

    var merged: std.ArrayList(i32) = .empty;
    errdefer merged.deinit(allocator);
    std.mem.sort(i32, exact.items, {}, std.sort.asc(i32));
    std.mem.sort(i32, subproc.items, {}, std.sort.asc(i32));
    merged.appendSlice(allocator, exact.items) catch return null;
    merged.appendSlice(allocator, subproc.items) catch return null;
    return merged.toOwnedSlice(allocator) catch null;
}

pub fn setTargetContext(pkg: []const u8, uid: u32, pid: i32) void {
    g_target_lock.lock();
    defer g_target_lock.unlock();
    const trimmed = std.mem.trim(u8, pkg, " \t\r\n");
    const n = @min(trimmed.len, g_target_pkg_buf.len - 1);
    @memset(&g_target_pkg_buf, 0);
    if (n > 0) @memcpy(g_target_pkg_buf[0..n], trimmed[0..n]);
    g_target_pkg_len = n;
    g_target_uid = uid;
    g_target_pid = if (pid > 0) pid else 0;
}

pub fn clearTargetContext() void {
    g_target_lock.lock();
    defer g_target_lock.unlock();
    @memset(&g_target_pkg_buf, 0);
    g_target_pkg_len = 0;
    g_target_uid = 0;
    g_target_pid = 0;
}

pub fn getDefaultTargetPid() i32 {
    g_target_lock.lock();
    defer g_target_lock.unlock();
    return g_target_pid;
}

fn snapshotTargetPkg(buf: *[192]u8) struct { pkg: []const u8, uid: u32, pid: i32 } {
    g_target_lock.lock();
    defer g_target_lock.unlock();
    if (g_target_pkg_len > 0) {
        @memcpy(buf[0..g_target_pkg_len], g_target_pkg_buf[0..g_target_pkg_len]);
    }
    return .{
        .pkg = buf[0..g_target_pkg_len],
        .uid = g_target_uid,
        .pid = g_target_pid,
    };
}

fn queryPackagePids(allocator: std.mem.Allocator, pkg: []const u8, uid_hint: u32) ?[]i32 {
    if (bridgeFindPids(allocator, pkg, uid_hint)) |list| return list;
    return findPidsByPackageDirect(allocator, pkg);
}

fn resolveEffectivePid(explicit_pid: ?i32) i32 {
    if (explicit_pid) |p| return p;
    var buf: [192]u8 = undefined;
    const snap = snapshotTargetPkg(&buf);
    if (snap.pid > 0) return snap.pid;
    if (snap.pkg.len > 0) {
        const alloc = std.heap.c_allocator;
        if (queryPackagePids(alloc, snap.pkg, snap.uid)) |pids_slice| {
            defer alloc.free(pids_slice);
            if (pids_slice.len > 0 and pids_slice[0] > 0) {
                g_target_lock.lock();
                if (g_target_pid == 0 and g_target_pkg_len == snap.pkg.len) {
                    g_target_pid = pids_slice[0];
                }
                g_target_lock.unlock();
                return pids_slice[0];
            }
        }
    }
    return 0;
}

const ParsedOptPid = union(enum) {
    omitted,
    explicit: i32,
    invalid,
};

fn parseOptTablePid(L: ?*lua.lua_State, idx: c_int) ParsedOptPid {
    if (!lua.lua_istable(L, idx)) return .omitted;
    lua.lua_getfield(L, idx, "pid");
    defer lua.lua_pop(L, 1);
    if (lua.lua_isnil(L, -1)) return .omitted;
    if (lua.lua_type(L, -1) != lua.LUA_TNUMBER) return .invalid;
    const p = lua.lua_tointeger(L, -1);
    if (p < 0 or p > std.math.maxInt(i32)) return .invalid;
    return .{ .explicit = @intCast(p) };
}

const PrctlResult = union(enum) {
    ok: usize,
    err: [*:0]const u8,
};

fn callBridgePrctlRaw(cmd: usize, in_val: usize, out_val: usize) PrctlResult {
    if (comptime builtin.cpu.arch != .aarch64) {
        return .{ .err = "Kernel bridge currently supports arm64 only" };
    }
    if (g_session_token == 0) {
        return .{ .err = "Kernel session token not set (call Kernel.setToken(hex))" };
    }
    const token_arg: usize = @intCast(g_session_token);
    const rc = std.os.linux.syscall5(.prctl, SPLYRA_PRCTL_MAGIC, cmd, token_arg, in_val, out_val);
    const err = std.os.linux.errno(rc);
    if (err != .SUCCESS) {
        return .{ .err = @tagName(err).ptr };
    }
    return .{ .ok = rc };
}

fn callBridgePrctl(cmd: usize, in_ptr: ?[*:0]const u8, out_buf: ?[]u8) PrctlResult {
    const in_addr: usize = if (in_ptr) |p| @intFromPtr(p) else 0;
    const out_addr: usize = if (out_buf) |b| @intFromPtr(b.ptr) else 0;
    return callBridgePrctlRaw(cmd, in_addr, out_addr);
}

fn parseHexToken(s: []const u8) ?u64 {
    var trimmed = std.mem.trim(u8, s, " \t\r\n");
    if (std.mem.startsWith(u8, trimmed, "0x") or std.mem.startsWith(u8, trimmed, "0X")) {
        trimmed = trimmed[2..];
    }
    if (trimmed.len == 0 or trimmed.len > 16) return null;
    const val = std.fmt.parseInt(u64, trimmed, 16) catch return null;
    if (val == 0) return null;
    return val;
}

/// Kernel.setToken(hexStrOrNum) -> boolean, [err]
fn l_set_token(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_isnoneornil(L, 1)) {
        g_session_token = 0;
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, 1, &len);
        const slice = if (ptr != null and len > 0) ptr[0..len] else "";
        const tok = parseHexToken(slice) orelse {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, "invalid non-zero hex token");
            return 2;
        };
        g_session_token = tok;
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (lua.lua_type(L, 1) == lua.LUA_TNUMBER) {
        const n = lua.lua_tonumber(L, 1);
        if (n <= 0 or n > 9007199254740992.0) {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, "pass token as 16-char hex string to preserve 64-bit precision");
            return 2;
        }
        g_session_token = @intFromFloat(n);
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    lua.lua_pushboolean(L, 0);
    lua.lua_pushstring(L, "Kernel.setToken expects hex string or positive integer");
    return 2;
}

/// Kernel.getToken() -> string | nil
fn l_get_token(L: ?*lua.lua_State) callconv(.c) c_int {
    if (g_session_token == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    var buf: [20]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "{x:0>16}", .{g_session_token}) catch {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

/// Kernel.isAvailable() -> boolean
fn l_is_available(L: ?*lua.lua_State) callconv(.c) c_int {
    var out_buf: [MAX_OUT_LEN]u8 = @splat(0);
    const ok = switch (callBridgePrctl(CMD_PING, null, &out_buf)) {
        .ok => true,
        .err => false,
    };
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

/// Kernel.ping() -> string | (nil, err)
fn l_ping(L: ?*lua.lua_State) callconv(.c) c_int {
    var out_buf: [MAX_OUT_LEN]u8 = @splat(0);
    switch (callBridgePrctl(CMD_PING, null, &out_buf)) {
        .ok => {
            const s = std.mem.sliceTo(&out_buf, 0);
            lua.lua_pushlstring(L, s.ptr, s.len);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.syscallNr(name) -> integer | nil
fn l_syscall_nr(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) == lua.LUA_TNUMBER) {
        const v = lua.lua_tointeger(L, 1);
        if (v >= 0) {
            lua.lua_pushinteger(L, v);
            return 1;
        }
        lua.lua_pushnil(L);
        return 1;
    }
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    if (resolveSyscallByName(slice)) |def| {
        lua.lua_pushinteger(L, @intCast(def.nr));
    } else {
        lua.lua_pushnil(L);
    }
    return 1;
}

/// Kernel.syscallName(nr) -> string | nil
fn l_syscall_name(L: ?*lua.lua_State) callconv(.c) c_int {
    const raw = lua.luaL_checkinteger(L, 1);
    if (raw < 0 or raw > std.math.maxInt(u32)) {
        lua.lua_pushnil(L);
        return 1;
    }
    if (findSyscallByNr(@intCast(raw))) |def| {
        lua.lua_pushlstring(L, def.name.ptr, def.name.len);
    } else {
        lua.lua_pushnil(L);
    }
    return 1;
}

fn copyBoundedZ(slice: []const u8, comptime max_len: usize, buf: *[max_len + 1]u8, reject_tab: bool) ?[*:0]const u8 {
    if (slice.len == 0 or slice.len > max_len) return null;
    if (std.mem.indexOfScalar(u8, slice, 0) != null) return null;
    if (reject_tab and std.mem.indexOfScalar(u8, slice, '\t') != null) return null;
    @memcpy(buf[0..slice.len], slice);
    buf[slice.len] = 0;
    return @ptrCast(buf);
}

fn checkPatternBuf(L: ?*lua.lua_State, idx: c_int, buf: *[MAX_PATTERN_LEN + 1]u8) ?[*:0]const u8 {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, idx, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    return copyBoundedZ(slice, MAX_PATTERN_LEN, buf, false);
}

fn readStringFieldZ(
    L: ?*lua.lua_State,
    table_idx: c_int,
    field: [*:0]const u8,
    comptime max_len: usize,
    buf: *[max_len + 1]u8,
) ?[*:0]const u8 {
    lua.lua_getfield(L, table_idx, field);
    defer lua.lua_pop(L, 1);
    if (lua.lua_type(L, -1) != lua.LUA_TSTRING) return null;
    var len: usize = 0;
    const ptr = lua.lua_tolstring(L, -1, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    return copyBoundedZ(slice, max_len, buf, false);
}

fn parseUidScopeOpt(L: ?*lua.lua_State, idx: c_int) bool {
    if (!lua.lua_istable(L, idx)) return false;

    lua.lua_getfield(L, idx, "scope");
    if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
        var slen: usize = 0;
        const sptr = lua.lua_tolstring(L, -1, &slen);
        const sslice = if (sptr != null and slen > 0) sptr[0..slen] else "";
        if (std.ascii.eqlIgnoreCase(sslice, "uid")) {
            lua.lua_pop(L, 1);
            return true;
        }
    }
    lua.lua_pop(L, 1);

    const bool_keys = [_][*:0]const u8{ "allUid", "uidScope", "persistUid" };
    for (bool_keys) |k| {
        lua.lua_getfield(L, idx, k);
        const hit = !lua.lua_isnil(L, -1) and (lua.lua_toboolean(L, -1) != 0);
        lua.lua_pop(L, 1);
        if (hit) return true;
    }
    return false;
}

fn readHandlePersistFlag(L: ?*lua.lua_State, tbl_idx: c_int) usize {
    lua.lua_getfield(L, tbl_idx, "_persist_uid");
    const persist = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    return if (persist) RULE_PERSIST_UID else 0;
}

fn setHandleScopeFields(L: ?*lua.lua_State, tbl_idx: c_int, persist_uid: bool) void {
    lua.lua_pushboolean(L, if (persist_uid) 1 else 0);
    lua.lua_setfield(L, tbl_idx, "_persist_uid");
    const scope_str: []const u8 = if (persist_uid) "uid" else "process";
    lua.lua_pushlstring(L, scope_str.ptr, scope_str.len);
    lua.lua_setfield(L, tbl_idx, "scope");
}

fn pushRuleHandleCommon(
    L: ?*lua.lua_State,
    primary_key: [*:0]const u8,
    primary_val: []const u8,
    secondary_key: ?[*:0]const u8,
    secondary_val: []const u8,
    slot: usize,
    persist_uid: bool,
    unhook_fn: lua.lua_CFunction,
    enable_fn: lua.lua_CFunction,
    session_kind: [*:0]const u8,
) c_int {
    lua.lua_createtable(L, 0, 12);
    const h = lua.lua_gettop(L);
    lua.lua_pushlstring(L, primary_val.ptr, primary_val.len);
    lua.lua_setfield(L, h, primary_key);
    if (secondary_key) |sk| {
        lua.lua_pushlstring(L, secondary_val.ptr, secondary_val.len);
        lua.lua_setfield(L, h, sk);
    }
    lua.lua_pushinteger(L, @intCast(slot));
    lua.lua_setfield(L, h, "slot");
    setHandleScopeFields(L, h, persist_uid);
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushboolean(L, 1);
    lua.lua_setfield(L, h, "_enabled");
    lua.lua_pushcfunction(L, unhook_fn);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, unhook_fn);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
    lua.lua_pushcfunction(L, enable_fn);
    lua.lua_setfield(L, h, "enable");
    lua.lua_pushcfunction(L, l_rule_is_enabled);
    lua.lua_setfield(L, h, "isEnabled");
    helpers.registerSessionResource(L, session_kind, h, primary_val);
    return 1;
}

fn l_rule_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const res = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    lua.lua_pushboolean(L, if (res) 1 else 0);
    return 1;
}

fn isHandleEnabled(L: ?*lua.lua_State, idx: c_int) bool {
    lua.lua_getfield(L, idx, "_unhooked");
    const unhooked = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (unhooked) return false;
    lua.lua_getfield(L, idx, "_enabled");
    const enabled = if (lua.lua_isnil(L, -1)) true else (lua.lua_toboolean(L, -1) != 0);
    lua.lua_pop(L, 1);
    return enabled;
}

fn l_rule_is_enabled(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_pushboolean(L, if (isHandleEnabled(L, 1)) 1 else 0);
    return 1;
}

const EnableCheck = union(enum) {
    done: c_int,
    toggle: bool,
};

fn beginHandleEnable(L: ?*lua.lua_State) EnableCheck {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const unhooked = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (unhooked) {
        lua.lua_pushboolean(L, 0);
        return .{ .done = 1 };
    }
    lua.lua_getfield(L, 1, "_enabled");
    const cur = if (lua.lua_isnil(L, -1)) true else (lua.lua_toboolean(L, -1) != 0);
    lua.lua_pop(L, 1);
    if (lua.lua_isnoneornil(L, 2)) {
        lua.lua_pushboolean(L, if (cur) 1 else 0);
        return .{ .done = 1 };
    }
    const want = lua.lua_toboolean(L, 2) != 0;
    if (want == cur) {
        lua.lua_pushboolean(L, 1);
        return .{ .done = 1 };
    }
    return .{ .toggle = want };
}

fn checkAndUnmarkHandle(L: ?*lua.lua_State) bool {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const already = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    return already;
}

fn markHandleUnhooked(L: ?*lua.lua_State) void {
    lua.lua_pushboolean(L, 1);
    lua.lua_setfield(L, 1, "_unhooked");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, 1, "_enabled");
}

fn PatternRuleOps(comptime add_cmd: usize, comptime del_cmd: usize) type {
    return struct {
        fn unhook(L: ?*lua.lua_State) callconv(.c) c_int {
            if (checkAndUnmarkHandle(L)) {
                lua.lua_pushboolean(L, 0);
                return 1;
            }
            if (!isHandleEnabled(L, 1)) {
                markHandleUnhooked(L);
                lua.lua_pushboolean(L, 1);
                return 1;
            }
            var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
            const pat_z = readStringFieldZ(L, 1, "pattern", MAX_PATTERN_LEN, &pat_buf) orelse {
                lua.lua_pushboolean(L, 0);
                return 1;
            };
            switch (callBridgePrctl(del_cmd, pat_z, null)) {
                .ok => |cnt| {
                    markHandleUnhooked(L);
                    lua.lua_pushboolean(L, if (cnt > 0) 1 else 0);
                    return 1;
                },
                .err => |msg| {
                    lua.lua_pushboolean(L, 0);
                    lua.lua_pushstring(L, msg);
                    return 2;
                },
            }
        }

        fn enable(L: ?*lua.lua_State) callconv(.c) c_int {
            const want = switch (beginHandleEnable(L)) {
                .done => |n| return n,
                .toggle => |w| w,
            };
            var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
            const pat_z = readStringFieldZ(L, 1, "pattern", MAX_PATTERN_LEN, &pat_buf) orelse {
                lua.lua_pushboolean(L, 0);
                return 1;
            };
            const cmd = if (want) add_cmd else del_cmd;
            const out_arg: usize = if (want) readHandlePersistFlag(L, 1) else 0;
            switch (callBridgePrctlRaw(cmd, @intFromPtr(pat_z), out_arg)) {
                .ok => {
                    lua.lua_pushboolean(L, if (want) 1 else 0);
                    lua.lua_setfield(L, 1, "_enabled");
                    lua.lua_pushboolean(L, 1);
                    return 1;
                },
                .err => |msg| {
                    lua.lua_pushboolean(L, 0);
                    lua.lua_pushstring(L, msg);
                    return 2;
                },
            }
        }
    };
}

const HidePathOps = PatternRuleOps(CMD_HIDE_ADD, CMD_HIDE_DEL);
const HideFdOps = PatternRuleOps(CMD_FD_HIDE_ADD, CMD_FD_HIDE_DEL);

fn patternRuleAdd(
    L: ?*lua.lua_State,
    comptime add_cmd: usize,
    unhook_fn: lua.lua_CFunction,
    enable_fn: lua.lua_CFunction,
    session_kind: [*:0]const u8,
) c_int {
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = checkPatternBuf(L, 1, &pat_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "pattern must be 1..63 non-NUL bytes");
        return 2;
    };
    const pat_slice = std.mem.span(pat_z);
    const persist_uid = parseUidScopeOpt(L, 2);
    const persist_flag: usize = if (persist_uid) RULE_PERSIST_UID else 0;
    switch (callBridgePrctlRaw(add_cmd, @intFromPtr(pat_z), persist_flag)) {
        .ok => |slot| return pushRuleHandleCommon(
            L,
            "pattern",
            pat_slice,
            null,
            "",
            slot,
            persist_uid,
            unhook_fn,
            enable_fn,
            session_kind,
        ),
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn patternRuleDel(L: ?*lua.lua_State, comptime del_cmd: usize) c_int {
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = checkPatternBuf(L, 1, &pat_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "pattern must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (callBridgePrctl(del_cmd, pat_z, null)) {
        .ok => |cnt| {
            lua.lua_pushinteger(L, @intCast(cnt));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.hidePath(pattern) -> RuleHandle | (nil, err)
fn l_hide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    return patternRuleAdd(L, CMD_HIDE_ADD, HidePathOps.unhook, HidePathOps.enable, "kernel_hide");
}

/// Kernel.unhidePath(pattern) -> count | (nil, err)
fn l_unhide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    return patternRuleDel(L, CMD_HIDE_DEL);
}

/// Kernel.hideFd(pattern) -> RuleHandle | (nil, err)
fn l_hide_fd(L: ?*lua.lua_State) callconv(.c) c_int {
    return patternRuleAdd(L, CMD_FD_HIDE_ADD, HideFdOps.unhook, HideFdOps.enable, "kernel_fd_hide");
}

/// Kernel.unhideFd(pattern) -> count | (nil, err)
fn l_unhide_fd(L: ?*lua.lua_State) callconv(.c) c_int {
    return patternRuleDel(L, CMD_FD_HIDE_DEL);
}

fn copyUnameField(
    L: ?*lua.lua_State,
    table_idx: c_int,
    field: [*:0]const u8,
    bit: u32,
    dst: *[UNAME_FIELD_LEN]u8,
    mask: *u32,
) ?[*:0]const u8 {
    lua.lua_getfield(L, table_idx, field);
    defer lua.lua_pop(L, 1);
    if (lua.lua_isnil(L, -1)) return null;
    if (lua.lua_type(L, -1) != lua.LUA_TSTRING) return "uname fields must be strings";
    var len: usize = 0;
    const ptr = lua.lua_tolstring(L, -1, &len);
    const slice = if (ptr != null and len > 0) ptr[0..len] else "";
    if (slice.len >= UNAME_FIELD_LEN or std.mem.indexOfScalar(u8, slice, 0) != null) {
        return "uname field must be 0..64 non-NUL bytes";
    }
    @memset(dst, 0);
    if (slice.len > 0) @memcpy(dst[0..slice.len], slice);
    mask.* |= bit;
    return null;
}

fn l_uname_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    if (!isHandleEnabled(L, 1)) {
        markHandleUnhooked(L);
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    switch (callBridgePrctlRaw(CMD_UNAME_CLEAR, 0, 0)) {
        .ok => |cnt| {
            markHandleUnhooked(L);
            lua.lua_pushboolean(L, if (cnt > 0) 1 else 0);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_uname_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const want = switch (beginHandleEnable(L)) {
        .done => |n| return n,
        .toggle => |w| w,
    };
    if (!want) {
        switch (callBridgePrctlRaw(CMD_UNAME_CLEAR, 0, 0)) {
            .ok => {
                lua.lua_pushboolean(L, 0);
                lua.lua_setfield(L, 1, "_enabled");
                lua.lua_pushboolean(L, 1);
                return 1;
            },
            .err => |msg| {
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }
    lua.lua_getfield(L, 1, "_req_bytes");
    defer lua.lua_pop(L, 1);
    if (lua.lua_type(L, -1) != lua.LUA_TSTRING) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var rlen: usize = 0;
    const rptr = lua.lua_tolstring(L, -1, &rlen);
    if (rptr == null or rlen < @sizeOf(UnameReq)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var req: UnameReq = .{};
    @memcpy(std.mem.asBytes(&req), rptr[0..@sizeOf(UnameReq)]);
    const persist_flag = readHandlePersistFlag(L, 1);
    switch (callBridgePrctlRaw(CMD_UNAME_SET, @intFromPtr(&req), persist_flag)) {
        .ok => {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_enabled");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.spoofUname(opts) -> HookHandle | (nil, err)
fn l_spoof_uname(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) != lua.LUA_TTABLE) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "spoofUname expects opts table");
        return 2;
    }
    var req: UnameReq = .{};
    const fields = [_]struct { name: [*:0]const u8, bit: u32, dst: *[UNAME_FIELD_LEN]u8 }{
        .{ .name = "sysname", .bit = UNAME_F_SYSNAME, .dst = &req.sysname },
        .{ .name = "nodename", .bit = UNAME_F_NODENAME, .dst = &req.nodename },
        .{ .name = "release", .bit = UNAME_F_RELEASE, .dst = &req.release },
        .{ .name = "version", .bit = UNAME_F_VERSION, .dst = &req.version },
        .{ .name = "machine", .bit = UNAME_F_MACHINE, .dst = &req.machine },
    };
    for (fields) |f| {
        if (copyUnameField(L, 1, f.name, f.bit, f.dst, &req.mask)) |err_msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, err_msg);
            return 2;
        }
    }
    if (req.mask == 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "spoofUname requires at least one of sysname, nodename, release, version, machine");
        return 2;
    }

    const persist_uid = parseUidScopeOpt(L, 1);
    const persist_flag: usize = if (persist_uid) RULE_PERSIST_UID else 0;
    switch (callBridgePrctlRaw(CMD_UNAME_SET, @intFromPtr(&req), persist_flag)) {
        .ok => |slot| {
            lua.lua_createtable(L, 0, 11);
            const h = lua.lua_gettop(L);
            const req_bytes = std.mem.asBytes(&req);
            lua.lua_pushlstring(L, req_bytes.ptr, req_bytes.len);
            lua.lua_setfield(L, h, "_req_bytes");
            lua.lua_pushinteger(L, @intCast(slot));
            lua.lua_setfield(L, h, "slot");
            setHandleScopeFields(L, h, persist_uid);
            lua.lua_pushboolean(L, 0);
            lua.lua_setfield(L, h, "_unhooked");
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, h, "_enabled");
            lua.lua_pushcfunction(L, l_uname_unhook);
            lua.lua_setfield(L, h, "unhook");
            lua.lua_pushcfunction(L, l_uname_unhook);
            lua.lua_setfield(L, h, "remove");
            lua.lua_pushcfunction(L, l_rule_is_unhooked);
            lua.lua_setfield(L, h, "isUnhooked");
            lua.lua_pushcfunction(L, l_uname_enable);
            lua.lua_setfield(L, h, "enable");
            lua.lua_pushcfunction(L, l_rule_is_enabled);
            lua.lua_setfield(L, h, "isEnabled");
            helpers.registerSessionResource(L, "kernel_uname", h, "spoofUname");
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_redirect_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    if (!isHandleEnabled(L, 1)) {
        markHandleUnhooked(L);
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const from_z = readStringFieldZ(L, 1, "from", MAX_PATTERN_LEN, &from_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_REDIRECT_DEL, from_z, null)) {
        .ok => |cnt| {
            markHandleUnhooked(L);
            lua.lua_pushboolean(L, if (cnt > 0) 1 else 0);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_redirect_rule_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const want = switch (beginHandleEnable(L)) {
        .done => |n| return n,
        .toggle => |w| w,
    };
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const from_z = readStringFieldZ(L, 1, "from", MAX_PATTERN_LEN, &from_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    if (!want) {
        switch (callBridgePrctl(CMD_REDIRECT_DEL, from_z, null)) {
            .ok => {
                lua.lua_pushboolean(L, 0);
                lua.lua_setfield(L, 1, "_enabled");
                lua.lua_pushboolean(L, 1);
                return 1;
            },
            .err => |msg| {
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }
    var to_buf: [MAX_REDIRECT_TO_LEN + 1]u8 = undefined;
    const to_z = readStringFieldZ(L, 1, "to", MAX_REDIRECT_TO_LEN, &to_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    const from_slice = std.mem.span(from_z);
    const to_slice = std.mem.span(to_z);
    var combined: [MAX_PATTERN_LEN + 1 + MAX_REDIRECT_TO_LEN + 1]u8 = undefined;
    @memcpy(combined[0..from_slice.len], from_slice);
    combined[from_slice.len] = '\t';
    @memcpy(combined[from_slice.len + 1 ..][0..to_slice.len], to_slice);
    combined[from_slice.len + 1 + to_slice.len] = 0;
    const combined_z: [*:0]const u8 = @ptrCast(&combined);
    const persist_flag = readHandlePersistFlag(L, 1);
    switch (callBridgePrctlRaw(CMD_REDIRECT_ADD, @intFromPtr(combined_z), persist_flag)) {
        .ok => {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_enabled");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.redirectPath(fromPattern, toPath) -> RedirectHandle | (nil, err)
fn l_redirect_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var from_len: usize = 0;
    const from_ptr = lua.luaL_checklstring(L, 1, &from_len);
    const from_slice = if (from_ptr != null and from_len > 0) from_ptr[0..from_len] else "";
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    if (copyBoundedZ(from_slice, MAX_PATTERN_LEN, &from_buf, true) == null) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "fromPattern must be 1..63 non-NUL non-TAB bytes");
        return 2;
    }

    var to_len: usize = 0;
    const to_ptr = lua.luaL_checklstring(L, 2, &to_len);
    const to_slice = if (to_ptr != null and to_len > 0) to_ptr[0..to_len] else "";
    var to_buf: [MAX_REDIRECT_TO_LEN + 1]u8 = undefined;
    if (copyBoundedZ(to_slice, MAX_REDIRECT_TO_LEN, &to_buf, false) == null) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "toPath must be 1..191 non-NUL bytes");
        return 2;
    }

    var combined: [MAX_PATTERN_LEN + 1 + MAX_REDIRECT_TO_LEN + 1]u8 = undefined;
    @memcpy(combined[0..from_slice.len], from_slice);
    combined[from_slice.len] = '\t';
    @memcpy(combined[from_slice.len + 1 ..][0..to_slice.len], to_slice);
    combined[from_slice.len + 1 + to_slice.len] = 0;
    const combined_z: [*:0]const u8 = @ptrCast(&combined);
    const persist_uid = parseUidScopeOpt(L, 3);
    const persist_flag: usize = if (persist_uid) RULE_PERSIST_UID else 0;

    switch (callBridgePrctlRaw(CMD_REDIRECT_ADD, @intFromPtr(combined_z), persist_flag)) {
        .ok => |slot| return pushRuleHandleCommon(
            L,
            "from",
            from_slice,
            "to",
            to_slice,
            slot,
            persist_uid,
            l_redirect_rule_unhook,
            l_redirect_rule_enable,
            "kernel_redirect",
        ),
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.unredirectPath(fromPattern) -> count | (nil, err)
fn l_unredirect_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const from_z = checkPatternBuf(L, 1, &from_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "fromPattern must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (callBridgePrctl(CMD_REDIRECT_DEL, from_z, null)) {
        .ok => |cnt| {
            lua.lua_pushinteger(L, @intCast(cnt));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_maps_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    if (!isHandleEnabled(L, 1)) {
        markHandleUnhooked(L);
        lua.lua_pushboolean(L, 1);
        return 1;
    }

    lua.lua_getfield(L, 1, "keywords");
    if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
        const kws_idx = lua.lua_gettop(L);
        const n = lua.lua_objlen(L, kws_idx);
        var removed_any = false;
        var idx: c_int = 1;
        while (idx <= @as(c_int, @intCast(n))) : (idx += 1) {
            lua.lua_rawgeti(L, kws_idx, idx);
            if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
                var klen: usize = 0;
                const kptr = lua.lua_tolstring(L, -1, &klen);
                const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
                var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
                if (copyBoundedZ(kslice, MAX_PATTERN_LEN, &kw_buf, false)) |kw_z| {
                    switch (callBridgePrctl(CMD_MAPS_DEL, kw_z, null)) {
                        .ok => |cnt| {
                            if (cnt > 0) removed_any = true;
                        },
                        .err => |msg| {
                            lua.lua_pop(L, 2);
                            lua.lua_pushboolean(L, 0);
                            lua.lua_pushstring(L, msg);
                            return 2;
                        },
                    }
                }
            }
            lua.lua_pop(L, 1);
        }
        lua.lua_pop(L, 1);
        markHandleUnhooked(L);
        lua.lua_pushboolean(L, if (removed_any) 1 else 0);
        return 1;
    }
    lua.lua_pop(L, 1);

    var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const kw_z = readStringFieldZ(L, 1, "keyword", MAX_PATTERN_LEN, &kw_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_MAPS_DEL, kw_z, null)) {
        .ok => |cnt| {
            markHandleUnhooked(L);
            lua.lua_pushboolean(L, if (cnt > 0) 1 else 0);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_maps_rule_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const want = switch (beginHandleEnable(L)) {
        .done => |n| return n,
        .toggle => |w| w,
    };
    const cmd = if (want) CMD_MAPS_ADD else CMD_MAPS_DEL;
    const undo_cmd = if (want) CMD_MAPS_DEL else CMD_MAPS_ADD;
    const persist_flag = readHandlePersistFlag(L, 1);
    const cmd_out: usize = if (want) persist_flag else 0;
    const undo_out: usize = if (want) 0 else persist_flag;

    lua.lua_getfield(L, 1, "keywords");
    if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
        const kws_idx = lua.lua_gettop(L);
        const n = lua.lua_objlen(L, kws_idx);
        var idx: c_int = 1;
        while (idx <= @as(c_int, @intCast(n))) : (idx += 1) {
            lua.lua_rawgeti(L, kws_idx, idx);
            if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
                var klen: usize = 0;
                const kptr = lua.lua_tolstring(L, -1, &klen);
                const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
                var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
                if (copyBoundedZ(kslice, MAX_PATTERN_LEN, &kw_buf, false)) |kw_z| {
                    switch (callBridgePrctlRaw(cmd, @intFromPtr(kw_z), cmd_out)) {
                        .ok => {},
                        .err => |msg| {
                            var r: c_int = 1;
                            while (r < idx) : (r += 1) {
                                lua.lua_rawgeti(L, kws_idx, r);
                                var rklen: usize = 0;
                                const rkptr = lua.lua_tolstring(L, -1, &rklen);
                                const rkslice = if (rkptr != null and rklen > 0) rkptr[0..rklen] else "";
                                var rb: [MAX_PATTERN_LEN + 1]u8 = undefined;
                                if (copyBoundedZ(rkslice, MAX_PATTERN_LEN, &rb, false)) |rz| {
                                    _ = callBridgePrctlRaw(undo_cmd, @intFromPtr(rz), undo_out);
                                }
                                lua.lua_pop(L, 1);
                            }
                            lua.lua_pop(L, 2);
                            lua.lua_pushboolean(L, 0);
                            lua.lua_pushstring(L, msg);
                            return 2;
                        },
                    }
                }
            }
            lua.lua_pop(L, 1);
        }
        lua.lua_pop(L, 1);
        lua.lua_pushboolean(L, if (want) 1 else 0);
        lua.lua_setfield(L, 1, "_enabled");
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    lua.lua_pop(L, 1);

    var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const kw_z = readStringFieldZ(L, 1, "keyword", MAX_PATTERN_LEN, &kw_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctlRaw(cmd, @intFromPtr(kw_z), cmd_out)) {
        .ok => {
            lua.lua_pushboolean(L, if (want) 1 else 0);
            lua.lua_setfield(L, 1, "_enabled");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.hideMaps(keywordOrList) -> MapsHandle | (nil, err)
fn l_hide_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    const persist_uid = parseUidScopeOpt(L, 2);
    const persist_flag: usize = if (persist_uid) RULE_PERSIST_UID else 0;

    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
        const kw_z = checkPatternBuf(L, 1, &kw_buf) orelse {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
            return 2;
        };
        const kw_slice = std.mem.span(kw_z);
        switch (callBridgePrctlRaw(CMD_MAPS_ADD, @intFromPtr(kw_z), persist_flag)) {
            .ok => |slot| return pushRuleHandleCommon(
                L,
                "keyword",
                kw_slice,
                null,
                "",
                slot,
                persist_uid,
                l_maps_rule_unhook,
                l_maps_rule_enable,
                "kernel_maps",
            ),
            .err => |msg| {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    if (lua.lua_type(L, 1) == lua.LUA_TTABLE) {
        const count = lua.lua_objlen(L, 1);
        if (count == 0) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "hideMaps list must not be empty");
            return 2;
        }

        lua.lua_createtable(L, 0, 7);
        const h = lua.lua_gettop(L);
        lua.lua_createtable(L, @intCast(count), 0);
        const kws_tbl = lua.lua_gettop(L);

        var idx: c_int = 1;
        while (idx <= @as(c_int, @intCast(count))) : (idx += 1) {
            lua.lua_rawgeti(L, 1, idx);
            if (lua.lua_type(L, -1) != lua.LUA_TSTRING) {
                lua.lua_pop(L, 3);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "all hideMaps list elements must be strings");
                return 2;
            }
            var klen: usize = 0;
            const kptr = lua.lua_tolstring(L, -1, &klen);
            const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
            var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
            const kw_z = copyBoundedZ(kslice, MAX_PATTERN_LEN, &kw_buf, false) orelse {
                lua.lua_pop(L, 3);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
                return 2;
            };
            switch (callBridgePrctlRaw(CMD_MAPS_ADD, @intFromPtr(kw_z), persist_flag)) {
                .ok => {
                    lua.lua_rawseti(L, kws_tbl, idx);
                },
                .err => |msg| {
                    var r: c_int = 1;
                    while (r < idx) : (r += 1) {
                        lua.lua_rawgeti(L, kws_tbl, r);
                        var rklen: usize = 0;
                        const rkptr = lua.lua_tolstring(L, -1, &rklen);
                        const rkslice = if (rkptr != null and rklen > 0) rkptr[0..rklen] else "";
                        var rb: [MAX_PATTERN_LEN + 1]u8 = undefined;
                        if (copyBoundedZ(rkslice, MAX_PATTERN_LEN, &rb, false)) |rz| {
                            _ = callBridgePrctl(CMD_MAPS_DEL, rz, null);
                        }
                        lua.lua_pop(L, 1);
                    }
                    lua.lua_pop(L, 3);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, msg);
                    return 2;
                },
            }
        }

        lua.lua_setfield(L, h, "keywords");
        setHandleScopeFields(L, h, persist_uid);
        lua.lua_pushboolean(L, 0);
        lua.lua_setfield(L, h, "_unhooked");
        lua.lua_pushboolean(L, 1);
        lua.lua_setfield(L, h, "_enabled");
        lua.lua_pushcfunction(L, l_maps_rule_unhook);
        lua.lua_setfield(L, h, "unhook");
        lua.lua_pushcfunction(L, l_maps_rule_unhook);
        lua.lua_setfield(L, h, "remove");
        lua.lua_pushcfunction(L, l_rule_is_unhooked);
        lua.lua_setfield(L, h, "isUnhooked");
        lua.lua_pushcfunction(L, l_maps_rule_enable);
        lua.lua_setfield(L, h, "enable");
        lua.lua_pushcfunction(L, l_rule_is_enabled);
        lua.lua_setfield(L, h, "isEnabled");
        helpers.registerSessionResource(L, "kernel_maps", h, "maps_list");
        return 1;
    }

    lua.lua_pushnil(L);
    lua.lua_pushstring(L, "hideMaps expects string or array of strings");
    return 2;
}

/// Kernel.unhideMaps(keyword) -> count | (nil, err)
fn l_unhide_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const kw_z = checkPatternBuf(L, 1, &kw_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (callBridgePrctl(CMD_MAPS_DEL, kw_z, null)) {
        .ok => |cnt| {
            lua.lua_pushinteger(L, @intCast(cnt));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_policy_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    if (!isHandleEnabled(L, 1)) {
        markHandleUnhooked(L);
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    lua.lua_getfield(L, 1, "_disable_bits");
    var bits: usize = @intCast(@max(0, lua.lua_tointeger(L, -1)));
    lua.lua_pop(L, 1);
    if (bits == 0) {
        lua.lua_getfield(L, 1, "_bits");
        bits = @intCast(@max(0, lua.lua_tointeger(L, -1)));
        lua.lua_pop(L, 1);
    }
    if (bits == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const persist_flag = readHandlePersistFlag(L, 1);
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, persist_flag)) {
        .ok => {
            markHandleUnhooked(L);
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_policy_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const want = switch (beginHandleEnable(L)) {
        .done => |n| return n,
        .toggle => |w| w,
    };
    const key: [*:0]const u8 = if (want) "_bits" else "_disable_bits";
    lua.lua_getfield(L, 1, key);
    var bits: usize = @intCast(@max(0, lua.lua_tointeger(L, -1)));
    lua.lua_pop(L, 1);
    if (bits == 0) {
        lua.lua_getfield(L, 1, "_bits");
        bits = @intCast(@max(0, lua.lua_tointeger(L, -1)));
        lua.lua_pop(L, 1);
    }
    if (bits == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const opt: usize = readHandlePersistFlag(L, 1) | (if (want) POLICY_ENABLE_BIT else 0);
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, opt)) {
        .ok => {
            lua.lua_pushboolean(L, if (want) 1 else 0);
            lua.lua_setfield(L, 1, "_enabled");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn pushPolicyHandle(
    L: ?*lua.lua_State,
    enable_bits: usize,
    disable_bits: usize,
    enabled: bool,
    persist_uid: bool,
    label: []const u8,
) c_int {
    lua.lua_createtable(L, 0, 11);
    const h = lua.lua_gettop(L);
    lua.lua_pushinteger(L, @intCast(enable_bits));
    lua.lua_setfield(L, h, "_bits");
    lua.lua_pushinteger(L, @intCast(disable_bits));
    lua.lua_setfield(L, h, "_disable_bits");
    setHandleScopeFields(L, h, persist_uid);
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushboolean(L, if (enabled) 1 else 0);
    lua.lua_setfield(L, h, "_enabled");
    lua.lua_pushcfunction(L, l_policy_unhook);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, l_policy_unhook);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
    lua.lua_pushcfunction(L, l_policy_enable);
    lua.lua_setfield(L, h, "enable");
    lua.lua_pushcfunction(L, l_rule_is_enabled);
    lua.lua_setfield(L, h, "isEnabled");
    helpers.registerSessionResource(L, "kernel_policy", h, label);
    return 1;
}

fn setSinglePolicy(L: ?*lua.lua_State, bits: usize, label: []const u8) c_int {
    var enabled = true;
    var opts_idx: c_int = 2;
    if (lua.lua_istable(L, 1)) {
        opts_idx = 1;
    } else if (!lua.lua_isnoneornil(L, 1)) {
        enabled = lua.lua_toboolean(L, 1) != 0;
    }
    const persist_uid = parseUidScopeOpt(L, opts_idx);
    const persist_flag: usize = if (persist_uid) RULE_PERSIST_UID else 0;
    const opt: usize = persist_flag | (if (enabled) POLICY_ENABLE_BIT else 0);
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, opt)) {
        .ok => return pushPolicyHandle(L, bits, bits, enabled, persist_uid, label),
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.hideTracerPid([enabled], [opts]) -> PolicyHandle | (nil, err)
fn l_hide_tracer_pid(L: ?*lua.lua_State) callconv(.c) c_int {
    return setSinglePolicy(L, POLICY_HIDE_TRACER_PID, "hideTracerPid");
}

/// Kernel.blockPtrace([enabled], [opts]) -> PolicyHandle | (nil, err)
fn l_block_ptrace(L: ?*lua.lua_State) callconv(.c) c_int {
    return setSinglePolicy(L, POLICY_BLOCK_PTRACE, "blockPtrace");
}

/// Kernel.blockSelfKill([enabled], [opts]) -> PolicyHandle | (nil, err)
fn l_block_self_kill(L: ?*lua.lua_State) callconv(.c) c_int {
    var enabled = true;
    var opts_idx: c_int = 2;
    if (lua.lua_istable(L, 1)) {
        opts_idx = 1;
    } else if (!lua.lua_isnoneornil(L, 1)) {
        enabled = lua.lua_toboolean(L, 1) != 0;
    }
    var block_exit_grp: ?bool = null;
    if (lua.lua_type(L, opts_idx) == lua.LUA_TTABLE) {
        lua.lua_getfield(L, opts_idx, "blockExitGroup");
        if (!lua.lua_isnil(L, -1)) {
            block_exit_grp = lua.lua_toboolean(L, -1) != 0;
        }
        lua.lua_pop(L, 1);
    }
    const persist_uid = parseUidScopeOpt(L, opts_idx);
    const persist_flag: usize = if (persist_uid) RULE_PERSIST_UID else 0;

    var enable_bits: usize = POLICY_BLOCK_SELF_KILL;
    if (block_exit_grp == true) {
        enable_bits |= POLICY_BLOCK_EXIT_GRP;
    }
    const disable_bits: usize = POLICY_BLOCK_SELF_KILL | POLICY_BLOCK_EXIT_GRP;

    if (!enabled) {
        switch (callBridgePrctlRaw(CMD_POLICY_SET, disable_bits, persist_flag)) {
            .ok => return pushPolicyHandle(L, enable_bits, disable_bits, false, persist_uid, "blockSelfKill"),
            .err => |msg| {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    switch (callBridgePrctlRaw(CMD_POLICY_SET, enable_bits, persist_flag | POLICY_ENABLE_BIT)) {
        .ok => {
            if (block_exit_grp == false) {
                _ = callBridgePrctlRaw(CMD_POLICY_SET, POLICY_BLOCK_EXIT_GRP, persist_flag);
            }
            return pushPolicyHandle(L, enable_bits, disable_bits, true, persist_uid, "blockSelfKill");
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.getPolicies() -> table | (nil, err)
fn l_get_policies(L: ?*lua.lua_State) callconv(.c) c_int {
    switch (callBridgePrctlRaw(CMD_POLICY_GET, 0, 0)) {
        .ok => |mask| {
            lua.lua_createtable(L, 0, 4);
            const t = lua.lua_gettop(L);
            lua.lua_pushboolean(L, if ((mask & POLICY_HIDE_TRACER_PID) != 0) 1 else 0);
            lua.lua_setfield(L, t, "hideTracerPid");
            lua.lua_pushboolean(L, if ((mask & POLICY_BLOCK_PTRACE) != 0) 1 else 0);
            lua.lua_setfield(L, t, "blockPtrace");
            lua.lua_pushboolean(L, if ((mask & POLICY_BLOCK_SELF_KILL) != 0) 1 else 0);
            lua.lua_setfield(L, t, "blockSelfKill");
            lua.lua_pushboolean(L, if ((mask & POLICY_BLOCK_EXIT_GRP) != 0) 1 else 0);
            lua.lua_setfield(L, t, "blockExitGroup");
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn parseSyscallArg(L: ?*lua.lua_State, idx: c_int) ?struct { nr: u32, def_str_arg: i32 } {
    switch (lua.lua_type(L, idx)) {
        lua.LUA_TNUMBER => {
            const v = lua.lua_tointeger(L, idx);
            if (v < 0 or v > std.math.maxInt(u32)) return null;
            const nr: u32 = @intCast(v);
            const def_str = if (findSyscallByNr(nr)) |d| d.str_arg else -1;
            return .{ .nr = nr, .def_str_arg = def_str };
        },
        lua.LUA_TSTRING => {
            var len: usize = 0;
            const ptr = lua.lua_tolstring(L, idx, &len);
            const slice = if (ptr != null and len > 0) ptr[0..len] else "";
            const def = resolveSyscallByName(slice) orelse return null;
            return .{ .nr = def.nr, .def_str_arg = def.str_arg };
        },
        else => return null,
    }
}

fn parseFilterOpts(L: ?*lua.lua_State, opts_idx: c_int, req: *ScRuleReq) ?[*:0]const u8 {
    if (lua.lua_type(L, opts_idx) != lua.LUA_TTABLE) return null;

    lua.lua_getfield(L, opts_idx, "strArg");
    if (!lua.lua_isnil(L, -1)) {
        const sidx = lua.lua_tointeger(L, -1);
        if (sidx < -1 or sidx > 5) {
            lua.lua_pop(L, 1);
            return "opts.strArg must be -1..5";
        }
        req.str_arg_idx = @intCast(sidx);
    }
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, opts_idx, "match");
    if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
        var mlen: usize = 0;
        const mptr = lua.lua_tolstring(L, -1, &mlen);
        const mslice = if (mptr != null and mlen > 0) mptr[0..mlen] else "";
        if (mslice.len == 0 or mslice.len > MAX_PATTERN_LEN or std.mem.indexOfScalar(u8, mslice, 0) != null) {
            lua.lua_pop(L, 1);
            return "opts.match must be 1..63 non-NUL bytes";
        }
        if (req.str_arg_idx < 0) {
            lua.lua_pop(L, 1);
            return "opts.match requires a string syscall arg or opts.strArg (0..5)";
        }
        req.flags |= SC_FLAG_MATCH_STR;
        @memcpy(req.match_str[0..mslice.len], mslice);
        req.match_str[mslice.len] = 0;
    }
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, opts_idx, "matchArg");
    if (!lua.lua_isnil(L, -1)) {
        const aidx = lua.lua_tointeger(L, -1);
        if (aidx < 0 or aidx > 5) {
            lua.lua_pop(L, 1);
            return "opts.matchArg must be 0..5";
        }
        lua.lua_pop(L, 1);
        lua.lua_getfield(L, opts_idx, "matchVal");
        if (lua.lua_isnil(L, -1)) {
            lua.lua_pop(L, 1);
            return "opts.matchArg requires opts.matchVal";
        }
        const mval_num = lua.lua_tonumber(L, -1);
        lua.lua_pop(L, 1);
        req.flags |= SC_FLAG_MATCH_ARG;
        req.match_arg_idx = @intCast(aidx);
        req.match_arg_val = @bitCast(@as(i64, @intFromFloat(mval_num)));
    } else {
        lua.lua_pop(L, 1);
    }

    if (parseUidScopeOpt(L, opts_idx)) {
        req.flags |= SC_FLAG_PERSIST_UID;
    }

    return null;
}

fn l_sc_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    var removed_any = false;

    lua.lua_getfield(L, 1, "ruleIds");
    if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
        const ids_idx = lua.lua_gettop(L);
        const n = lua.lua_objlen(L, ids_idx);
        var i: c_int = 1;
        while (i <= @as(c_int, @intCast(n))) : (i += 1) {
            lua.lua_rawgeti(L, ids_idx, i);
            const rid_i = lua.lua_tointeger(L, -1);
            lua.lua_pop(L, 1);
            if (rid_i > 0) {
                const rid: u32 = @intCast(rid_i);
                unregisterCallbackRef(L, rid);
                switch (callBridgePrctlRaw(CMD_SC_RULE_DEL, rid, 0)) {
                    .ok => |cnt| {
                        if (cnt > 0) removed_any = true;
                    },
                    .err => {},
                }
            }
        }
        lua.lua_pop(L, 1);
        markHandleUnhooked(L);
        lua.lua_pushboolean(L, if (removed_any) 1 else 0);
        return 1;
    }
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, 1, "ruleId");
    const rid_i = lua.lua_tointeger(L, -1);
    lua.lua_pop(L, 1);
    if (rid_i > 0) {
        const rid: u32 = @intCast(rid_i);
        unregisterCallbackRef(L, rid);
        switch (callBridgePrctlRaw(CMD_SC_RULE_DEL, rid, 0)) {
            .ok => |cnt| {
                removed_any = cnt > 0;
            },
            .err => |msg| {
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    markHandleUnhooked(L);
    lua.lua_pushboolean(L, if (removed_any) 1 else 0);
    return 1;
}

fn l_sc_rule_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const want = switch (beginHandleEnable(L)) {
        .done => |n| return n,
        .toggle => |w| w,
    };
    const en_arg: usize = if (want) 1 else 0;
    const prev_arg: usize = if (want) 0 else 1;

    lua.lua_getfield(L, 1, "ruleIds");
    if (lua.lua_type(L, -1) == lua.LUA_TTABLE) {
        const ids_idx = lua.lua_gettop(L);
        const n = lua.lua_objlen(L, ids_idx);
        var i: c_int = 1;
        while (i <= @as(c_int, @intCast(n))) : (i += 1) {
            lua.lua_rawgeti(L, ids_idx, i);
            const rid_i = lua.lua_tointeger(L, -1);
            lua.lua_pop(L, 1);
            if (rid_i > 0) {
                const rid: usize = @intCast(rid_i);
                switch (callBridgePrctlRaw(CMD_RULE_SET_ENABLED, rid, en_arg)) {
                    .ok => {},
                    .err => |msg| {
                        var r: c_int = 1;
                        while (r < i) : (r += 1) {
                            lua.lua_rawgeti(L, ids_idx, r);
                            const old_rid = lua.lua_tointeger(L, -1);
                            lua.lua_pop(L, 1);
                            if (old_rid > 0) {
                                _ = callBridgePrctlRaw(CMD_RULE_SET_ENABLED, @intCast(old_rid), prev_arg);
                            }
                        }
                        lua.lua_pop(L, 1);
                        lua.lua_pushboolean(L, 0);
                        lua.lua_pushstring(L, msg);
                        return 2;
                    },
                }
            }
        }
        lua.lua_pop(L, 1);
        lua.lua_pushboolean(L, if (want) 1 else 0);
        lua.lua_setfield(L, 1, "_enabled");
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, 1, "ruleId");
    const rid_i = lua.lua_tointeger(L, -1);
    lua.lua_pop(L, 1);
    if (rid_i <= 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    switch (callBridgePrctlRaw(CMD_RULE_SET_ENABLED, @intCast(rid_i), en_arg)) {
        .ok => {
            lua.lua_pushboolean(L, if (want) 1 else 0);
            lua.lua_setfield(L, 1, "_enabled");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.traceSyscall(nrOrNames, [callback], [opts]) -> TraceHandle | (nil, err)
fn l_trace_syscall(L: ?*lua.lua_State) callconv(.c) c_int {
    var cb_idx: c_int = 0;
    var opts_idx: c_int = 0;
    if (lua.lua_type(L, 2) == lua.LUA_TFUNCTION) {
        cb_idx = 2;
        if (lua.lua_type(L, 3) == lua.LUA_TTABLE) opts_idx = 3;
    } else if (lua.lua_type(L, 2) == lua.LUA_TTABLE) {
        opts_idx = 2;
    } else if (!lua.lua_isnoneornil(L, 2)) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "Kernel.traceSyscall expects callback function or opts table as arg #2");
        return 2;
    }

    const MaxBatch = 16;
    var nrs: [MaxBatch]u32 = undefined;
    var str_args: [MaxBatch]i32 = undefined;
    var count: usize = 0;

    if (lua.lua_type(L, 1) == lua.LUA_TTABLE) {
        const tbl_len = lua.lua_objlen(L, 1);
        if (tbl_len == 0 or tbl_len > MaxBatch) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "traceSyscall array length must be 1..16");
            return 2;
        }
        var idx: c_int = 1;
        while (idx <= @as(c_int, @intCast(tbl_len))) : (idx += 1) {
            lua.lua_rawgeti(L, 1, idx);
            const parsed = parseSyscallArg(L, -1) orelse {
                lua.lua_pop(L, 1);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "unknown or invalid syscall in list");
                return 2;
            };
            lua.lua_pop(L, 1);
            nrs[count] = parsed.nr;
            str_args[count] = parsed.def_str_arg;
            count += 1;
        }
    } else {
        const parsed = parseSyscallArg(L, 1) orelse {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "unknown or invalid syscall name/number");
            return 2;
        };
        nrs[0] = parsed.nr;
        str_args[0] = parsed.def_str_arg;
        count = 1;
    }

    var rule_ids: [MaxBatch]u32 = @splat(0);
    var added: usize = 0;

    for (0..count) |i| {
        var req: ScRuleReq = .{
            .nr = nrs[i],
            .flags = SC_FLAG_TRACE,
            .str_arg_idx = str_args[i],
            .match_arg_idx = -1,
        };
        if (opts_idx != 0) {
            if (parseFilterOpts(L, opts_idx, &req)) |err_msg| {
                for (rule_ids[0..added]) |rid| {
                    unregisterCallbackRef(L, rid);
                    _ = callBridgePrctlRaw(CMD_SC_RULE_DEL, rid, 0);
                }
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, err_msg);
                return 2;
            }
        }
        switch (callBridgePrctlRaw(CMD_SC_RULE_ADD, @intFromPtr(&req), 0)) {
            .ok => |rid_raw| {
                const rid: u32 = @intCast(rid_raw);
                if (cb_idx != 0) {
                    if (!registerCallbackRef(L, rid, cb_idx)) {
                        _ = callBridgePrctlRaw(CMD_SC_RULE_DEL, rid, 0);
                        for (rule_ids[0..added]) |old_id| {
                            unregisterCallbackRef(L, old_id);
                            _ = callBridgePrctlRaw(CMD_SC_RULE_DEL, old_id, 0);
                        }
                        lua.lua_pushnil(L);
                        lua.lua_pushstring(L, "callback table full (max 64)");
                        return 2;
                    }
                }
                rule_ids[added] = rid;
                added += 1;
            },
            .err => |msg| {
                for (rule_ids[0..added]) |old_id| {
                    unregisterCallbackRef(L, old_id);
                    _ = callBridgePrctlRaw(CMD_SC_RULE_DEL, old_id, 0);
                }
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    lua.lua_createtable(L, 0, 8);
    const h = lua.lua_gettop(L);
    setHandleScopeFields(L, h, opts_idx != 0 and parseUidScopeOpt(L, opts_idx));

    lua.lua_createtable(L, @intCast(added), 0);
    for (rule_ids[0..added], 0..) |rid, idx| {
        lua.lua_pushinteger(L, @intCast(rid));
        lua.lua_rawseti(L, -2, @intCast(idx + 1));
    }
    lua.lua_setfield(L, h, "ruleIds");

    lua.lua_createtable(L, @intCast(added), 0);
    for (nrs[0..added], 0..) |nr_v, idx| {
        lua.lua_pushinteger(L, @intCast(nr_v));
        lua.lua_rawseti(L, -2, @intCast(idx + 1));
    }
    lua.lua_setfield(L, h, "nrs");

    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushboolean(L, 1);
    lua.lua_setfield(L, h, "_enabled");
    lua.lua_pushcfunction(L, l_sc_rule_unhook);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, l_sc_rule_unhook);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
    lua.lua_pushcfunction(L, l_sc_rule_enable);
    lua.lua_setfield(L, h, "enable");
    lua.lua_pushcfunction(L, l_rule_is_enabled);
    lua.lua_setfield(L, h, "isEnabled");
    helpers.registerSessionResource(L, "kernel_trace", h, "traceSyscall");
    return 1;
}

fn parseSyscallSetValue(L: ?*lua.lua_State, idx: c_int) ?u64 {
    switch (lua.lua_type(L, idx)) {
        lua.LUA_TNUMBER => return @bitCast(@as(i64, @intCast(lua.lua_tointeger(L, idx)))),
        lua.LUA_TSTRING => {
            var len: usize = 0;
            const ptr = lua.lua_tolstring(L, idx, &len) orelse return null;
            const text = ptr[0..len];
            if (text.len == 0) return null;
            if (std.mem.startsWith(u8, text, "0x") or std.mem.startsWith(u8, text, "0X"))
                return std.fmt.parseInt(u64, text[2..], 16) catch null;
            if (std.fmt.parseInt(i64, text, 10)) |signed| {
                return @bitCast(signed);
            } else |_| {
                return std.fmt.parseInt(u64, text, 10) catch null;
            }
        },
        lua.LUA_TUSERDATA, lua.LUA_TLIGHTUSERDATA => {
            const ptr = helpers.checkAddr(L, idx) orelse return null;
            return @intCast(ptr);
        },
        else => return null,
    }
}

/// Kernel.hookSyscall(nrOrName, opts) -> HookHandle | (nil, err)
fn l_hook_syscall(L: ?*lua.lua_State) callconv(.c) c_int {
    const parsed = parseSyscallArg(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "unknown or invalid syscall name/number");
        return 2;
    };
    if (lua.lua_type(L, 2) != lua.LUA_TTABLE) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "Kernel.hookSyscall expects opts table as arg #2");
        return 2;
    }

    var req: ScRuleReqV2 = .{
        .nr = parsed.nr,
        .flags = 0,
        .str_arg_idx = parsed.def_str_arg,
        .match_arg_idx = -1,
    };

    if (parseFilterOpts(L, 2, @ptrCast(&req))) |err_msg| {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, err_msg);
        return 2;
    }

    lua.lua_getfield(L, 2, "setArgs");
    if (!lua.lua_isnil(L, -1)) {
        if (lua.lua_type(L, -1) != lua.LUA_TTABLE) {
            lua.lua_pop(L, 1);
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "opts.setArgs must be a table keyed by syscall arg index 0..5");
            return 2;
        }
        const set_tbl = lua.lua_gettop(L);
        var arg_idx: c_int = 0;
        while (arg_idx < 6) : (arg_idx += 1) {
            lua.lua_rawgeti(L, set_tbl, arg_idx);
            if (!lua.lua_isnil(L, -1)) {
                const value = parseSyscallSetValue(L, -1) orelse {
                    lua.lua_pop(L, 2);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "opts.setArgs values must be integers, Ptrs, or decimal/0x strings");
                    return 2;
                };
                req.set_arg_mask |= @as(u32, 1) << @as(u5, @intCast(arg_idx));
                req.set_args[@intCast(arg_idx)] = value;
            }
            lua.lua_pop(L, 1);
        }
        if (req.set_arg_mask != 0) req.flags |= SC_FLAG_SET_ARGS;
        lua.lua_pop(L, 1);
    } else {
        lua.lua_pop(L, 1);
    }

    lua.lua_getfield(L, 2, "skip");
    const skip = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);

    var has_ret = false;
    var ret_v: i64 = 0;
    lua.lua_getfield(L, 2, "ret");
    if (!lua.lua_isnil(L, -1)) {
        has_ret = true;
        ret_v = @intCast(lua.lua_tointeger(L, -1));
    }
    lua.lua_pop(L, 1);

    if (!has_ret) {
        lua.lua_getfield(L, 2, "setRet");
        if (!lua.lua_isnil(L, -1)) {
            has_ret = true;
            ret_v = @intCast(lua.lua_tointeger(L, -1));
        }
        lua.lua_pop(L, 1);
    }

    if (skip) {
        req.flags |= SC_FLAG_SKIP;
        req.ret_val = ret_v;
    } else if (has_ret) {
        req.flags |= SC_FLAG_SET_RET;
        req.ret_val = ret_v;
    }

    lua.lua_getfield(L, 2, "trace");
    const want_trace = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);

    var has_cb = false;
    lua.lua_getfield(L, 2, "onMatch");
    if (lua.lua_type(L, -1) == lua.LUA_TFUNCTION) {
        has_cb = true;
    } else {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
    }
    const cb_stack_idx = lua.lua_gettop(L);

    if (want_trace or has_cb) {
        req.flags |= SC_FLAG_TRACE;
    }

    if ((req.flags & (SC_FLAG_TRACE | SC_FLAG_SKIP | SC_FLAG_SET_RET)) == 0 and req.set_arg_mask == 0) {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "hookSyscall requires at least one of setArgs, skip, ret/setRet, trace, or onMatch");
        return 2;
    }

    const add_cmd = if (req.set_arg_mask != 0) CMD_SC_RULE_ADD_V2 else CMD_SC_RULE_ADD;
    switch (callBridgePrctlRaw(add_cmd, @intFromPtr(&req), 0)) {
        .ok => |rid_raw| {
            const rid: u32 = @intCast(rid_raw);
            if (has_cb) {
                if (!registerCallbackRef(L, rid, cb_stack_idx)) {
                    _ = callBridgePrctlRaw(CMD_SC_RULE_DEL, rid, 0);
                    lua.lua_pop(L, 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "callback table full (max 64)");
                    return 2;
                }
            }
            lua.lua_pop(L, 1);

            lua.lua_createtable(L, 0, 9);
            const h = lua.lua_gettop(L);
            setHandleScopeFields(L, h, (req.flags & SC_FLAG_PERSIST_UID) != 0);
            lua.lua_pushinteger(L, @intCast(rid));
            lua.lua_setfield(L, h, "ruleId");
            lua.lua_pushinteger(L, @intCast(parsed.nr));
            lua.lua_setfield(L, h, "nr");
            if (findSyscallByNr(parsed.nr)) |def| {
                lua.lua_pushlstring(L, def.name.ptr, def.name.len);
                lua.lua_setfield(L, h, "name");
            }
            lua.lua_pushboolean(L, 0);
            lua.lua_setfield(L, h, "_unhooked");
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, h, "_enabled");
            lua.lua_pushcfunction(L, l_sc_rule_unhook);
            lua.lua_setfield(L, h, "unhook");
            lua.lua_pushcfunction(L, l_sc_rule_unhook);
            lua.lua_setfield(L, h, "remove");
            lua.lua_pushcfunction(L, l_rule_is_unhooked);
            lua.lua_setfield(L, h, "isUnhooked");
            lua.lua_pushcfunction(L, l_sc_rule_enable);
            lua.lua_setfield(L, h, "enable");
            lua.lua_pushcfunction(L, l_rule_is_enabled);
            lua.lua_setfield(L, h, "isEnabled");
            helpers.registerSessionResource(L, "kernel_hook", h, "hookSyscall");
            return 1;
        },
        .err => |msg| {
            lua.lua_pop(L, 1);
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.traceNet([callback], [opts]) -> TraceHandle | (nil, err)
fn l_trace_net(L: ?*lua.lua_State) callconv(.c) c_int {
    const cb_idx: c_int = if (lua.lua_isfunction(L, 1)) 1 else 0;
    const opts_idx: c_int = if (lua.lua_istable(L, 1)) 1 else if (lua.lua_istable(L, 2)) 2 else 0;
    if (opts_idx != 0) {
        lua.lua_getfield(L, opts_idx, "match");
        const has_string_match = !lua.lua_isnil(L, -1);
        lua.lua_pop(L, 1);
        lua.lua_getfield(L, opts_idx, "strArg");
        const has_string_arg = !lua.lua_isnil(L, -1);
        lua.lua_pop(L, 1);
        if (has_string_match or has_string_arg) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "traceNet supports numeric matchArg/matchVal filters only; use traceSyscall for string-argument filters");
            return 2;
        }
    }

    var cb_ref: c_int = lua.LUA_NOREF;
    var opts_ref: c_int = lua.LUA_NOREF;
    if (cb_idx != 0) {
        lua.lua_pushvalue(L, cb_idx);
        cb_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    }
    if (opts_idx != 0) {
        lua.lua_pushvalue(L, opts_idx);
        opts_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    }
    lua.lua_settop(L, 0);
    lua.lua_createtable(L, 4, 0);
    const nrs = lua.lua_gettop(L);
    const net_nrs = [_]u32{ 198, 203, 206, 207 };
    for (net_nrs, 0..) |nr, i| {
        lua.lua_pushinteger(L, @intCast(nr));
        lua.lua_rawseti(L, nrs, @intCast(i + 1));
    }
    if (cb_ref != lua.LUA_NOREF) lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, cb_ref);
    if (opts_ref != lua.LUA_NOREF) lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, opts_ref);
    const result_count = l_trace_syscall(L);
    if (cb_ref != lua.LUA_NOREF) lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
    if (opts_ref != lua.LUA_NOREF) lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, opts_ref);
    return result_count;
}

/// Kernel.redirectConnect(fd, sockaddrPtr, sockaddrLen) -> HookHandle | (nil, err)
fn l_redirect_connect(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) != lua.LUA_TNUMBER or lua.lua_type(L, 3) != lua.LUA_TNUMBER) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "redirectConnect expects (fd, sockaddrPtr, sockaddrLen)");
        return 2;
    }
    const fd = lua.lua_tointeger(L, 1);
    const len = lua.lua_tointeger(L, 3);
    const addr = helpers.checkAddr(L, 2) orelse 0;
    if (fd < 0 or fd > std.math.maxInt(u32) or addr == 0 or len < 2 or len > 128) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "redirectConnect received invalid fd, sockaddr pointer, or length");
        return 2;
    }

    lua.lua_settop(L, 0);
    lua.lua_pushinteger(L, 203); // ARM64 __NR_connect
    lua.lua_createtable(L, 0, 2);
    const opts = lua.lua_gettop(L);
    lua.lua_pushinteger(L, 0);
    lua.lua_setfield(L, opts, "matchArg");
    lua.lua_pushinteger(L, fd);
    lua.lua_setfield(L, opts, "matchVal");
    lua.lua_createtable(L, 0, 2);
    const sets = lua.lua_gettop(L);
    lua.lua_pushinteger(L, @intCast(addr));
    lua.lua_rawseti(L, sets, 1);
    lua.lua_pushinteger(L, len);
    lua.lua_rawseti(L, sets, 2);
    lua.lua_setfield(L, opts, "setArgs");
    return l_hook_syscall(L);
}

/// Kernel.pollEvents([maxCount]) -> Event[] | (nil, err)
fn l_poll_events(L: ?*lua.lua_State) callconv(.c) c_int {
    const req_max: usize = blk: {
        if (lua.lua_isnoneornil(L, 1))
            break :blk MAX_POLL_BATCH;
        if (lua.lua_type(L, 1) != lua.LUA_TNUMBER) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "maxCount must be an integer between 1 and 64");
            return 2;
        }
        const num = lua.lua_tonumber(L, 1);
        if (!std.math.isFinite(num) or @trunc(num) != num or
            num < 1.0 or num > @as(f64, @floatFromInt(MAX_POLL_BATCH)))
        {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "maxCount must be an integer between 1 and 64");
            return 2;
        }
        break :blk @intFromFloat(num);
    };

    const batch = std.heap.c_allocator.alloc(KernelEvent, req_max) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "out of memory allocating event batch");
        return 2;
    };
    defer std.heap.c_allocator.free(batch);
    switch (callBridgePrctlRaw(CMD_POLL_EVENTS, req_max, @intFromPtr(batch.ptr))) {
        .ok => |cnt_raw| {
            const cnt = @min(cnt_raw, req_max);
            lua.lua_createtable(L, @intCast(cnt), 0);
            const arr = lua.lua_gettop(L);
            for (batch[0..cnt], 0..) |*ev, i| {
                pushEventTable(L, ev);
                lua.lua_rawseti(L, arr, @intCast(i + 1));
            }
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.ringStats() -> { dropped, pending, capacity } | (nil, err)
fn l_ring_stats(L: ?*lua.lua_State) callconv(.c) c_int {
    var stats: RingStats = .{};
    switch (callBridgePrctlRaw(CMD_RING_STATS, 0, @intFromPtr(&stats))) {
        .ok => {
            lua.lua_createtable(L, 0, 3);
            const t = lua.lua_gettop(L);
            lua.lua_pushinteger(L, @intCast(stats.dropped));
            lua.lua_setfield(L, t, "dropped");
            lua.lua_pushinteger(L, @intCast(stats.pending));
            lua.lua_setfield(L, t, "pending");
            lua.lua_pushinteger(L, @intCast(stats.capacity));
            lua.lua_setfield(L, t, "capacity");
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_hw_watch_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (!lua.lua_istable(L, 1)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    lua.lua_getfield(L, 1, "_unhooked");
    const already = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (already) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    lua.lua_getfield(L, 1, "ruleId");
    const rid: usize = if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) @intCast(lua.lua_tointeger(L, -1)) else 0;
    lua.lua_pop(L, 1);
    if (rid == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    unregisterCallbackRef(L, @intCast(rid));
    switch (callBridgePrctlRaw(CMD_HWBP_DEL, rid, 0)) {
        .ok => {
            markHandleUnhooked(L);
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => {
            lua.lua_pushboolean(L, 0);
            return 1;
        },
    }
}

fn l_hw_watch_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const want = switch (beginHandleEnable(L)) {
        .done => |n| return n,
        .toggle => |w| w,
    };
    lua.lua_getfield(L, 1, "ruleId");
    const rid: usize = if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) @intCast(lua.lua_tointeger(L, -1)) else 0;
    lua.lua_pop(L, 1);
    if (rid == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const en_arg: usize = if (want) 1 else 0;
    switch (callBridgePrctlRaw(CMD_RULE_SET_ENABLED, rid, en_arg)) {
        .ok => {
            lua.lua_pushboolean(L, if (want) 1 else 0);
            lua.lua_setfield(L, 1, "_enabled");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn parseHwRegName(name: []const u8) ?i32 {
    if (std.ascii.eqlIgnoreCase(name, "fp")) return 29;
    if (std.ascii.eqlIgnoreCase(name, "lr")) return 30;
    if (std.ascii.eqlIgnoreCase(name, "sp")) return HW_REG_SP;
    if (std.ascii.eqlIgnoreCase(name, "pc")) return HW_REG_PC;
    if (name.len >= 2 and (name[0] == 'x' or name[0] == 'X')) {
        const idx = std.fmt.parseInt(i32, name[1..], 10) catch return null;
        if (idx >= 0 and idx <= 30) return idx;
    }
    return null;
}

fn parseHwRegVal(L: ?*lua.lua_State, val_idx: c_int, ridx: i32) ?HwbpRegOp {
    const t = lua.lua_type(L, val_idx);
    if (t == lua.LUA_TNUMBER) {
        const n = lua.lua_tonumber(L, val_idx);
        const v: u64 = if (n < 0)
            @bitCast(@as(i64, @intFromFloat(n)))
        else
            @intFromFloat(n);
        return .{ .reg_idx = ridx, .val = v };
    }
    if (t == lua.LUA_TSTRING and ridx == HW_REG_PC) {
        var slen: usize = 0;
        const sptr = lua.lua_tolstring(L, val_idx, &slen);
        const sslice = if (sptr != null and slen > 0) sptr[0..slen] else "";
        if (std.ascii.eqlIgnoreCase(sslice, "lr") or std.ascii.eqlIgnoreCase(sslice, "x30")) {
            return .{ .reg_idx = HW_REG_PC_TO_LR, .val = 0 };
        }
    }
    if (helpers.checkAddr(L, val_idx)) |a| {
        return .{ .reg_idx = ridx, .val = @intCast(a) };
    }
    return null;
}

fn kernelMemReadInto(pid: i32, addr: u64, buf: []u8) PrctlResult {
    const req = MemReq{
        .pid = pid,
        .flags = MEM_FLAG_FORCE,
        .addr = addr,
        .buf = @intFromPtr(buf.ptr),
        .len = @intCast(buf.len),
    };
    return callBridgePrctlRaw(CMD_MEM_READ, @intFromPtr(&req), 0);
}

fn kernelMemWriteFrom(pid: i32, addr: u64, data: []const u8, force_cow: bool) PrctlResult {
    const req = MemReq{
        .pid = pid,
        .flags = if (force_cow) MEM_FLAG_FORCE else 0,
        .addr = addr,
        .buf = @intFromPtr(data.ptr),
        .len = @intCast(data.len),
    };
    return callBridgePrctlRaw(CMD_MEM_WRITE, @intFromPtr(&req), 0);
}

/// Kernel.readMem(addr, len, [opts]) -> bytes | (nil, err)
fn l_read_mem(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    if (addr < 0x1000) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    }
    if (lua.lua_type(L, 2) != lua.LUA_TNUMBER) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "len must be an integer between 1 and 262144");
        return 2;
    }
    const len_num = lua.lua_tonumber(L, 2);
    if (!std.math.isFinite(len_num) or @trunc(len_num) != len_num or
        len_num < 1.0 or len_num > @as(f64, @floatFromInt(MEM_MAX_LEN)))
    {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "len must be an integer between 1 and 262144");
        return 2;
    }
    const len: usize = @intFromFloat(len_num);

    const target_pid: i32 = switch (parseOptTablePid(L, 3)) {
        .omitted => resolveEffectivePid(null),
        .explicit => |p| resolveEffectivePid(p),
        .invalid => {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid pid");
            return 2;
        },
    };

    const buf = std.heap.c_allocator.alloc(u8, len) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "out of memory");
        return 2;
    };
    defer std.heap.c_allocator.free(buf);

    switch (kernelMemReadInto(target_pid, @intCast(addr), buf)) {
        .ok => |got| {
            const n = @min(got, len);
            lua.lua_pushlstring(L, buf.ptr, n);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.writeMem(addr, data, [opts]) -> writtenBytes | (nil, err)
fn l_write_mem(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    if (addr < 0x1000) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    }

    const bv = helpers.tryBytes(L, 2, std.heap.c_allocator) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "data must be a bytes string, Java byte[], or ByteBuffer");
        return 2;
    };
    defer bv.deinit(std.heap.c_allocator);

    if (bv.data.len == 0 or bv.data.len > MEM_MAX_LEN) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "data length must be between 1 and 262144");
        return 2;
    }

    const target_pid: i32 = switch (parseOptTablePid(L, 3)) {
        .omitted => resolveEffectivePid(null),
        .explicit => |p| resolveEffectivePid(p),
        .invalid => {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid pid");
            return 2;
        },
    };
    var force_cow: bool = true;
    if (lua.lua_istable(L, 3)) {
        lua.lua_getfield(L, 3, "force");
        if (!lua.lua_isnil(L, -1)) {
            force_cow = lua.lua_toboolean(L, -1) != 0;
        }
        lua.lua_pop(L, 1);
    }

    switch (kernelMemWriteFrom(target_pid, @intCast(addr), bv.data, force_cow)) {
        .ok => |written| {
            lua.lua_pushinteger(L, @intCast(written));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

const StealthPatchOpts = struct {
    pid: i32 = 0,
    force: bool = true,
    apply: bool = true,
};

fn parseStealthPatchOpts(L: ?*lua.lua_State, idx: c_int) ?StealthPatchOpts {
    var opts = StealthPatchOpts{ .pid = resolveEffectivePid(null) };
    if (!lua.lua_istable(L, idx)) return opts;

    switch (parseOptTablePid(L, idx)) {
        .omitted => {},
        .explicit => |p| opts.pid = p,
        .invalid => return null,
    }

    lua.lua_getfield(L, idx, "force");
    if (!lua.lua_isnil(L, -1)) {
        opts.force = lua.lua_toboolean(L, -1) != 0;
    }
    lua.lua_pop(L, 1);

    lua.lua_getfield(L, idx, "apply");
    if (!lua.lua_isnil(L, -1)) {
        opts.apply = lua.lua_toboolean(L, -1) != 0;
    }
    lua.lua_pop(L, 1);

    return opts;
}

fn readStealthPatchAddr(L: ?*lua.lua_State, tbl_idx: c_int) ?u64 {
    lua.lua_getfield(L, tbl_idx, "_addr_u64");
    defer lua.lua_pop(L, 1);
    if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, -1, &len);
        if (ptr != null and len == @sizeOf(u64)) {
            var val: u64 = 0;
            @memcpy(std.mem.asBytes(&val), ptr[0..@sizeOf(u64)]);
            return val;
        }
    }
    lua.lua_getfield(L, tbl_idx, "addr");
    defer lua.lua_pop(L, 1);
    if (helpers.checkAddr(L, -1)) |a| {
        return @intCast(a);
    }
    return null;
}

fn stealthPatchApplyState(L: ?*lua.lua_State, tbl_idx: c_int, apply_patch: bool) c_int {
    lua.lua_getfield(L, tbl_idx, "_unhooked");
    const unhooked = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (unhooked and apply_patch) {
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "patch already removed");
        return 2;
    }

    const addr = readStealthPatchAddr(L, tbl_idx) orelse {
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "invalid patch handle");
        return 2;
    };

    lua.lua_getfield(L, tbl_idx, "pid");
    const pid_raw = lua.lua_tointeger(L, -1);
    lua.lua_pop(L, 1);
    const pid: i32 = if (pid_raw >= 0 and pid_raw <= std.math.maxInt(i32)) @intCast(pid_raw) else 0;

    lua.lua_getfield(L, tbl_idx, "_force");
    const force_cow = if (lua.lua_isnil(L, -1)) true else (lua.lua_toboolean(L, -1) != 0);
    lua.lua_pop(L, 1);

    const field: [*:0]const u8 = if (apply_patch) "_patch" else "_orig";
    lua.lua_getfield(L, tbl_idx, field);
    var dlen: usize = 0;
    const dptr = lua.lua_tolstring(L, -1, &dlen);
    if (dptr == null or dlen == 0 or dlen > memory.patch.MAX_PATCH_SIZE) {
        lua.lua_pop(L, 1);
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "invalid patch bytes");
        return 2;
    }
    var buf: [memory.patch.MAX_PATCH_SIZE]u8 = undefined;
    @memcpy(buf[0..dlen], dptr[0..dlen]);
    lua.lua_pop(L, 1);

    switch (kernelMemWriteFrom(pid, addr, buf[0..dlen], force_cow)) {
        .ok => |written| {
            if (written < dlen) {
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, "short write in Kernel memory patch");
                return 2;
            }
            lua.lua_pushboolean(L, if (apply_patch) 1 else 0);
            lua.lua_setfield(L, tbl_idx, "_applied");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushboolean(L, 0);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn l_kpatch_modify(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    return stealthPatchApplyState(L, 1, true);
}

fn l_kpatch_restore(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    return stealthPatchApplyState(L, 1, false);
}

fn l_kpatch_is_applied(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const unhooked = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (unhooked) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    lua.lua_getfield(L, 1, "_applied");
    const applied = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    lua.lua_pushboolean(L, if (applied) 1 else 0);
    return 1;
}

fn l_kpatch_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    const want = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        lua.lua_toboolean(L, 2) != 0
    else
        true;
    return stealthPatchApplyState(L, 1, want);
}

fn l_kpatch_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const already = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (already) {
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    lua.lua_getfield(L, 1, "_applied");
    const applied = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    if (applied) {
        const rc = stealthPatchApplyState(L, 1, false);
        if (rc >= 1 and lua.lua_toboolean(L, -rc) == 0) {
            return rc;
        }
        if (rc > 0) lua.lua_pop(L, rc);
    }
    lua.lua_pushboolean(L, 1);
    lua.lua_setfield(L, 1, "_unhooked");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, 1, "_applied");
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn createStealthPatch(
    L: ?*lua.lua_State,
    addr: u64,
    patch_bytes: []const u8,
    opts: StealthPatchOpts,
) c_int {
    if (addr < 0x1000) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    }
    if (patch_bytes.len == 0 or patch_bytes.len > memory.patch.MAX_PATCH_SIZE) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "patch length must be between 1 and 64");
        return 2;
    }

    var orig_buf: [memory.patch.MAX_PATCH_SIZE]u8 = undefined;
    switch (kernelMemReadInto(opts.pid, addr, orig_buf[0..patch_bytes.len])) {
        .ok => |got| {
            if (got < patch_bytes.len) {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "short read while backing up original bytes");
                return 2;
            }
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }

    if (opts.apply) {
        switch (kernelMemWriteFrom(opts.pid, addr, patch_bytes, opts.force)) {
            .ok => |written| {
                if (written < patch_bytes.len) {
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "short write while applying Kernel memory patch");
                    return 2;
                }
            },
            .err => |msg| {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }

    lua.lua_createtable(L, 0, 16);
    const h = lua.lua_gettop(L);
    _ = helpers.pushPtr(L, @truncate(addr));
    lua.lua_setfield(L, h, "addr");
    const addr_le: u64 = addr;
    lua.lua_pushlstring(L, std.mem.asBytes(&addr_le).ptr, @sizeOf(u64));
    lua.lua_setfield(L, h, "_addr_u64");
    lua.lua_pushinteger(L, @intCast(patch_bytes.len));
    lua.lua_setfield(L, h, "size");
    lua.lua_pushinteger(L, @intCast(opts.pid));
    lua.lua_setfield(L, h, "pid");
    lua.lua_pushboolean(L, if (opts.force) 1 else 0);
    lua.lua_setfield(L, h, "_force");
    lua.lua_pushlstring(L, &orig_buf, patch_bytes.len);
    lua.lua_setfield(L, h, "_orig");
    lua.lua_pushlstring(L, patch_bytes.ptr, patch_bytes.len);
    lua.lua_setfield(L, h, "_patch");
    lua.lua_pushboolean(L, if (opts.apply) 1 else 0);
    lua.lua_setfield(L, h, "_applied");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");

    lua.lua_pushcfunction(L, l_kpatch_modify);
    lua.lua_setfield(L, h, "modify");
    lua.lua_pushcfunction(L, l_kpatch_restore);
    lua.lua_setfield(L, h, "restore");
    lua.lua_pushcfunction(L, l_kpatch_is_applied);
    lua.lua_setfield(L, h, "isApplied");
    lua.lua_pushcfunction(L, l_kpatch_enable);
    lua.lua_setfield(L, h, "enable");
    lua.lua_pushcfunction(L, l_kpatch_is_applied);
    lua.lua_setfield(L, h, "isEnabled");
    lua.lua_pushcfunction(L, l_kpatch_unhook);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, l_kpatch_unhook);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");

    var label_buf: [32]u8 = undefined;
    const label = std.fmt.bufPrint(&label_buf, "0x{x}", .{addr}) catch "kernel_patch";
    helpers.registerSessionResource(L, "memory_patch", h, label);
    return 1;
}

/// Kernel.patchBytes(addr, bytes, [opts]) -> patchHandle | (nil, err)
fn l_kpatch_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    const bv = helpers.tryBytes(L, 2, std.heap.c_allocator) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "bytes must be a string, Java byte[], or ByteBuffer");
        return 2;
    };
    defer bv.deinit(std.heap.c_allocator);
    const opts = parseStealthPatchOpts(L, 3) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid pid in opts");
        return 2;
    };
    return createStealthPatch(L, @intCast(addr), bv.data, opts);
}

/// Kernel.patchHex(addr, hexStr, [opts]) -> patchHandle | (nil, err)
fn l_kpatch_hex(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    var hlen: usize = 0;
    const hptr = lua.luaL_checklstring(L, 2, &hlen);
    const hex_slice = if (hptr != null and hlen > 0) hptr[0..hlen] else "";
    var hex_buf: [memory.patch.MAX_PATCH_SIZE]u8 = undefined;
    const plen = memory.patch.parseHex(hex_slice, &hex_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid hex string (must be 1..64 bytes)");
        return 2;
    };
    const opts = parseStealthPatchOpts(L, 3) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid pid in opts");
        return 2;
    };
    return createStealthPatch(L, @intCast(addr), hex_buf[0..plen], opts);
}

/// Kernel.nop(addr, [count=1], [opts]) -> patchHandle | (nil, err)
fn l_kpatch_nop(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    var count: usize = 1;
    var opts_idx: c_int = 3;
    if (lua.lua_istable(L, 2)) {
        opts_idx = 2;
    } else if (!lua.lua_isnoneornil(L, 2)) {
        if (lua.lua_type(L, 2) != lua.LUA_TNUMBER) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "nop count must be an integer between 1 and 16");
            return 2;
        }
        const n = lua.lua_tointeger(L, 2);
        if (n < 1 or n > @as(lua.lua_Integer, @intCast(memory.patch.MAX_PATCH_SIZE / 4))) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "nop count must be between 1 and 16");
            return 2;
        }
        count = @intCast(n);
    }
    const opts = parseStealthPatchOpts(L, opts_idx) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid pid in opts");
        return 2;
    };
    var buf: [memory.patch.MAX_PATCH_SIZE]u8 = undefined;
    const nop_insn = [4]u8{ 0x1f, 0x20, 0x03, 0xd5 };
    for (0..count) |i| {
        @memcpy(buf[i * 4 ..][0..4], &nop_insn);
    }
    return createStealthPatch(L, @intCast(addr), buf[0 .. count * 4], opts);
}

fn stealthPatchRetInt(L: ?*lua.lua_State, addr: u64, val: u32, opts: StealthPatchOpts) c_int {
    var buf: [12]u8 = undefined;
    const lo16: u32 = val & 0xffff;
    const hi16: u32 = (val >> 16) & 0xffff;
    const movz_insn: u32 = 0x52800000 | (lo16 << 5);
    std.mem.writeInt(u32, buf[0..4], movz_insn, .little);
    var total_len: usize = 4;
    if (hi16 != 0) {
        const movk_insn: u32 = 0x72a00000 | (hi16 << 5);
        std.mem.writeInt(u32, buf[4..8], movk_insn, .little);
        total_len = 8;
    }
    const ret_insn: u32 = 0xd65f03c0;
    std.mem.writeInt(u32, buf[total_len..][0..4], ret_insn, .little);
    total_len += 4;
    return createStealthPatch(L, addr, buf[0..total_len], opts);
}

/// Kernel.retBool(addr, [val=true], [opts]) -> patchHandle | (nil, err)
fn l_kpatch_ret_bool(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    var b = true;
    var opts_idx: c_int = 3;
    if (lua.lua_istable(L, 2)) {
        opts_idx = 2;
    } else if (!lua.lua_isnoneornil(L, 2)) {
        b = lua.lua_toboolean(L, 2) != 0;
    }
    const opts = parseStealthPatchOpts(L, opts_idx) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid pid in opts");
        return 2;
    };
    return stealthPatchRetInt(L, @intCast(addr), if (b) 1 else 0, opts);
}

/// Kernel.retInt(addr, val, [opts]) -> patchHandle | (nil, err)
fn l_kpatch_ret_int(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid memory address");
        return 2;
    };
    const v = lua.luaL_checkinteger(L, 2);
    const uval: u32 = @bitCast(@as(i32, @truncate(v)));
    const opts = parseStealthPatchOpts(L, 3) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid pid in opts");
        return 2;
    };
    return stealthPatchRetInt(L, @intCast(addr), uval, opts);
}

const ScanRange = struct {
    start: u64,
    end: u64,
};

fn readProcMapsFileForPid(allocator: std.mem.Allocator, pid: i32) ![]u8 {
    var path_buf: [64]u8 = @splat(0);
    const path = if (pid <= 0)
        try std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "/proc/self/maps", .{})
    else
        try std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "/proc/{d}/maps", .{pid});
    path_buf[path.len] = 0;

    const fd = bionic.open(@ptrCast(path_buf[0..path.len :0].ptr), bionic.O_RDONLY, @as(c_int, 0));
    if (fd >= 0) {
        defer _ = bionic.close(fd);
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);

        var tmp: [8192]u8 = undefined;
        while (out.items.len < 32 * 1024 * 1024) {
            const n_raw = bionic.read(fd, &tmp, tmp.len);
            if (n_raw < 0) break;
            if (n_raw == 0) return try out.toOwnedSlice(allocator);
            const n: usize = @intCast(n_raw);
            try out.appendSlice(allocator, tmp[0..n]);
        }
        if (pid <= 0) return error.ReadFailed;
    }

    if (pid > 0) {
        if (bridgeReadProcMaps(allocator, pid)) |bridged| {
            return bridged;
        }
    }
    return error.FileNotFound;
}

fn isFatalKernelReadErr(msg_ptr: [*:0]const u8) bool {
    const s = std.mem.sliceTo(msg_ptr, 0);
    return std.mem.startsWith(u8, s, "Kernel ") or
        std.mem.eql(u8, s, "ACCES") or
        std.mem.eql(u8, s, "PERM") or
        std.mem.eql(u8, s, "OPNOTSUPP") or
        std.mem.eql(u8, s, "NOSYS") or
        std.mem.eql(u8, s, "SRCH") or
        std.mem.eql(u8, s, "INVAL") or
        std.mem.eql(u8, s, "NODEV");
}

fn permsMatchFilter(perms: [4]u8, filter: []const u8) bool {
    for (filter) |ch| {
        if (std.mem.indexOfScalar(u8, &perms, ch) == null) return false;
    }
    return true;
}

/// Kernel.scanMem(pattern, [opts]) or Kernel.scanMem(moduleName, pattern, [opts]) -> addrs[] | (nil, err)
fn l_scan_mem(L: ?*lua.lua_State) callconv(.c) c_int {
    var mod_filter: ?[]const u8 = null;
    var pat_slice: []const u8 = "";
    var opts_idx: c_int = 2;

    if (lua.lua_type(L, 1) == lua.LUA_TSTRING and lua.lua_type(L, 2) == lua.LUA_TSTRING) {
        var mlen: usize = 0;
        const mptr = lua.lua_tolstring(L, 1, &mlen);
        if (mptr != null and mlen > 0) mod_filter = mptr[0..mlen];
        var plen: usize = 0;
        const pptr = lua.lua_tolstring(L, 2, &plen);
        pat_slice = if (pptr != null and plen > 0) pptr[0..plen] else "";
        opts_idx = 3;
    } else {
        var plen: usize = 0;
        const pptr = lua.luaL_checklstring(L, 1, &plen);
        pat_slice = if (pptr != null and plen > 0) pptr[0..plen] else "";
        opts_idx = 2;
    }

    const pat = memory.scanner.parseIdaPattern(pat_slice) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid IDA pattern (1..128 bytes)");
        return 2;
    };

    const target_pid: i32 = switch (parseOptTablePid(L, opts_idx)) {
        .omitted => resolveEffectivePid(null),
        .explicit => |p| resolveEffectivePid(p),
        .invalid => {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid pid");
            return 2;
        },
    };
    var limit: usize = 64;
    var start_opt: ?u64 = null;
    var end_opt: ?u64 = null;
    var size_opt: ?u64 = null;
    var perms_buf: [8]u8 = undefined;
    var perms_filter: ?[]const u8 = null;

    if (lua.lua_istable(L, opts_idx)) {
        lua.lua_getfield(L, opts_idx, "limit");
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const lv = lua.lua_tointeger(L, -1);
            if (lv <= 0) {
                limit = 1;
            } else if (lv > KERNEL_SCAN_MAX_LIMIT) {
                limit = KERNEL_SCAN_MAX_LIMIT;
            } else {
                limit = @intCast(lv);
            }
        }
        lua.lua_pop(L, 1);

        if (mod_filter == null) {
            lua.lua_getfield(L, opts_idx, "module");
            if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
                var mlen: usize = 0;
                const mptr = lua.lua_tolstring(L, -1, &mlen);
                if (mptr != null and mlen > 0) mod_filter = mptr[0..mlen];
            }
            lua.lua_pop(L, 1);
        }

        lua.lua_getfield(L, opts_idx, "start");
        if (!lua.lua_isnil(L, -1)) {
            start_opt = if (helpers.checkAddr(L, -1)) |a| @as(u64, a) else null;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, opts_idx, "endAddr");
        if (lua.lua_isnil(L, -1)) {
            lua.lua_pop(L, 1);
            lua.lua_getfield(L, opts_idx, "end");
        }
        if (!lua.lua_isnil(L, -1)) {
            end_opt = if (helpers.checkAddr(L, -1)) |a| @as(u64, a) else null;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, opts_idx, "size");
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const sv = lua.lua_tonumber(L, -1);
            if (std.math.isFinite(sv) and sv > 0) {
                size_opt = @intFromFloat(sv);
            }
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, opts_idx, "perms");
        if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
            var flen: usize = 0;
            const fptr = lua.lua_tolstring(L, -1, &flen);
            if (fptr != null and flen > 0 and flen <= perms_buf.len) {
                @memcpy(perms_buf[0..flen], fptr[0..flen]);
                perms_filter = perms_buf[0..flen];
            }
        }
        lua.lua_pop(L, 1);
    }

    const alloc = std.heap.c_allocator;
    var ranges: std.ArrayList(ScanRange) = .empty;
    defer ranges.deinit(alloc);

    if (start_opt) |s_addr| {
        const e_addr = if (end_opt) |ev|
            ev
        else if (size_opt) |sz|
            s_addr +| sz
        else {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "scanMem with opts.start requires opts.endAddr/opts.end or opts.size");
            return 2;
        };
        if (s_addr < 0x1000 or e_addr <= s_addr) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid scan range");
            return 2;
        }
        ranges.append(alloc, .{ .start = s_addr, .end = e_addr }) catch {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "out of memory");
            return 2;
        };
    } else {
        const maps_text = readProcMapsFileForPid(alloc, target_pid) catch {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "failed to read /proc maps for scanMem");
            return 2;
        };
        defer alloc.free(maps_text);

        var line_it = std.mem.splitScalar(u8, maps_text, '\n');
        while (line_it.next()) |line| {
            const m = memory.maps.parseLine(line) orelse continue;
            if (m.start < 0x1000 or m.end <= m.start) continue;
            if (perms_filter) |pf| {
                if (!permsMatchFilter(m.perms, pf)) continue;
            }
            if (mod_filter) |mf| {
                if (std.mem.indexOf(u8, m.pathname(), mf) == null) continue;
            }
            ranges.append(alloc, .{ .start = @intCast(m.start), .end = @intCast(m.end) }) catch {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "out of memory");
                return 2;
            };
        }
    }

    const chunk_cap: usize = 65536;
    const chunk_buf = alloc.alloc(u8, chunk_cap) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "out of memory");
        return 2;
    };
    defer alloc.free(chunk_buf);

    var hits: std.ArrayList(u64) = .empty;
    defer hits.deinit(alloc);

    const overlap: usize = pat.len - 1;
    var fatal_err: ?[*:0]const u8 = null;

    outer: for (ranges.items) |rng| {
        if (rng.end - rng.start < pat.len) continue;
        var cursor: u64 = rng.start;
        while (cursor < rng.end and hits.items.len < limit) {
            const avail_u64 = rng.end - cursor;
            if (avail_u64 < pat.len) break;
            const req_len: usize = @min(chunk_cap, @as(usize, @truncate(avail_u64)));
            switch (kernelMemReadInto(target_pid, cursor, chunk_buf[0..req_len])) {
                .ok => |got_raw| {
                    const got = @min(got_raw, req_len);
                    if (got >= pat.len) {
                        var off: usize = 0;
                        while (off + pat.len <= got and hits.items.len < limit) {
                            const rel = memory.scanner.scanSliceWithPattern(chunk_buf[off..got], pat) orelse break;
                            const hit_addr = cursor + @as(u64, off + rel);
                            if (hits.items.len == 0 or hits.items[hits.items.len - 1] < hit_addr) {
                                hits.append(alloc, hit_addr) catch {
                                    fatal_err = "out of memory";
                                    break :outer;
                                };
                            }
                            off += rel + 1;
                        }
                    }
                    if (got < pat.len) {
                        const skip: u64 = @min(avail_u64, 4096);
                        cursor += if (skip > 0) skip else 1;
                    } else if (cursor + @as(u64, got) >= rng.end) {
                        break;
                    } else {
                        cursor += @as(u64, got - overlap);
                    }
                },
                .err => |msg| {
                    if (isFatalKernelReadErr(msg)) {
                        fatal_err = msg;
                        break :outer;
                    }
                    const skip: u64 = @min(avail_u64, 4096);
                    cursor += if (skip > 0) skip else 1;
                },
            }
        }
    }

    if (fatal_err) |msg| {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, msg);
        return 2;
    }

    lua.lua_createtable(L, @intCast(hits.items.len), 0);
    const res_tbl = lua.lua_gettop(L);
    for (hits.items, 0..) |hit, i| {
        _ = helpers.pushPtr(L, @truncate(hit));
        lua.lua_rawseti(L, res_tbl, @intCast(i + 1));
    }
    return 1;
}

/// Kernel.diag() -> table | (nil, err)
fn l_diag(L: ?*lua.lua_State) callconv(.c) c_int {
    var info: DiagInfo = .{};
    switch (callBridgePrctlRaw(CMD_DIAG, 0, @intFromPtr(&info))) {
        .ok => {},
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }

    lua.lua_createtable(L, 0, 15);
    const tbl = lua.lua_gettop(L);

    const ver = std.mem.sliceTo(&info.version, 0);
    lua.lua_pushlstring(L, ver.ptr, ver.len);
    lua.lua_setfield(L, tbl, "version");
    lua.lua_pushinteger(L, @intCast(info.kpver));
    lua.lua_setfield(L, tbl, "kpver");
    lua.lua_pushinteger(L, @intCast(info.flags));
    lua.lua_setfield(L, tbl, "flags");
    lua.lua_pushinteger(L, @intCast(info.hwbp_mode));
    lua.lua_setfield(L, tbl, "hwbpMode");
    lua.lua_pushinteger(L, @intCast(info.brp_slots));
    lua.lua_setfield(L, tbl, "brpSlots");
    lua.lua_pushinteger(L, @intCast(info.wrp_slots));
    lua.lua_setfield(L, tbl, "wrpSlots");
    lua.lua_pushinteger(L, @intCast(info.ring_cap));
    lua.lua_setfield(L, tbl, "ringCap");
    lua.lua_pushnumber(L, @floatFromInt(info.mdscr_el1));
    lua.lua_setfield(L, tbl, "mdscrEl1");
    lua.lua_pushnumber(L, @floatFromInt(info.total_hits));
    lua.lua_setfield(L, tbl, "totalHits");
    lua.lua_pushinteger(L, @intCast(info.sessions));
    lua.lua_setfield(L, tbl, "sessions");
    lua.lua_pushinteger(L, @intCast(info.active_rules));
    lua.lua_setfield(L, tbl, "activeRules");
    lua.lua_pushinteger(L, @intCast(info.log_count));
    lua.lua_setfield(L, tbl, "logCount");
    lua.lua_pushinteger(L, @intCast(info.log_seq));
    lua.lua_setfield(L, tbl, "logSeq");

    lua.lua_createtable(L, 0, 11);
    const htbl = lua.lua_gettop(L);
    const hook_flags = [_]struct { name: [*:0]const u8, bit: u32 }{
        .{ .name = "exitHook", .bit = DIAG_FLAG_EXIT_HOOK },
        .{ .name = "exitWatch", .bit = DIAG_FLAG_EXIT_WATCH },
        .{ .name = "bufOps", .bit = DIAG_FLAG_BUF_OPS },
        .{ .name = "memOps", .bit = DIAG_FLAG_MEM_OPS },
        .{ .name = "hwbpOps", .bit = DIAG_FLAG_HWBP_OPS },
        .{ .name = "openat2", .bit = DIAG_FLAG_OPENAT2 },
        .{ .name = "faccessat2", .bit = DIAG_FLAG_FACCESSAT2 },
        .{ .name = "statx", .bit = DIAG_FLAG_STATX },
        .{ .name = "inotify", .bit = DIAG_FLAG_INOTIFY },
        .{ .name = "uname", .bit = DIAG_FLAG_UNAME },
        .{ .name = "proxyOps", .bit = DIAG_FLAG_PROXY_OPS },
    };
    for (hook_flags) |hf| {
        lua.lua_pushboolean(L, if ((info.flags & hf.bit) != 0) 1 else 0);
        lua.lua_setfield(L, htbl, hf.name);
    }
    lua.lua_setfield(L, tbl, "hooks");

    const logs_slice = std.mem.sliceTo(&info.logs, 0);
    lua.lua_createtable(L, @intCast(info.log_count), 0);
    const ltbl = lua.lua_gettop(L);
    var li: c_int = 1;
    var it = std.mem.splitScalar(u8, logs_slice, '\n');
    while (it.next()) |line| {
        if (line.len == 0) continue;
        lua.lua_pushlstring(L, line.ptr, line.len);
        lua.lua_rawseti(L, ltbl, li);
        li += 1;
    }
    lua.lua_setfield(L, tbl, "logs");

    return 1;
}

fn parseHwModeStr(s: []const u8) ?u32 {
    if (std.mem.eql(u8, s, "r") or std.mem.eql(u8, s, "R")) return HW_TYPE_R;
    if (std.mem.eql(u8, s, "w") or std.mem.eql(u8, s, "W")) return HW_TYPE_W;
    if (std.mem.eql(u8, s, "rw") or std.mem.eql(u8, s, "RW")) return HW_TYPE_RW;
    if (std.mem.eql(u8, s, "x") or std.mem.eql(u8, s, "X")) return HW_TYPE_X;
    return null;
}

fn attachTidForRule(rule_id: u32, tid: i32, skipped_out: *usize) ?[*:0]const u8 {
    var attach: HwbpAttachTidReq = .{ .rule_id = rule_id, .tid = tid };
    switch (callBridgePrctlRaw(CMD_HWBP_ATTACH_TID, @intFromPtr(&attach), 0)) {
        .ok => {},
        .err => |msg| {
            if (std.mem.eql(u8, std.mem.span(msg), "OPNOTSUPP")) {
                skipped_out.* += 1;
            } else {
                return msg;
            }
        },
    }
    return null;
}

fn attachExistingThreadGroupForPid(rule_id: u32, target_pid: i32, skipped_out: *usize, enumerated_out: *usize) ?[*:0]const u8 {
    if (target_pid > 0) {
        const alloc = std.heap.c_allocator;
        if (bridgeListTids(alloc, target_pid)) |tids| {
            defer alloc.free(tids);
            if (tids.len == 0) return "allThreads found no thread IDs for target pid";
            for (tids) |tid| {
                if (tid <= 0) continue;
                if (attachTidForRule(rule_id, tid, skipped_out)) |err_msg| return err_msg;
            }
            enumerated_out.* = tids.len;
            return null;
        }
    }
    var path_buf: [64]u8 = @splat(0);
    const path_slice = std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "/proc/{d}/task", .{target_pid}) catch return "invalid target pid";
    path_buf[path_slice.len] = 0;
    const path: [*:0]const u8 = @ptrCast(path_buf[0..path_slice.len :0].ptr);
    const dir = bionic.opendir(path) orelse return "allThreads could not enumerate target task threads";
    defer _ = bionic.closedir(dir);

    const errno_ptr = bionic.__errno();
    var enumerated: usize = 0;
    while (true) {
        errno_ptr.* = 0;
        const ent = bionic.readdir(dir) orelse {
            if (errno_ptr.* != 0) return "allThreads failed while reading target task threads";
            break;
        };
        const name = std.mem.sliceTo(&ent.d_name, 0);
        if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        const tid = std.fmt.parseInt(i32, name, 10) catch continue;
        enumerated += 1;
        if (attachTidForRule(rule_id, tid, skipped_out)) |err_msg| return err_msg;
    }
    if (enumerated == 0) return "allThreads found no thread IDs in target task directory";
    enumerated_out.* = enumerated;
    return null;
}

fn attachExistingThreadGroup(L: ?*lua.lua_State, rule_id: u32, skipped_out: *usize, enumerated_out: *usize) ?[*:0]const u8 {
    _ = L;
    const def_pid = resolveEffectivePid(null);
    if (def_pid > 0) {
        return attachExistingThreadGroupForPid(rule_id, def_pid, skipped_out, enumerated_out);
    }

    // Use Bionic's directory stream API instead of calling getdents64 directly.
    // Some Android 4.19 processes can open /proc/self/task but the raw syscall
    // path does not enumerate reliably under their runtime syscall environment.
    const path: [*:0]const u8 = "/proc/self/task";
    const dir = bionic.opendir(path) orelse return "allThreads could not enumerate /proc/self/task";
    defer _ = bionic.closedir(dir);

    const errno_ptr = bionic.__errno();
    var enumerated: usize = 0;
    while (true) {
        errno_ptr.* = 0;
        const ent = bionic.readdir(dir) orelse {
            if (errno_ptr.* != 0) return "allThreads failed while reading /proc/self/task";
            break;
        };
        const name = std.mem.sliceTo(&ent.d_name, 0);
        if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        const tid = std.fmt.parseInt(i32, name, 10) catch continue;
        enumerated += 1;
        if (attachTidForRule(rule_id, tid, skipped_out)) |err_msg| return err_msg;
    }
    if (enumerated == 0) return "allThreads found no thread IDs in /proc/self/task";
    enumerated_out.* = enumerated;
    return null;
}

fn l_exit_watch_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var removed = false;
    lua.lua_getfield(L, 1, "ruleId");
    const rid_i = lua.lua_tointeger(L, -1);
    lua.lua_pop(L, 1);
    if (rid_i > 0) {
        const rid: u32 = @intCast(rid_i);
        unregisterCallbackRef(L, rid);
        switch (callBridgePrctlRaw(CMD_EXIT_WATCH_DEL, rid, 0)) {
            .ok => |cnt| removed = cnt > 0,
            .err => |msg| {
                lua.lua_pushboolean(L, 0);
                lua.lua_pushstring(L, msg);
                return 2;
            },
        }
    }
    markHandleUnhooked(L);
    lua.lua_pushboolean(L, if (removed) 1 else 0);
    return 1;
}

/// Kernel.watchExit([opts], [callback]) -> HookHandle | (nil, err)
/// opts = { threads?: boolean, persistUid?: boolean (default true) }
fn l_watch_exit(L: ?*lua.lua_State) callconv(.c) c_int {
    var opts_idx: c_int = 0;
    var cb_idx: c_int = 0;
    const argc = lua.lua_gettop(L);
    var i: c_int = 1;
    while (i <= @min(argc, 2)) : (i += 1) {
        if (lua.lua_isfunction(L, i) and cb_idx == 0) {
            cb_idx = i;
        } else if (lua.lua_istable(L, i) and opts_idx == 0) {
            opts_idx = i;
        } else if (!lua.lua_isnil(L, i)) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "watchExit expects optional opts table and/or callback function");
            return 2;
        }
    }

    var req: ExitWatchReq = .{ .flags = EXIT_FLAG_PERSIST_UID };
    if (opts_idx != 0) {
        lua.lua_getfield(L, opts_idx, "threads");
        if (!lua.lua_isnil(L, -1) and lua.lua_toboolean(L, -1) != 0) {
            req.flags |= EXIT_FLAG_INCLUDE_THREADS;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, opts_idx, "persistUid");
        if (!lua.lua_isnil(L, -1) and lua.lua_toboolean(L, -1) == 0) {
            req.flags &= ~EXIT_FLAG_PERSIST_UID;
        }
        lua.lua_pop(L, 1);
    }

    switch (callBridgePrctlRaw(CMD_EXIT_WATCH_ADD, @intFromPtr(&req), 0)) {
        .ok => |rid_raw| {
            const rid: u32 = @intCast(rid_raw);
            if (cb_idx != 0) {
                if (!registerCallbackRef(L, rid, cb_idx)) {
                    _ = callBridgePrctlRaw(CMD_EXIT_WATCH_DEL, rid, 0);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "callback slot pool full");
                    return 2;
                }
                ensurePollerStarted();
            }

            lua.lua_createtable(L, 0, 8);
            const h = lua.lua_gettop(L);
            lua.lua_pushinteger(L, @intCast(rid));
            lua.lua_setfield(L, h, "ruleId");
            lua.lua_pushboolean(L, 0);
            lua.lua_setfield(L, h, "_unhooked");
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, h, "_enabled");
            lua.lua_pushcfunction(L, l_exit_watch_unhook);
            lua.lua_setfield(L, h, "unhook");
            lua.lua_pushcfunction(L, l_exit_watch_unhook);
            lua.lua_setfield(L, h, "remove");
            lua.lua_pushcfunction(L, l_rule_is_unhooked);
            lua.lua_setfield(L, h, "isUnhooked");
            lua.lua_pushcfunction(L, l_sc_rule_enable);
            lua.lua_setfield(L, h, "enable");
            lua.lua_pushcfunction(L, l_rule_is_enabled);
            lua.lua_setfield(L, h, "isEnabled");
            helpers.registerSessionResource(L, "kernel_exit", h, "watchExit");
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.lastExits([limit]) -> ExitRecord[] | (nil, err)
fn l_last_exits(L: ?*lua.lua_State) callconv(.c) c_int {
    const req_lim: usize = blk: {
        if (lua.lua_isnoneornil(L, 1)) break :blk MAX_EXIT_HISTORY;
        if (lua.lua_type(L, 1) != lua.LUA_TNUMBER) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "limit must be an integer between 1 and 32");
            return 2;
        }
        const n = lua.lua_tointeger(L, 1);
        if (n < 1 or n > MAX_EXIT_HISTORY) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "limit must be an integer between 1 and 32");
            return 2;
        }
        break :blk @intCast(n);
    };

    var records: [MAX_EXIT_HISTORY]ExitRecord = @splat(.{});
    switch (callBridgePrctlRaw(CMD_EXIT_HISTORY, req_lim, @intFromPtr(&records))) {
        .ok => |cnt_raw| {
            const cnt = @min(cnt_raw, req_lim);
            lua.lua_createtable(L, @intCast(cnt), 0);
            const arr = lua.lua_gettop(L);
            for (records[0..cnt], 0..) |*rec, idx| {
                lua.lua_createtable(L, 0, 12);
                const r = lua.lua_gettop(L);
                lua.lua_pushnumber(L, @floatFromInt(rec.seq));
                lua.lua_setfield(L, r, "seq");
                lua.lua_pushnumber(L, @floatFromInt(rec.ts_ns));
                lua.lua_setfield(L, r, "tsNs");
                lua.lua_pushinteger(L, @intCast(rec.uid));
                lua.lua_setfield(L, r, "uid");
                lua.lua_pushinteger(L, @intCast(rec.tgid));
                lua.lua_setfield(L, r, "tgid");
                lua.lua_pushinteger(L, @intCast(rec.pid));
                lua.lua_setfield(L, r, "pid");
                lua.lua_pushinteger(L, @intCast(rec.exit_code));
                lua.lua_setfield(L, r, "exitCode");
                lua.lua_pushinteger(L, @intCast(rec.signal));
                lua.lua_setfield(L, r, "signal");
                if (signalName(rec.signal)) |sname| {
                    lua.lua_pushlstring(L, sname.ptr, sname.len);
                } else {
                    lua.lua_pushnil(L);
                }
                lua.lua_setfield(L, r, "signalName");
                lua.lua_pushinteger(L, @intCast(rec.status));
                lua.lua_setfield(L, r, "status");
                lua.lua_pushboolean(L, if ((rec.flags & EXIT_FLAG_GROUP_LEADER) != 0) 1 else 0);
                lua.lua_setfield(L, r, "isGroupLeader");
                lua.lua_pushboolean(L, if ((rec.flags & EXIT_FLAG_COREDUMP) != 0) 1 else 0);
                lua.lua_setfield(L, r, "coredump");
                lua.lua_pushboolean(L, if (rec.signal != 0) 1 else 0);
                lua.lua_setfield(L, r, "isCrash");
                lua.lua_rawseti(L, arr, @intCast(idx + 1));
            }
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.watchHw(addr, [opts], [cb]) -> handle | (nil, err)
fn l_watch_hw(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid watch address");
        return 2;
    };
    if (addr < 0x1000) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid watch address");
        return 2;
    }

    var req: HwbpReq = .{
        .addr = @intCast(addr),
        .bp_type = HW_TYPE_X,
        .bp_len = 4,
    };

    var has_cb = false;
    var explicit_tid = false;
    var explicit_pid: ?i32 = null;
    lua.lua_pushnil(L); // placeholder slot for callback
    const cb_slot = lua.lua_gettop(L);

    if (lua.lua_isfunction(L, 2)) {
        has_cb = true;
        lua.lua_pushvalue(L, 2);
        lua.lua_replace(L, cb_slot);
    } else if (lua.lua_istable(L, 2)) {
        switch (parseOptTablePid(L, 2)) {
            .omitted => {},
            .explicit => |p| explicit_pid = p,
            .invalid => {
                lua.lua_pop(L, 1);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "invalid pid");
                return 2;
            },
        }
        lua.lua_getfield(L, 2, "mode");
        if (lua.lua_type(L, -1) == lua.LUA_TSTRING) {
            var mlen: usize = 0;
            const mptr = lua.lua_tolstring(L, -1, &mlen);
            const mslice = if (mptr != null and mlen > 0) mptr[0..mlen] else "";
            req.bp_type = parseHwModeStr(mslice) orelse {
                lua.lua_pop(L, 2);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "mode must be 'r', 'w', 'rw', or 'x'");
                return 2;
            };
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "size");
        if (lua.lua_isnil(L, -1)) {
            lua.lua_pop(L, 1);
            lua.lua_getfield(L, 2, "len");
        }
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const sz = lua.lua_tointeger(L, -1);
            if (sz != 1 and sz != 2 and sz != 4 and sz != 8) {
                lua.lua_pop(L, 2);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "size must be 1, 2, 4, or 8");
                return 2;
            }
            req.bp_len = @intCast(sz);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "tid");
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const tid_v = lua.lua_tointeger(L, -1);
            if (tid_v < 0 or tid_v > std.math.maxInt(i32)) {
                lua.lua_pop(L, 2);
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "invalid tid");
                return 2;
            }
            req.tid = @intCast(tid_v);
            explicit_tid = tid_v > 0;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "once");
        if (lua.lua_toboolean(L, -1) != 0) {
            req.flags |= HW_FLAG_ONCE;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "allThreads");
        if (lua.lua_toboolean(L, -1) != 0) req.flags |= HW_FLAG_ALL_THREADS;
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "setRegs");
        if (lua.lua_istable(L, -1)) {
            const sr_idx = lua.lua_gettop(L);
            lua.lua_pushnil(L);
            while (lua.lua_next(L, sr_idx) != 0) {
                const ridx_opt: ?i32 = blk: {
                    const kt = lua.lua_type(L, -2);
                    if (kt == lua.LUA_TSTRING) {
                        var klen: usize = 0;
                        const kptr = lua.lua_tolstring(L, -2, &klen);
                        const kslice = if (kptr != null and klen > 0) kptr[0..klen] else "";
                        break :blk parseHwRegName(kslice);
                    } else if (kt == lua.LUA_TNUMBER) {
                        const kv = lua.lua_tointeger(L, -2);
                        if (kv >= 0 and kv <= HW_REG_PC) break :blk @intCast(kv);
                    }
                    break :blk null;
                };
                const ridx = ridx_opt orelse {
                    lua.lua_settop(L, cb_slot - 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "setRegs key must be x0..x30, fp, lr, sp, pc, or 0..32");
                    return 2;
                };
                if (req.reg_op_cnt >= HW_MAX_REG_OPS) {
                    lua.lua_settop(L, cb_slot - 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "setRegs supports at most 4 register edits");
                    return 2;
                }
                const op = parseHwRegVal(L, -1, ridx) orelse {
                    lua.lua_settop(L, cb_slot - 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "setRegs value must be integer, address, or 'lr' for pc");
                    return 2;
                };
                req.reg_ops[req.reg_op_cnt] = op;
                req.reg_op_cnt += 1;
                req.flags |= HW_FLAG_SET_REG;
                lua.lua_pop(L, 1); // pop value, keep key for lua_next
            }
        }
        lua.lua_pop(L, 1);

        if (req.reg_op_cnt == 0) {
            lua.lua_getfield(L, 2, "setReg");
            if (lua.lua_istable(L, -1)) {
                lua.lua_getfield(L, -1, "idx");
                if (lua.lua_isnil(L, -1)) {
                    lua.lua_pop(L, 1);
                    lua.lua_getfield(L, -1, "reg");
                }
                const ridx: i32 = blk: {
                    const rt = lua.lua_type(L, -1);
                    if (rt == lua.LUA_TNUMBER) {
                        const n = lua.lua_tointeger(L, -1);
                        if (n >= 0 and n <= HW_REG_PC) break :blk @intCast(n);
                    } else if (rt == lua.LUA_TSTRING) {
                        var rlen: usize = 0;
                        const rptr = lua.lua_tolstring(L, -1, &rlen);
                        const rslice = if (rptr != null and rlen > 0) rptr[0..rlen] else "";
                        if (parseHwRegName(rslice)) |parsed_r| break :blk parsed_r;
                    }
                    lua.lua_settop(L, cb_slot - 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "setReg.idx/reg must be 0..32 or x0..x30/sp/lr/pc");
                    return 2;
                };
                lua.lua_pop(L, 1);
                lua.lua_getfield(L, -1, "val");
                const op = parseHwRegVal(L, -1, ridx) orelse {
                    lua.lua_settop(L, cb_slot - 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "setReg.val must be integer, address, or 'lr' for pc");
                    return 2;
                };
                lua.lua_pop(L, 1);
                req.flags |= HW_FLAG_SET_REG;
                req.reg_op_cnt = 1;
                req.reg_ops[0] = op;
            }
            lua.lua_pop(L, 1);
        }

        lua.lua_getfield(L, 2, "onHit");
        if (lua.lua_isnil(L, -1)) {
            lua.lua_pop(L, 1);
            lua.lua_getfield(L, 2, "onMatch");
        }
        if (lua.lua_isfunction(L, -1)) {
            has_cb = true;
            lua.lua_replace(L, cb_slot);
        } else {
            lua.lua_pop(L, 1);
        }
    } else if (!lua.lua_isnoneornil(L, 2)) {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "opts must be a table or callback function");
        return 2;
    }

    if (!has_cb and lua.lua_isfunction(L, 3)) {
        has_cb = true;
        lua.lua_pushvalue(L, 3);
        lua.lua_replace(L, cb_slot);
    }

    if ((req.flags & HW_FLAG_ALL_THREADS) != 0 and explicit_tid) {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "allThreads cannot be combined with an explicit tid");
        return 2;
    }

    const eff_pid: i32 = if (explicit_pid) |p| p else resolveEffectivePid(null);
    if (!explicit_tid and eff_pid > 0) {
        req.tid = eff_pid;
    }

    if (req.bp_type == HW_TYPE_X and req.bp_len != 4) {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "execute breakpoint requires size = 4");
        return 2;
    }
    if ((req.addr & @as(u64, req.bp_len - 1)) != 0) {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "watch address must be aligned to size");
        return 2;
    }

    switch (callBridgePrctlRaw(CMD_HWBP_ADD, @intFromPtr(&req), 0)) {
        .ok => |rid_raw| {
            const rid: u32 = @intCast(rid_raw);
            var skipped_threads: usize = 0;
            var enumerated_threads: usize = 0;
            if ((req.flags & HW_FLAG_ALL_THREADS) != 0) {
                const attach_err = if (explicit_pid) |p|
                    (if (p > 0)
                        attachExistingThreadGroupForPid(rid, p, &skipped_threads, &enumerated_threads)
                    else
                        attachExistingThreadGroup(L, rid, &skipped_threads, &enumerated_threads))
                else
                    attachExistingThreadGroup(L, rid, &skipped_threads, &enumerated_threads);
                if (attach_err) |err_msg| {
                    _ = callBridgePrctlRaw(CMD_HWBP_DEL, rid, 0);
                    lua.lua_pop(L, 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, err_msg);
                    return 2;
                }
                if (skipped_threads > 0) {
                    log.w(TAG, "watchHw allThreads partially attached: {d} existing thread(s) unsupported by this kernel", .{skipped_threads});
                }
            }
            if (has_cb) {
                if (!registerCallbackRef(L, rid, cb_slot)) {
                    _ = callBridgePrctlRaw(CMD_HWBP_DEL, rid, 0);
                    lua.lua_pop(L, 1);
                    lua.lua_pushnil(L);
                    lua.lua_pushstring(L, "callback table full (max 64)");
                    return 2;
                }
            }
            lua.lua_pop(L, 1);

            lua.lua_createtable(L, 0, 13);
            const h = lua.lua_gettop(L);
            if ((req.flags & HW_FLAG_ALL_THREADS) != 0) {
                lua.lua_pushboolean(L, if (enumerated_threads > 0 and skipped_threads == 0) 1 else 0);
                lua.lua_setfield(L, h, "allThreadsComplete");
                lua.lua_pushinteger(L, @intCast(skipped_threads));
                lua.lua_setfield(L, h, "threadsSkipped");
            }
            lua.lua_pushinteger(L, @intCast(rid));
            lua.lua_setfield(L, h, "ruleId");
            _ = helpers.pushPtr(L, addr);
            lua.lua_setfield(L, h, "addr");
            if (hwModeName(req.bp_type)) |mname| {
                lua.lua_pushlstring(L, mname.ptr, mname.len);
                lua.lua_setfield(L, h, "mode");
            }
            lua.lua_pushinteger(L, @intCast(req.bp_len));
            lua.lua_setfield(L, h, "size");
            lua.lua_pushboolean(L, 0);
            lua.lua_setfield(L, h, "_unhooked");
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, h, "_enabled");
            lua.lua_pushcfunction(L, l_hw_watch_unhook);
            lua.lua_setfield(L, h, "unhook");
            lua.lua_pushcfunction(L, l_hw_watch_unhook);
            lua.lua_setfield(L, h, "remove");
            lua.lua_pushcfunction(L, l_rule_is_unhooked);
            lua.lua_setfield(L, h, "isUnhooked");
            lua.lua_pushcfunction(L, l_hw_watch_enable);
            lua.lua_setfield(L, h, "enable");
            lua.lua_pushcfunction(L, l_rule_is_enabled);
            lua.lua_setfield(L, h, "isEnabled");
            helpers.registerSessionResource(L, "kernel_hwbp", h, "watchHw");
            return 1;
        },
        .err => |msg| {
            lua.lua_pop(L, 1);
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn monotonicNowMs() u64 {
    var ts: bionic.Timespec = .{ .tv_sec = 0, .tv_nsec = 0 };
    if (bionic.clock_gettime(bionic.CLOCK_MONOTONIC, &ts) != 0) return 0;
    const sec: u64 = if (ts.tv_sec > 0) @intCast(ts.tv_sec) else 0;
    const nsec: u64 = if (ts.tv_nsec > 0) @intCast(ts.tv_nsec) else 0;
    return sec * 1000 + nsec / 1_000_000;
}

/// Kernel.target() -> { package, uid, pid, isProxy }
fn l_target(L: ?*lua.lua_State) callconv(.c) c_int {
    var pkg_buf: [192]u8 = undefined;
    const snap = snapshotTargetPkg(&pkg_buf);
    lua.lua_createtable(L, 0, 4);
    const tbl = lua.lua_gettop(L);
    if (snap.pkg.len > 0) {
        lua.lua_pushlstring(L, snap.pkg.ptr, snap.pkg.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, tbl, "package");
    lua.lua_pushnumber(L, @floatFromInt(snap.uid));
    lua.lua_setfield(L, tbl, "uid");
    lua.lua_pushinteger(L, @intCast(snap.pid));
    lua.lua_setfield(L, tbl, "pid");
    lua.lua_pushboolean(L, if (snap.pkg.len > 0 and snap.uid > 0) 1 else 0);
    lua.lua_setfield(L, tbl, "isProxy");
    return 1;
}

/// Kernel.setTargetPid(pid) -> boolean, [err]
fn l_set_target_pid(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_isnoneornil(L, 1)) {
        g_target_lock.lock();
        g_target_pid = 0;
        g_target_lock.unlock();
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (lua.lua_type(L, 1) != lua.LUA_TNUMBER) {
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "pid must be a non-negative integer or nil");
        return 2;
    }
    const p = lua.lua_tointeger(L, 1);
    if (p < 0 or p > std.math.maxInt(i32)) {
        lua.lua_pushboolean(L, 0);
        lua.lua_pushstring(L, "invalid pid");
        return 2;
    }
    g_target_lock.lock();
    g_target_pid = @intCast(p);
    g_target_lock.unlock();
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn findPidsForLuaArg(L: ?*lua.lua_State, pkg_idx: c_int, allocator: std.mem.Allocator) union(enum) {
    ok: []i32,
    err: [*:0]const u8,
} {
    var snap_buf: [192]u8 = undefined;
    const snap = snapshotTargetPkg(&snap_buf);

    var req_pkg: []const u8 = "";
    var uid_hint: u32 = 0;
    if (lua.lua_type(L, pkg_idx) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, pkg_idx, &len);
        if (ptr != null and len > 0) {
            req_pkg = ptr[0..len];
            if (snap.pkg.len > 0 and std.mem.eql(u8, snap.pkg, req_pkg)) {
                uid_hint = snap.uid;
            }
        }
    } else if (snap.pkg.len > 0) {
        req_pkg = snap.pkg;
        uid_hint = snap.uid;
    }

    if (req_pkg.len == 0) {
        return .{ .err = "package name required (or attach a proxy target first)" };
    }

    const list = queryPackagePids(allocator, req_pkg, uid_hint) orelse {
        return .{ .err = "failed to query process PIDs" };
    };
    if (list.len > 0 and snap.pkg.len > 0 and std.mem.eql(u8, snap.pkg, req_pkg) and snap.pid == 0) {
        g_target_lock.lock();
        if (g_target_pid == 0) g_target_pid = list[0];
        g_target_lock.unlock();
    }
    return .{ .ok = list };
}

/// Kernel.pids([pkg]) -> integer[] | (nil, err)
fn l_pids(L: ?*lua.lua_State) callconv(.c) c_int {
    const alloc = std.heap.c_allocator;
    switch (findPidsForLuaArg(L, 1, alloc)) {
        .ok => |list| {
            defer alloc.free(list);
            lua.lua_createtable(L, @intCast(list.len), 0);
            const tbl = lua.lua_gettop(L);
            for (list, 0..) |pid_v, i| {
                lua.lua_pushinteger(L, @intCast(pid_v));
                lua.lua_rawseti(L, tbl, @intCast(i + 1));
            }
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.pid([pkg]) -> integer | nil, [err]
fn l_pid(L: ?*lua.lua_State) callconv(.c) c_int {
    const alloc = std.heap.c_allocator;
    switch (findPidsForLuaArg(L, 1, alloc)) {
        .ok => |list| {
            defer alloc.free(list);
            if (list.len == 0) {
                lua.lua_pushnil(L);
                return 1;
            }
            lua.lua_pushinteger(L, @intCast(list[0]));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.waitProcess([pkg], [timeoutMs=15000], [intervalMs=100]) -> pid | (nil, err)
fn l_wait_process(L: ?*lua.lua_State) callconv(.c) c_int {
    var snap_buf: [192]u8 = undefined;
    const snap = snapshotTargetPkg(&snap_buf);

    var req_pkg: []const u8 = snap.pkg;
    var uid_hint: u32 = snap.uid;
    var timeout_ms: u64 = 15_000;
    var interval_ms: u64 = 100;
    var next_arg: c_int = 1;

    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var plen: usize = 0;
        const pptr = lua.lua_tolstring(L, 1, &plen);
        if (pptr != null and plen > 0) {
            req_pkg = pptr[0..plen];
            if (!(snap.pkg.len > 0 and std.mem.eql(u8, snap.pkg, req_pkg))) {
                uid_hint = 0;
            }
        }
        next_arg = 2;
    }

    if (lua.lua_istable(L, next_arg)) {
        lua.lua_getfield(L, next_arg, "timeoutMs");
        if (lua.lua_isnil(L, -1)) {
            lua.lua_pop(L, 1);
            lua.lua_getfield(L, next_arg, "timeout");
        }
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const tv = lua.lua_tointeger(L, -1);
            if (tv > 0) timeout_ms = @min(@as(u64, @intCast(tv)), 120_000);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, next_arg, "intervalMs");
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const iv = lua.lua_tointeger(L, -1);
            if (iv > 0) interval_ms = std.math.clamp(@as(u64, @intCast(iv)), 20, 1000);
        }
        lua.lua_pop(L, 1);
    } else {
        if (lua.lua_type(L, next_arg) == lua.LUA_TNUMBER) {
            const tv = lua.lua_tointeger(L, next_arg);
            if (tv > 0) timeout_ms = @min(@as(u64, @intCast(tv)), 120_000);
        }
        if (lua.lua_type(L, next_arg + 1) == lua.LUA_TNUMBER) {
            const iv = lua.lua_tointeger(L, next_arg + 1);
            if (iv > 0) interval_ms = std.math.clamp(@as(u64, @intCast(iv)), 20, 1000);
        }
    }

    if (req_pkg.len == 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "package name required for waitProcess");
        return 2;
    }

    const alloc = std.heap.c_allocator;
    const deadline = monotonicNowMs() + timeout_ms;
    while (true) {
        if (queryPackagePids(alloc, req_pkg, uid_hint)) |list| {
            defer alloc.free(list);
            if (list.len > 0 and list[0] > 0) {
                if (snap.pkg.len > 0 and std.mem.eql(u8, snap.pkg, req_pkg)) {
                    g_target_lock.lock();
                    g_target_pid = list[0];
                    g_target_lock.unlock();
                }
                lua.lua_pushinteger(L, @intCast(list[0]));
                return 1;
            }
        }
        if (monotonicNowMs() >= deadline) break;
        sleepMs(interval_ms);
    }
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, "timeout waiting for target process");
    return 2;
}

fn resolvePidArg(L: ?*lua.lua_State, idx: c_int) union(enum) {
    ok: i32,
    err: [*:0]const u8,
} {
    if (lua.lua_isnoneornil(L, idx)) {
        return .{ .ok = resolveEffectivePid(null) };
    }
    if (lua.lua_type(L, idx) == lua.LUA_TNUMBER) {
        const p = lua.lua_tointeger(L, idx);
        if (p < 0 or p > std.math.maxInt(i32)) return .{ .err = "invalid pid" };
        return .{ .ok = @intCast(p) };
    }
    if (lua.lua_istable(L, idx)) {
        return switch (parseOptTablePid(L, idx)) {
            .omitted => .{ .ok = resolveEffectivePid(null) },
            .explicit => |p| .{ .ok = p },
            .invalid => .{ .err = "invalid pid" },
        };
    }
    return .{ .err = "pid must be an integer or opts table" };
}

/// Kernel.vmas([pid]) -> { start, endAddr, size, perms, offset, path }[] | (nil, err)
fn l_vmas(L: ?*lua.lua_State) callconv(.c) c_int {
    const pid: i32 = switch (resolvePidArg(L, 1)) {
        .ok => |p| p,
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    };
    const alloc = std.heap.c_allocator;
    const maps_text = readProcMapsFileForPid(alloc, pid) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "failed to read /proc maps");
        return 2;
    };
    defer alloc.free(maps_text);

    lua.lua_createtable(L, 32, 0);
    const arr = lua.lua_gettop(L);
    var out_idx: c_int = 1;
    var line_it = std.mem.splitScalar(u8, maps_text, '\n');
    while (line_it.next()) |line| {
        const m = memory.maps.parseLine(line) orelse continue;
        lua.lua_createtable(L, 0, 6);
        const item = lua.lua_gettop(L);
        _ = helpers.pushPtr(L, m.start);
        lua.lua_setfield(L, item, "start");
        _ = helpers.pushPtr(L, m.end);
        lua.lua_setfield(L, item, "endAddr");
        lua.lua_pushinteger(L, @intCast(m.length()));
        lua.lua_setfield(L, item, "size");
        lua.lua_pushlstring(L, &m.perms, 4);
        lua.lua_setfield(L, item, "perms");
        lua.lua_pushinteger(L, @intCast(m.offset));
        lua.lua_setfield(L, item, "offset");
        const pslice = m.pathname();
        lua.lua_pushlstring(L, pslice.ptr, pslice.len);
        lua.lua_setfield(L, item, "path");
        lua.lua_rawseti(L, arr, out_idx);
        out_idx += 1;
    }
    return 1;
}

const RemoteModuleEntry = struct {
    path: []u8,
    base: u64,
    end_addr: u64,
};

fn collectRemoteModules(allocator: std.mem.Allocator, pid: i32) ![]RemoteModuleEntry {
    const maps_text = try readProcMapsFileForPid(allocator, pid);
    defer allocator.free(maps_text);

    var list: std.ArrayList(RemoteModuleEntry) = .empty;
    errdefer {
        for (list.items) |it| allocator.free(it.path);
        list.deinit(allocator);
    }

    var line_it = std.mem.splitScalar(u8, maps_text, '\n');
    while (line_it.next()) |line| {
        const m = memory.maps.parseLine(line) orelse continue;
        const pslice = m.pathname();
        if (pslice.len == 0 or pslice[0] != '/') continue;
        const start_u64: u64 = @intCast(m.start);
        const end_u64: u64 = @intCast(m.end);
        if (start_u64 < 0x1000 or end_u64 <= start_u64) continue;

        var updated = false;
        for (list.items) |*entry| {
            if (std.mem.eql(u8, entry.path, pslice)) {
                if (start_u64 < entry.base) entry.base = start_u64;
                if (end_u64 > entry.end_addr) entry.end_addr = end_u64;
                updated = true;
                break;
            }
        }
        if (!updated) {
            const owned = try allocator.dupe(u8, pslice);
            errdefer allocator.free(owned);
            try list.append(allocator, .{
                .path = owned,
                .base = start_u64,
                .end_addr = end_u64,
            });
        }
    }
    return try list.toOwnedSlice(allocator);
}

fn freeRemoteModules(allocator: std.mem.Allocator, mods: []RemoteModuleEntry) void {
    for (mods) |it| allocator.free(it.path);
    allocator.free(mods);
}

fn basenameOfPath(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| {
        return path[idx + 1 ..];
    }
    return path;
}

const Elf64Ehdr = extern struct {
    e_ident: [16]u8,
    e_type: u16,
    e_machine: u16,
    e_version: u32,
    e_entry: u64,
    e_phoff: u64,
    e_shoff: u64,
    e_flags: u32,
    e_ehsize: u16,
    e_phentsize: u16,
    e_phnum: u16,
    e_shentsize: u16,
    e_shnum: u16,
    e_shstrndx: u16,
};

const Elf64Phdr = extern struct {
    p_type: u32,
    p_flags: u32,
    p_offset: u64,
    p_vaddr: u64,
    p_paddr: u64,
    p_filesz: u64,
    p_memsz: u64,
    p_align: u64,
};

const Elf64Dyn = extern struct {
    d_tag: i64,
    d_val: u64,
};

const Elf64Sym = extern struct {
    st_name: u32,
    st_info: u8,
    st_other: u8,
    st_shndx: u16,
    st_value: u64,
    st_size: u64,
};

comptime {
    if (@sizeOf(Elf64Ehdr) != 64) @compileError("Elf64Ehdr ABI size mismatch");
    if (@sizeOf(Elf64Phdr) != 56) @compileError("Elf64Phdr ABI size mismatch");
    if (@sizeOf(Elf64Dyn) != 16) @compileError("Elf64Dyn ABI size mismatch");
    if (@sizeOf(Elf64Sym) != 24) @compileError("Elf64Sym ABI size mismatch");
}

fn kernelReadStruct(comptime T: type, pid: i32, addr: u64) ?T {
    var val: T = undefined;
    const bytes = std.mem.asBytes(&val);
    switch (kernelMemReadInto(pid, addr, bytes)) {
        .ok => |got| return if (got == bytes.len) val else null,
        .err => return null,
    }
}

fn kernelReadExact(pid: i32, addr: u64, buf: []u8) bool {
    switch (kernelMemReadInto(pid, addr, buf)) {
        .ok => |got| return got == buf.len,
        .err => return false,
    }
}

fn resolveRemoteDynPtr(val: u64, load_bias: u64, mod_base: u64, mod_end: u64) u64 {
    if (val >= mod_base and val < mod_end) return val;
    return load_bias +% val;
}

fn matchRemoteSymName(pid: i32, strtab: u64, st_name: u32, target_name: []const u8) bool {
    if (st_name == 0 or target_name.len == 0 or target_name.len > 250) return false;
    var name_buf: [256]u8 = @splat(0);
    const want_len = target_name.len + 1;
    switch (kernelMemReadInto(pid, strtab +% st_name, name_buf[0..want_len])) {
        .ok => |got| {
            if (got < want_len) return false;
            return std.mem.eql(u8, name_buf[0..target_name.len], target_name) and name_buf[target_name.len] == 0;
        },
        .err => return false,
    }
}

fn lookupRemoteElfSymbol(pid: i32, mod_base: u64, mod_end_hint: u64, sym_name: []const u8) union(enum) {
    found: u64,
    not_found,
    err: [*:0]const u8,
} {
    if (mod_base < 0x1000 or sym_name.len == 0) return .{ .err = "invalid module base or symbol name" };
    const ehdr = kernelReadStruct(Elf64Ehdr, pid, mod_base) orelse return .{ .err = "failed to read ELF64 header" };
    if (ehdr.e_ident[0] != 0x7f or ehdr.e_ident[1] != 'E' or ehdr.e_ident[2] != 'L' or ehdr.e_ident[3] != 'F') {
        return .{ .err = "target module header is not ELF" };
    }
    if (ehdr.e_ident[4] != 2 or ehdr.e_ident[5] != 1) {
        return .{ .err = "remote symbol lookup requires 64-bit little-endian ELF" };
    }
    if (ehdr.e_phentsize != @sizeOf(Elf64Phdr) or ehdr.e_phnum == 0 or ehdr.e_phnum > 64) {
        return .{ .err = "invalid ELF64 program headers" };
    }

    const alloc = std.heap.c_allocator;
    const ph_bytes_len = @as(usize, ehdr.e_phnum) * @sizeOf(Elf64Phdr);
    const ph_raw = alloc.alloc(u8, ph_bytes_len) catch return .{ .err = "out of memory" };
    defer alloc.free(ph_raw);
    if (!kernelReadExact(pid, mod_base +% ehdr.e_phoff, ph_raw)) {
        return .{ .err = "failed to read ELF64 program headers" };
    }

    const phdrs = std.mem.bytesAsSlice(Elf64Phdr, ph_raw);
    var min_vaddr: u64 = std.math.maxInt(u64);
    var max_vaddr_end: u64 = 0;
    var dyn_ph: ?Elf64Phdr = null;
    for (phdrs) |ph| {
        if (ph.p_type == 1) { // PT_LOAD
            if (ph.p_vaddr < min_vaddr) min_vaddr = ph.p_vaddr;
            if (ph.p_vaddr +% ph.p_memsz > max_vaddr_end) max_vaddr_end = ph.p_vaddr +% ph.p_memsz;
        } else if (ph.p_type == 2) { // PT_DYNAMIC
            dyn_ph = ph;
        }
    }
    const dyn = dyn_ph orelse return .{ .err = "module has no PT_DYNAMIC segment" };
    const aligned_min = min_vaddr & ~@as(u64, 0xfff);
    const load_bias: u64 = mod_base -% aligned_min;
    const mod_end: u64 = @max(mod_end_hint, load_bias +% max_vaddr_end);

    const dyn_bytes_len: usize = @min(@as(usize, @truncate(dyn.p_memsz)), 65536);
    if (dyn_bytes_len < @sizeOf(Elf64Dyn)) return .{ .err = "empty PT_DYNAMIC segment" };
    const dyn_raw = alloc.alloc(u8, dyn_bytes_len) catch return .{ .err = "out of memory" };
    defer alloc.free(dyn_raw);
    if (!kernelReadExact(pid, load_bias +% dyn.p_vaddr, dyn_raw)) {
        return .{ .err = "failed to read PT_DYNAMIC entries" };
    }

    var strtab: u64 = 0;
    var symtab: u64 = 0;
    var syment: u64 = @sizeOf(Elf64Sym);
    var gnu_hash_addr: u64 = 0;
    var sysv_hash_addr: u64 = 0;

    const dyn_entries = std.mem.bytesAsSlice(Elf64Dyn, dyn_raw);
    for (dyn_entries) |de| {
        if (de.d_tag == 0) break; // DT_NULL
        switch (de.d_tag) {
            5 => strtab = resolveRemoteDynPtr(de.d_val, load_bias, mod_base, mod_end), // DT_STRTAB
            6 => symtab = resolveRemoteDynPtr(de.d_val, load_bias, mod_base, mod_end), // DT_SYMTAB
            11 => if (de.d_val >= @sizeOf(Elf64Sym)) {
                syment = de.d_val;
            }, // DT_SYMENT
            4 => sysv_hash_addr = resolveRemoteDynPtr(de.d_val, load_bias, mod_base, mod_end), // DT_HASH
            0x6ffffef5 => gnu_hash_addr = resolveRemoteDynPtr(de.d_val, load_bias, mod_base, mod_end), // DT_GNU_HASH
            else => {},
        }
    }
    if (strtab == 0 or symtab == 0) return .{ .err = "module missing DT_STRTAB/DT_SYMTAB" };

    if (gnu_hash_addr != 0) {
        const GnuHdr = extern struct {
            nbuckets: u32,
            symoffset: u32,
            bloom_size: u32,
            bloom_shift: u32,
        };
        if (kernelReadStruct(GnuHdr, pid, gnu_hash_addr)) |gh| {
            if (gh.nbuckets > 0 and gh.bloom_size > 0 and gh.bloom_size <= 65536) {
                const target_h = memory.elf.gnuHash(sym_name);
                const buckets_addr = gnu_hash_addr +% 16 +% (@as(u64, gh.bloom_size) * 8);
                const chains_addr = buckets_addr +% (@as(u64, gh.nbuckets) * 4);
                const bucket_off = @as(u64, target_h % gh.nbuckets) * 4;
                if (kernelReadStruct(u32, pid, buckets_addr +% bucket_off)) |start_idx| {
                    if (start_idx >= gh.symoffset) {
                        var cur_idx = start_idx;
                        var steps: usize = 0;
                        while (steps < 4096) : (steps += 1) {
                            const ch = kernelReadStruct(u32, pid, chains_addr +% (@as(u64, cur_idx - gh.symoffset) * 4)) orelse break;
                            if ((ch | 1) == (target_h | 1)) {
                                if (kernelReadStruct(Elf64Sym, pid, symtab +% (@as(u64, cur_idx) * syment))) |sym| {
                                    if (sym.st_shndx != 0 and sym.st_value != 0 and
                                        matchRemoteSymName(pid, strtab, sym.st_name, sym_name))
                                    {
                                        return .{ .found = load_bias +% sym.st_value };
                                    }
                                }
                            }
                            if ((ch & 1) != 0) break;
                            cur_idx +%= 1;
                        }
                    }
                }
            }
        }
    }

    if (sysv_hash_addr != 0) {
        const SysvHdr = extern struct {
            nbuckets: u32,
            nchain: u32,
        };
        if (kernelReadStruct(SysvHdr, pid, sysv_hash_addr)) |sh| {
            if (sh.nbuckets > 0 and sh.nchain > 0) {
                const target_h = memory.elf.sysvHash(sym_name);
                const buckets_addr = sysv_hash_addr +% 8;
                const chains_addr = buckets_addr +% (@as(u64, sh.nbuckets) * 4);
                var cur_idx = kernelReadStruct(u32, pid, buckets_addr +% (@as(u64, target_h % sh.nbuckets) * 4)) orelse 0;
                var steps: usize = 0;
                while (cur_idx != 0 and cur_idx < sh.nchain and steps < 4096) : (steps += 1) {
                    if (kernelReadStruct(Elf64Sym, pid, symtab +% (@as(u64, cur_idx) * syment))) |sym| {
                        if (sym.st_shndx != 0 and sym.st_value != 0 and
                            matchRemoteSymName(pid, strtab, sym.st_name, sym_name))
                        {
                            return .{ .found = load_bias +% sym.st_value };
                        }
                    }
                    cur_idx = kernelReadStruct(u32, pid, chains_addr +% (@as(u64, cur_idx) * 4)) orelse 0;
                }
            }
        }
    }

    if (gnu_hash_addr == 0 and sysv_hash_addr == 0) {
        return .{ .err = "module missing DT_GNU_HASH and DT_HASH" };
    }
    return .not_found;
}

/// mod:symbol(symName) -> Ptr | (nil, err)
fn l_remote_mod_symbol(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    var slen: usize = 0;
    const sptr = lua.luaL_checklstring(L, 2, &slen);
    const sym_name = if (sptr != null and slen > 0) sptr[0..slen] else "";
    if (sym_name.len == 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "empty symbol name");
        return 2;
    }

    lua.lua_getfield(L, 1, "base");
    const base_opt = helpers.checkAddr(L, -1);
    lua.lua_pop(L, 1);
    const mod_base: u64 = @intCast(base_opt orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid module handle (missing base)");
        return 2;
    });

    lua.lua_getfield(L, 1, "endAddr");
    const end_opt = helpers.checkAddr(L, -1);
    lua.lua_pop(L, 1);
    const mod_end: u64 = if (end_opt) |ea| @intCast(ea) else mod_base;

    lua.lua_getfield(L, 1, "pid");
    const pid_raw = lua.lua_tointeger(L, -1);
    lua.lua_pop(L, 1);
    const pid: i32 = if (pid_raw >= 0 and pid_raw <= std.math.maxInt(i32)) @intCast(pid_raw) else 0;

    switch (lookupRemoteElfSymbol(pid, mod_base, mod_end, sym_name)) {
        .found => |addr| {
            _ = helpers.pushPtr(L, @truncate(addr));
            return 1;
        },
        .not_found => {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "symbol not found");
            return 2;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

fn pushRemoteModuleTable(L: ?*lua.lua_State, pid: i32, entry: RemoteModuleEntry) void {
    lua.lua_createtable(L, 0, 7);
    const item = lua.lua_gettop(L);
    const bname = basenameOfPath(entry.path);
    lua.lua_pushlstring(L, bname.ptr, bname.len);
    lua.lua_setfield(L, item, "name");
    lua.lua_pushlstring(L, entry.path.ptr, entry.path.len);
    lua.lua_setfield(L, item, "path");
    _ = helpers.pushPtr(L, @truncate(entry.base));
    lua.lua_setfield(L, item, "base");
    _ = helpers.pushPtr(L, @truncate(entry.end_addr));
    lua.lua_setfield(L, item, "endAddr");
    const mod_sz = entry.end_addr -| entry.base;
    if (mod_sz <= std.math.maxInt(i32)) {
        lua.lua_pushinteger(L, @intCast(mod_sz));
    } else {
        lua.lua_pushnumber(L, @floatFromInt(mod_sz));
    }
    lua.lua_setfield(L, item, "size");
    lua.lua_pushinteger(L, @intCast(pid));
    lua.lua_setfield(L, item, "pid");
    lua.lua_pushcfunction(L, l_remote_mod_symbol);
    lua.lua_setfield(L, item, "symbol");
}

fn findBestModuleMatch(mods: []const RemoteModuleEntry, query: []const u8) ?RemoteModuleEntry {
    for (mods) |entry| {
        if (std.mem.eql(u8, basenameOfPath(entry.path), query)) return entry;
    }
    for (mods) |entry| {
        if (std.mem.endsWith(u8, entry.path, query)) return entry;
    }
    for (mods) |entry| {
        if (std.mem.indexOf(u8, entry.path, query) != null) return entry;
    }
    return null;
}

/// Kernel.modules([pid]) -> modTable[] | (nil, err)
fn l_modules(L: ?*lua.lua_State) callconv(.c) c_int {
    const pid: i32 = switch (resolvePidArg(L, 1)) {
        .ok => |p| p,
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    };
    const alloc = std.heap.c_allocator;
    const mods = collectRemoteModules(alloc, pid) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "failed to enumerate remote modules");
        return 2;
    };
    defer freeRemoteModules(alloc, mods);

    lua.lua_createtable(L, @intCast(mods.len), 0);
    const arr = lua.lua_gettop(L);
    for (mods, 0..) |entry, i| {
        pushRemoteModuleTable(L, pid, entry);
        lua.lua_rawseti(L, arr, @intCast(i + 1));
    }
    return 1;
}

/// Kernel.module(name, [pid]) -> modTable | (nil, err)
fn l_module(L: ?*lua.lua_State) callconv(.c) c_int {
    var nlen: usize = 0;
    const nptr = lua.luaL_checklstring(L, 1, &nlen);
    const mod_name = if (nptr != null and nlen > 0) nptr[0..nlen] else "";
    if (mod_name.len == 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "empty module name");
        return 2;
    }

    const pid: i32 = switch (resolvePidArg(L, 2)) {
        .ok => |p| p,
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    };
    const alloc = std.heap.c_allocator;
    const mods = collectRemoteModules(alloc, pid) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "failed to read /proc maps");
        return 2;
    };
    defer freeRemoteModules(alloc, mods);

    if (findBestModuleMatch(mods, mod_name)) |hit| {
        pushRemoteModuleTable(L, pid, hit);
        return 1;
    }
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, "module not found");
    return 2;
}

/// Kernel.waitModule(name, [opts]) -> modTable | (nil, err)
fn l_wait_module(L: ?*lua.lua_State) callconv(.c) c_int {
    var nlen: usize = 0;
    const nptr = lua.luaL_checklstring(L, 1, &nlen);
    const mod_name = if (nptr != null and nlen > 0) nptr[0..nlen] else "";
    if (mod_name.len == 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "empty module name");
        return 2;
    }

    var timeout_ms: u64 = 15_000;
    var interval_ms: u64 = 100;
    var explicit_pid: ?i32 = null;
    if (lua.lua_type(L, 2) == lua.LUA_TNUMBER) {
        const tv = lua.lua_tointeger(L, 2);
        if (tv > 0) timeout_ms = @min(@as(u64, @intCast(tv)), 120_000);
    } else if (lua.lua_istable(L, 2)) {
        switch (parseOptTablePid(L, 2)) {
            .omitted => {},
            .explicit => |p| explicit_pid = p,
            .invalid => {
                lua.lua_pushnil(L);
                lua.lua_pushstring(L, "invalid pid");
                return 2;
            },
        }
        lua.lua_getfield(L, 2, "timeoutMs");
        if (lua.lua_isnil(L, -1)) {
            lua.lua_pop(L, 1);
            lua.lua_getfield(L, 2, "timeout");
        }
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const tv = lua.lua_tointeger(L, -1);
            if (tv > 0) timeout_ms = @min(@as(u64, @intCast(tv)), 120_000);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "intervalMs");
        if (lua.lua_type(L, -1) == lua.LUA_TNUMBER) {
            const iv = lua.lua_tointeger(L, -1);
            if (iv > 0) interval_ms = std.math.clamp(@as(u64, @intCast(iv)), 20, 1000);
        }
        lua.lua_pop(L, 1);
    }

    const alloc = std.heap.c_allocator;
    const deadline = monotonicNowMs() + timeout_ms;
    while (true) {
        const eff_pid = resolveEffectivePid(explicit_pid);
        var snap_buf: [192]u8 = undefined;
        const snap = snapshotTargetPkg(&snap_buf);
        const can_probe = explicit_pid != null or eff_pid > 0 or snap.pkg.len == 0;
        if (can_probe) {
            if (collectRemoteModules(alloc, eff_pid)) |mods| {
                defer freeRemoteModules(alloc, mods);
                if (findBestModuleMatch(mods, mod_name)) |hit| {
                    pushRemoteModuleTable(L, eff_pid, hit);
                    return 1;
                }
            } else |_| {}
        }
        if (monotonicNowMs() >= deadline) break;
        sleepMs(interval_ms);
    }
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, "timeout waiting for module");
    return 2;
}

/// Kernel.listRules() -> string | (nil, err)
fn l_list_rules(L: ?*lua.lua_State) callconv(.c) c_int {
    var out_buf: [MAX_OUT_LEN]u8 = @splat(0);
    switch (callBridgePrctl(CMD_LIST, null, &out_buf)) {
        .ok => |len| {
            const bound = @min(len, out_buf.len - 1);
            const slice = out_buf[0..bound];
            const clean = std.mem.trimEnd(u8, std.mem.sliceTo(slice, 0), "\n");
            lua.lua_pushlstring(L, clean.ptr, clean.len);
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.clear([opts]) -> count | (nil, err)
fn l_clear(L: ?*lua.lua_State) callconv(.c) c_int {
    var all_uid: usize = 0;
    if (lua.lua_istable(L, 1)) {
        lua.lua_getfield(L, 1, "allUid");
        if (lua.lua_toboolean(L, -1) != 0) {
            all_uid = 1;
        }
        lua.lua_pop(L, 1);
    }
    switch (callBridgePrctlRaw(CMD_CLEAR, all_uid, 0)) {
        .ok => |cnt| {
            clearAllCallbackRefs(L);
            lua.lua_pushinteger(L, @intCast(cnt));
            return 1;
        },
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

pub fn luaopen_kernel(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 46);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "setToken", .func = l_set_token },
        .{ .name = "getToken", .func = l_get_token },
        .{ .name = "isAvailable", .func = l_is_available },
        .{ .name = "ping", .func = l_ping },
        .{ .name = "diag", .func = l_diag },
        .{ .name = "target", .func = l_target },
        .{ .name = "setTargetPid", .func = l_set_target_pid },
        .{ .name = "pids", .func = l_pids },
        .{ .name = "pid", .func = l_pid },
        .{ .name = "waitProcess", .func = l_wait_process },
        .{ .name = "vmas", .func = l_vmas },
        .{ .name = "modules", .func = l_modules },
        .{ .name = "module", .func = l_module },
        .{ .name = "waitModule", .func = l_wait_module },
        .{ .name = "syscallNr", .func = l_syscall_nr },
        .{ .name = "syscallName", .func = l_syscall_name },
        .{ .name = "hidePath", .func = l_hide_path },
        .{ .name = "unhidePath", .func = l_unhide_path },
        .{ .name = "redirectPath", .func = l_redirect_path },
        .{ .name = "unredirectPath", .func = l_unredirect_path },
        .{ .name = "hideMaps", .func = l_hide_maps },
        .{ .name = "unhideMaps", .func = l_unhide_maps },
        .{ .name = "hideFd", .func = l_hide_fd },
        .{ .name = "unhideFd", .func = l_unhide_fd },
        .{ .name = "spoofUname", .func = l_spoof_uname },
        .{ .name = "hideTracerPid", .func = l_hide_tracer_pid },
        .{ .name = "blockPtrace", .func = l_block_ptrace },
        .{ .name = "blockSelfKill", .func = l_block_self_kill },
        .{ .name = "getPolicies", .func = l_get_policies },
        .{ .name = "traceSyscall", .func = l_trace_syscall },
        .{ .name = "hookSyscall", .func = l_hook_syscall },
        .{ .name = "traceNet", .func = l_trace_net },
        .{ .name = "redirectConnect", .func = l_redirect_connect },
        .{ .name = "pollEvents", .func = l_poll_events },
        .{ .name = "ringStats", .func = l_ring_stats },
        .{ .name = "readMem", .func = l_read_mem },
        .{ .name = "writeMem", .func = l_write_mem },
        .{ .name = "patchBytes", .func = l_kpatch_bytes },
        .{ .name = "patchHex", .func = l_kpatch_hex },
        .{ .name = "nop", .func = l_kpatch_nop },
        .{ .name = "retBool", .func = l_kpatch_ret_bool },
        .{ .name = "retInt", .func = l_kpatch_ret_int },
        .{ .name = "scanMem", .func = l_scan_mem },
        .{ .name = "watchHw", .func = l_watch_hw },
        .{ .name = "watchExit", .func = l_watch_exit },
        .{ .name = "lastExits", .func = l_last_exits },
        .{ .name = "listRules", .func = l_list_rules },
        .{ .name = "clear", .func = l_clear },
    };
    for (funcs) |entry| {
        lua.lua_pushcfunction(L, entry.func);
        lua.lua_setfield(L, t, entry.name);
    }
    return 1;
}

/// 在 package.preload["Kernel"] 中注册 Kernel 模块
pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Kernel", luaopen_kernel);
}

test "kernel_lib proxy ABI sizes and remote ELF helpers" {
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(ProxyGrantReq));
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(ExitWatchReq));
    try std.testing.expectEqual(@as(usize, 48), @sizeOf(ExitRecord));
    try std.testing.expectEqual(@as(usize, 64), @sizeOf(Elf64Ehdr));
    try std.testing.expectEqual(@as(usize, 56), @sizeOf(Elf64Phdr));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(Elf64Dyn));
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(Elf64Sym));

    try std.testing.expectEqual(@as(u32, 0x0f8d491f), memory.elf.gnuHash("malloc"));
    try std.testing.expectEqual(@as(u32, 0x0748a8e3), memory.elf.sysvHash("malloc"));
    try std.testing.expectEqual(@as(u64, 0x70001234), resolveRemoteDynPtr(0x1234, 0x70000000, 0x70000000, 0x70100000));
    try std.testing.expectEqual(@as(u64, 0x70051234), resolveRemoteDynPtr(0x70051234, 0x70000000, 0x70000000, 0x70100000));

    setTargetContext("com.example.demo", 10510, 4321);
    var pkg_buf: [192]u8 = undefined;
    const snap = snapshotTargetPkg(&pkg_buf);
    try std.testing.expectEqualStrings("com.example.demo", snap.pkg);
    try std.testing.expectEqual(@as(u32, 10510), snap.uid);
    try std.testing.expectEqual(@as(i32, 4321), snap.pid);
    try std.testing.expectEqual(@as(i32, 4321), getDefaultTargetPid());
    clearTargetContext();
    try std.testing.expectEqual(@as(i32, 0), getDefaultTargetPid());
}
