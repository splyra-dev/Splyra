//! require("Kernel") 模块：通过私有 prctl + Session Token 与常驻 splyra_bridge.kpm 内核模块通信
const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const sync = @import("../core/sync.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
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
const CMD_SC_RULE_DEL: usize = 13;
const CMD_POLL_EVENTS: usize = 14;
const CMD_RING_STATS: usize = 15;

const CMD_ADMIN_STATUS: usize = 0x100;
const CMD_ADMIN_GRANT: usize = 0x101;
const CMD_ADMIN_REVOKE: usize = 0x102;
const CMD_ADMIN_CLEAR_ALL: usize = 0x103;

const POLICY_ENABLE_BIT: usize = 0x100;
const POLICY_HIDE_TRACER_PID: usize = 1 << 0;
const POLICY_BLOCK_PTRACE: usize = 1 << 1;
const POLICY_BLOCK_SELF_KILL: usize = 1 << 2;
const POLICY_BLOCK_EXIT_GRP: usize = 1 << 3;

const SC_FLAG_TRACE: u32 = 1 << 0;
const SC_FLAG_SKIP: u32 = 1 << 1;
const SC_FLAG_SET_RET: u32 = 1 << 2;
const SC_FLAG_MATCH_STR: u32 = 1 << 4;
const SC_FLAG_MATCH_ARG: u32 = 1 << 5;

const EV_FLAG_SKIPPED: u32 = 1 << 0;
const EV_FLAG_HAS_RET: u32 = 1 << 1;

const MAX_PATTERN_LEN: usize = 63;
const MAX_REDIRECT_TO_LEN: usize = 191;
const MAX_OUT_LEN: usize = 512;
const MAX_CALLBACKS: usize = 64;
const MAX_POLL_BATCH: usize = 16;

pub const ScRuleReq = extern struct {
    nr: u32 = 0,
    flags: u32 = 0,
    str_arg_idx: i32 = -1,
    match_arg_idx: i32 = -1,
    match_arg_val: u64 = 0,
    ret_val: i64 = 0,
    match_str: [64]u8 = @splat(0),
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
    str_arg_idx: i32 = -1,
    flags: u32 = 0,
    str: [96]u8 = @splat(0),
};

pub const RingStats = extern struct {
    dropped: u64 = 0,
    pending: u32 = 0,
    capacity: u32 = 0,
};

comptime {
    if (@sizeOf(ScRuleReq) != 96) @compileError("ScRuleReq ABI size mismatch");
    if (@sizeOf(KernelEvent) != 200) @compileError("KernelEvent ABI size mismatch");
    if (@sizeOf(RingStats) != 16) @compileError("RingStats ABI size mismatch");
    if (@offsetOf(KernelEvent, "args") != 40) @compileError("KernelEvent args offset mismatch");
    if (@offsetOf(KernelEvent, "str") != 104) @compileError("KernelEvent str offset mismatch");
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

fn pushEventTable(L: ?*lua.lua_State, ev: *const KernelEvent) void {
    lua.lua_createtable(L, 0, 14);
    const t = lua.lua_gettop(L);

    lua.lua_pushnumber(L, @floatFromInt(ev.seq));
    lua.lua_setfield(L, t, "seq");
    lua.lua_pushnumber(L, @floatFromInt(ev.ts_ns));
    lua.lua_setfield(L, t, "tsNs");
    lua.lua_pushinteger(L, @intCast(ev.rule_id));
    lua.lua_setfield(L, t, "ruleId");
    lua.lua_pushstring(L, if (ev.kind == 2) "hook" else "trace");
    lua.lua_setfield(L, t, "kind");
    lua.lua_pushinteger(L, @intCast(ev.nr));
    lua.lua_setfield(L, t, "nr");
    if (findSyscallByNr(ev.nr)) |def| {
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

    const str_slice = std.mem.sliceTo(&ev.str, 0);
    if (str_slice.len > 0) {
        lua.lua_pushlstring(L, str_slice.ptr, str_slice.len);
    } else {
        lua.lua_pushnil(L);
    }
    lua.lua_setfield(L, t, "str");
}

fn kernelPollerThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    var batch: [MAX_POLL_BATCH]KernelEvent = undefined;
    while (true) {
        if (g_active_cb_count.load(.acquire) == 0 or g_session_token == 0) {
            sleepMs(30);
            continue;
        }
        const cnt = switch (callBridgePrctlRaw(CMD_POLL_EVENTS, MAX_POLL_BATCH, @intFromPtr(&batch))) {
            .ok => |n| @min(n, MAX_POLL_BATCH),
            .err => 0,
        };
        if (cnt == 0) {
            sleepMs(10);
            continue;
        }

        lua_engine.lock();
        if (lua_engine.getState()) |L| {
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
                    log.e(TAG, "traceSyscall callback error: {s}", .{emsg});
                    lua.lua_pop(L, 1);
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

pub fn adminRevoke(target_uid: u32) bool {
    return callAdminPrctl(CMD_ADMIN_REVOKE, @as(usize, target_uid), 0, null) != null;
}

pub fn adminClearAll() bool {
    return callAdminPrctl(CMD_ADMIN_CLEAR_ALL, 0, 0, null) != null;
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

fn pushRuleHandleCommon(
    L: ?*lua.lua_State,
    primary_key: [*:0]const u8,
    primary_val: []const u8,
    secondary_key: ?[*:0]const u8,
    secondary_val: []const u8,
    slot: usize,
    unhook_fn: lua.lua_CFunction,
    session_kind: [*:0]const u8,
) c_int {
    lua.lua_createtable(L, 0, 7);
    const h = lua.lua_gettop(L);
    lua.lua_pushlstring(L, primary_val.ptr, primary_val.len);
    lua.lua_setfield(L, h, primary_key);
    if (secondary_key) |sk| {
        lua.lua_pushlstring(L, secondary_val.ptr, secondary_val.len);
        lua.lua_setfield(L, h, sk);
    }
    lua.lua_pushinteger(L, @intCast(slot));
    lua.lua_setfield(L, h, "slot");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushcfunction(L, unhook_fn);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, unhook_fn);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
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

fn checkAndUnmarkHandle(L: ?*lua.lua_State) bool {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "_unhooked");
    const already = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);
    return already;
}

fn l_hide_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = readStringFieldZ(L, 1, "pattern", MAX_PATTERN_LEN, &pat_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_HIDE_DEL, pat_z, null)) {
        .ok => |cnt| {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_unhooked");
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

/// Kernel.hidePath(pattern) -> RuleHandle | (nil, err)
fn l_hide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = checkPatternBuf(L, 1, &pat_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "pattern must be 1..63 non-NUL bytes");
        return 2;
    };
    const pat_slice = std.mem.span(pat_z);
    switch (callBridgePrctl(CMD_HIDE_ADD, pat_z, null)) {
        .ok => |slot| return pushRuleHandleCommon(
            L,
            "pattern",
            pat_slice,
            null,
            "",
            slot,
            l_hide_rule_unhook,
            "kernel_hide",
        ),
        .err => |msg| {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, msg);
            return 2;
        },
    }
}

/// Kernel.unhidePath(pattern) -> count | (nil, err)
fn l_unhide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var pat_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const pat_z = checkPatternBuf(L, 1, &pat_buf) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "pattern must be 1..63 non-NUL bytes");
        return 2;
    };
    switch (callBridgePrctl(CMD_HIDE_DEL, pat_z, null)) {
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

fn l_redirect_rule_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkAndUnmarkHandle(L)) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var from_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
    const from_z = readStringFieldZ(L, 1, "from", MAX_PATTERN_LEN, &from_buf) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    switch (callBridgePrctl(CMD_REDIRECT_DEL, from_z, null)) {
        .ok => |cnt| {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_unhooked");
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

    switch (callBridgePrctl(CMD_REDIRECT_ADD, combined_z, null)) {
        .ok => |slot| return pushRuleHandleCommon(
            L,
            "from",
            from_slice,
            "to",
            to_slice,
            slot,
            l_redirect_rule_unhook,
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
        lua.lua_pushboolean(L, 1);
        lua.lua_setfield(L, 1, "_unhooked");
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
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_unhooked");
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

/// Kernel.hideMaps(keywordOrList) -> MapsHandle | (nil, err)
fn l_hide_maps(L: ?*lua.lua_State) callconv(.c) c_int {
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var kw_buf: [MAX_PATTERN_LEN + 1]u8 = undefined;
        const kw_z = checkPatternBuf(L, 1, &kw_buf) orelse {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "keyword must be 1..63 non-NUL bytes");
            return 2;
        };
        const kw_slice = std.mem.span(kw_z);
        switch (callBridgePrctl(CMD_MAPS_ADD, kw_z, null)) {
            .ok => |slot| return pushRuleHandleCommon(
                L,
                "keyword",
                kw_slice,
                null,
                "",
                slot,
                l_maps_rule_unhook,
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

        lua.lua_createtable(L, 0, 5);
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
            switch (callBridgePrctl(CMD_MAPS_ADD, kw_z, null)) {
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
        lua.lua_pushboolean(L, 0);
        lua.lua_setfield(L, h, "_unhooked");
        lua.lua_pushcfunction(L, l_maps_rule_unhook);
        lua.lua_setfield(L, h, "unhook");
        lua.lua_pushcfunction(L, l_maps_rule_unhook);
        lua.lua_setfield(L, h, "remove");
        lua.lua_pushcfunction(L, l_rule_is_unhooked);
        lua.lua_setfield(L, h, "isUnhooked");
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
    lua.lua_getfield(L, 1, "_bits");
    const bits: usize = @intCast(@max(0, lua.lua_tointeger(L, -1)));
    lua.lua_pop(L, 1);
    if (bits == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, 0)) {
        .ok => {
            lua.lua_pushboolean(L, 1);
            lua.lua_setfield(L, 1, "_unhooked");
            lua.lua_pushboolean(L, 1);
            return 1;
        },
        .err => {
            lua.lua_pushboolean(L, 0);
            return 1;
        },
    }
}

fn registerPolicyCleanup(L: ?*lua.lua_State, bits: usize, label: []const u8) void {
    lua.lua_createtable(L, 0, 3);
    const h = lua.lua_gettop(L);
    lua.lua_pushinteger(L, @intCast(bits));
    lua.lua_setfield(L, h, "_bits");
    lua.lua_pushboolean(L, 0);
    lua.lua_setfield(L, h, "_unhooked");
    lua.lua_pushcfunction(L, l_policy_unhook);
    lua.lua_setfield(L, h, "unhook");
    helpers.registerSessionResource(L, "kernel_policy", h, label);
    lua.lua_pop(L, 1);
}

fn setSinglePolicy(L: ?*lua.lua_State, bits: usize, label: []const u8) c_int {
    const enabled = if (lua.lua_isnoneornil(L, 1)) true else (lua.lua_toboolean(L, 1) != 0);
    const opt: usize = if (enabled) POLICY_ENABLE_BIT else 0;
    switch (callBridgePrctlRaw(CMD_POLICY_SET, bits, opt)) {
        .ok => {
            if (enabled) {
                registerPolicyCleanup(L, bits, label);
            }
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

/// Kernel.hideTracerPid([enabled]) -> boolean | (false, err)
fn l_hide_tracer_pid(L: ?*lua.lua_State) callconv(.c) c_int {
    return setSinglePolicy(L, POLICY_HIDE_TRACER_PID, "hideTracerPid");
}

/// Kernel.blockPtrace([enabled]) -> boolean | (false, err)
fn l_block_ptrace(L: ?*lua.lua_State) callconv(.c) c_int {
    return setSinglePolicy(L, POLICY_BLOCK_PTRACE, "blockPtrace");
}

/// Kernel.blockSelfKill([enabled], [opts]) -> boolean | (false, err)
fn l_block_self_kill(L: ?*lua.lua_State) callconv(.c) c_int {
    const enabled = if (lua.lua_isnoneornil(L, 1)) true else (lua.lua_toboolean(L, 1) != 0);
    var block_exit_grp: ?bool = null;
    if (lua.lua_type(L, 2) == lua.LUA_TTABLE) {
        lua.lua_getfield(L, 2, "blockExitGroup");
        if (!lua.lua_isnil(L, -1)) {
            block_exit_grp = lua.lua_toboolean(L, -1) != 0;
        }
        lua.lua_pop(L, 1);
    }

    if (!enabled) {
        switch (callBridgePrctlRaw(CMD_POLICY_SET, POLICY_BLOCK_SELF_KILL | POLICY_BLOCK_EXIT_GRP, 0)) {
            .ok => {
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

    var enable_bits: usize = POLICY_BLOCK_SELF_KILL;
    if (block_exit_grp == true) {
        enable_bits |= POLICY_BLOCK_EXIT_GRP;
    }

    switch (callBridgePrctlRaw(CMD_POLICY_SET, enable_bits, POLICY_ENABLE_BIT)) {
        .ok => {
            if (block_exit_grp == false) {
                _ = callBridgePrctlRaw(CMD_POLICY_SET, POLICY_BLOCK_EXIT_GRP, 0);
            }
            registerPolicyCleanup(L, enable_bits, "blockSelfKill");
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
        lua.lua_pushboolean(L, 1);
        lua.lua_setfield(L, 1, "_unhooked");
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

    lua.lua_pushboolean(L, 1);
    lua.lua_setfield(L, 1, "_unhooked");
    lua.lua_pushboolean(L, if (removed_any) 1 else 0);
    return 1;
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

    lua.lua_createtable(L, 0, 6);
    const h = lua.lua_gettop(L);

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
    lua.lua_pushcfunction(L, l_sc_rule_unhook);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, l_sc_rule_unhook);
    lua.lua_setfield(L, h, "remove");
    lua.lua_pushcfunction(L, l_rule_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
    helpers.registerSessionResource(L, "kernel_trace", h, "traceSyscall");
    return 1;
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

    var req: ScRuleReq = .{
        .nr = parsed.nr,
        .flags = 0,
        .str_arg_idx = parsed.def_str_arg,
        .match_arg_idx = -1,
    };

    if (parseFilterOpts(L, 2, &req)) |err_msg| {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, err_msg);
        return 2;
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

    if ((req.flags & (SC_FLAG_TRACE | SC_FLAG_SKIP | SC_FLAG_SET_RET)) == 0) {
        lua.lua_pop(L, 1);
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "hookSyscall requires at least one of skip, ret/setRet, trace, or onMatch");
        return 2;
    }

    switch (callBridgePrctlRaw(CMD_SC_RULE_ADD, @intFromPtr(&req), 0)) {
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

            lua.lua_createtable(L, 0, 7);
            const h = lua.lua_gettop(L);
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
            lua.lua_pushcfunction(L, l_sc_rule_unhook);
            lua.lua_setfield(L, h, "unhook");
            lua.lua_pushcfunction(L, l_sc_rule_unhook);
            lua.lua_setfield(L, h, "remove");
            lua.lua_pushcfunction(L, l_rule_is_unhooked);
            lua.lua_setfield(L, h, "isUnhooked");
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

/// Kernel.pollEvents([maxCount]) -> Event[] | (nil, err)
fn l_poll_events(L: ?*lua.lua_State) callconv(.c) c_int {
    const req_max: usize = blk: {
        if (lua.lua_isnoneornil(L, 1))
            break :blk MAX_POLL_BATCH;
        if (lua.lua_type(L, 1) != lua.LUA_TNUMBER) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "maxCount must be an integer between 1 and 16");
            return 2;
        }
        const num = lua.lua_tonumber(L, 1);
        if (!std.math.isFinite(num) or @trunc(num) != num or
            num < 1.0 or num > @as(f64, @floatFromInt(MAX_POLL_BATCH)))
        {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "maxCount must be an integer between 1 and 16");
            return 2;
        }
        break :blk @intFromFloat(num);
    };

    var batch: [MAX_POLL_BATCH]KernelEvent = undefined;
    switch (callBridgePrctlRaw(CMD_POLL_EVENTS, req_max, @intFromPtr(&batch))) {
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

/// Kernel.clear() -> count | (nil, err)
fn l_clear(L: ?*lua.lua_State) callconv(.c) c_int {
    switch (callBridgePrctl(CMD_CLEAR, null, null)) {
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
    lua.lua_createtable(L, 0, 23);
    const t = lua.lua_gettop(L);

    const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
    const funcs = [_]Reg{
        .{ .name = "setToken", .func = l_set_token },
        .{ .name = "getToken", .func = l_get_token },
        .{ .name = "isAvailable", .func = l_is_available },
        .{ .name = "ping", .func = l_ping },
        .{ .name = "syscallNr", .func = l_syscall_nr },
        .{ .name = "syscallName", .func = l_syscall_name },
        .{ .name = "hidePath", .func = l_hide_path },
        .{ .name = "unhidePath", .func = l_unhide_path },
        .{ .name = "redirectPath", .func = l_redirect_path },
        .{ .name = "unredirectPath", .func = l_unredirect_path },
        .{ .name = "hideMaps", .func = l_hide_maps },
        .{ .name = "unhideMaps", .func = l_unhide_maps },
        .{ .name = "hideTracerPid", .func = l_hide_tracer_pid },
        .{ .name = "blockPtrace", .func = l_block_ptrace },
        .{ .name = "blockSelfKill", .func = l_block_self_kill },
        .{ .name = "getPolicies", .func = l_get_policies },
        .{ .name = "traceSyscall", .func = l_trace_syscall },
        .{ .name = "hookSyscall", .func = l_hook_syscall },
        .{ .name = "pollEvents", .func = l_poll_events },
        .{ .name = "ringStats", .func = l_ring_stats },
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
