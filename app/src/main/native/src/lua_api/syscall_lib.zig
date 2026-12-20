//! require("Syscall") 模块：基于 seccomp-bpf + SIGSYS 的纯用户态轻量系统调用拦截引擎
//! - 支持免 Root / 非 KPM 环境拦截内联 `svc #0`
//! - 支持零 Lua VM 开销的声明式快速规则（match / strArg / matchArg / skip / ret）
//! - 支持 Lua 回调函数（ctx:nr / arg / argStr / setArg / pc / lr / sp / proceed）
const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const hook_manager = @import("../runtime/hook_manager.zig");
const seccomp = @import("../runtime/seccomp_syscall.zig");
const helpers = @import("helpers.zig");

const TAG: [*:0]const u8 = "Splyra";
const HANDLE_MT_NAME: [*:0]const u8 = "Splyra.SyscallHandle";
const CTX_MT_NAME: [*:0]const u8 = "Splyra.SyscallCtx";
const MAX_COMPOSITE_SLOTS: usize = 6;

const SyscallHandleUd = struct {
    slot_cnt: u8,
    slots: [MAX_COMPOSITE_SLOTS]u8,
    unhooked: bool,
};

const SyscallCtxUd = struct {
    ctx: ?*seccomp.TrapContext,
};

const SyscallNameEntry = struct {
    name: []const u8,
    nr: u32,
};

const SYSCALL_NAMES = [_]SyscallNameEntry{
    .{ .name = "faccessat", .nr = seccomp.NR_FACCESSAT },
    .{ .name = "openat", .nr = seccomp.NR_OPENAT },
    .{ .name = "close", .nr = seccomp.NR_CLOSE },
    .{ .name = "read", .nr = seccomp.NR_READ },
    .{ .name = "write", .nr = seccomp.NR_WRITE },
    .{ .name = "readlinkat", .nr = seccomp.NR_READLINKAT },
    .{ .name = "newfstatat", .nr = seccomp.NR_NEWFSTATAT },
    .{ .name = "fstatat", .nr = seccomp.NR_NEWFSTATAT },
    .{ .name = "ptrace", .nr = seccomp.NR_PTRACE },
    .{ .name = "kill", .nr = seccomp.NR_KILL },
    .{ .name = "tkill", .nr = seccomp.NR_TKILL },
    .{ .name = "tgkill", .nr = seccomp.NR_TGKILL },
    .{ .name = "uname", .nr = seccomp.NR_UNAME },
    .{ .name = "prctl", .nr = seccomp.NR_PRCTL },
    .{ .name = "socket", .nr = seccomp.NR_SOCKET },
    .{ .name = "connect", .nr = seccomp.NR_CONNECT },
    .{ .name = "sendto", .nr = seccomp.NR_SENDTO },
    .{ .name = "recvfrom", .nr = seccomp.NR_RECVFROM },
    .{ .name = "execve", .nr = seccomp.NR_EXECVE },
    .{ .name = "mmap", .nr = seccomp.NR_MMAP },
    .{ .name = "mprotect", .nr = seccomp.NR_MPROTECT },
    .{ .name = "seccomp", .nr = seccomp.NR_SECCOMP },
    .{ .name = "statx", .nr = seccomp.NR_STATX },
};

fn resolveSyscallNr(L: ?*lua.lua_State, idx: c_int) ?u32 {
    if (lua.lua_isnumber(L, idx) != 0) {
        const v = lua.lua_tointeger(L, idx);
        if (v < 0 or v >= 512) return null;
        return @intCast(v);
    }
    if (lua.lua_isstring(L, idx) != 0) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, idx, &len);
        if (ptr == null or len == 0) return null;
        const name = ptr[0..len];
        for (SYSCALL_NAMES) |entry| {
            if (std.ascii.eqlIgnoreCase(name, entry.name)) return entry.nr;
        }
    }
    return null;
}

// ==================== SyscallCtx (回调上下文) ====================

fn checkCtxUd(L: ?*lua.lua_State) ?*seccomp.TrapContext {
    const raw = lua.luaL_checkudata(L, 1, CTX_MT_NAME) orelse return null;
    const ud: *SyscallCtxUd = @ptrCast(@alignCast(raw));
    return ud.ctx orelse {
        _ = lua.luaL_error(L, "SyscallCtx expired outside callback");
        return null;
    };
}

fn l_ctx_nr(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    lua.lua_pushinteger(L, @intCast(ctx.nr));
    return 1;
}

fn l_ctx_arg(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 6) return lua.luaL_error(L, "arg index out of range (expected 0..5)");
    const val = ctx.args[@intCast(idx)];
    const signed_val: i64 = @bitCast(val);
    lua.lua_pushnumber(L, @floatFromInt(signed_val));
    return 1;
}

fn l_ctx_arg_ptr(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 6) return lua.luaL_error(L, "arg index out of range (expected 0..5)");
    return helpers.pushPtrRaw(L, @intCast(ctx.args[@intCast(idx)]));
}

fn tryPtrVal(L: ?*lua.lua_State, idx: c_int) ?usize {
    const t = lua.lua_type(L, idx);
    if (t == lua.LUA_TLIGHTUSERDATA or t == lua.LUA_TUSERDATA or t == 10) { // 10 = LUA_TCDATA
        if (helpers.toPtr(L, idx)) |p| return @intFromPtr(p);
    }
    return null;
}

fn l_ctx_set_arg(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 6) return lua.luaL_error(L, "arg index out of range (expected 0..5)");
    if (tryPtrVal(L, 3)) |p| {
        ctx.args[@intCast(idx)] = @intCast(p);
    } else if (lua.lua_isnumber(L, 3) != 0) {
        const n: i64 = @intFromFloat(lua.lua_tonumber(L, 3));
        ctx.args[@intCast(idx)] = @bitCast(n);
    } else {
        return lua.luaL_error(L, "usage: ctx:setArg(idx, numberOrPtr)");
    }
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_ctx_arg_str(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 6) return lua.luaL_error(L, "arg index out of range (expected 0..5)");
    var buf: [512]u8 = undefined;
    const s = seccomp.readUserStringSafe(ctx.args[@intCast(idx)], &buf) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_ctx_pc(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    return helpers.pushPtrRaw(L, @intCast(ctx.pc));
}

fn l_ctx_lr(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    return helpers.pushPtrRaw(L, @intCast(ctx.lr));
}

fn l_ctx_sp(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    return helpers.pushPtrRaw(L, @intCast(ctx.sp));
}

fn l_ctx_proceed(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctx = checkCtxUd(L) orelse return 0;
    if (!ctx.proceeded) {
        const saved_depth = lua_engine.unlockAll();
        defer lua_engine.relockAll(saved_depth);
        _ = seccomp.proceedTrapContext(ctx);
    }
    lua.lua_pushnumber(L, @floatFromInt(ctx.result));
    return 1;
}

fn ensureCtxMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, CTX_MT_NAME) != 0) {
        lua.lua_createtable(L, 0, 9);
        const idx = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_ctx_nr);
        lua.lua_setfield(L, idx, "nr");
        lua.lua_pushcfunction(L, l_ctx_arg);
        lua.lua_setfield(L, idx, "arg");
        lua.lua_pushcfunction(L, l_ctx_arg_ptr);
        lua.lua_setfield(L, idx, "argPtr");
        lua.lua_pushcfunction(L, l_ctx_set_arg);
        lua.lua_setfield(L, idx, "setArg");
        lua.lua_pushcfunction(L, l_ctx_arg_str);
        lua.lua_setfield(L, idx, "argStr");
        lua.lua_pushcfunction(L, l_ctx_pc);
        lua.lua_setfield(L, idx, "pc");
        lua.lua_pushcfunction(L, l_ctx_lr);
        lua.lua_setfield(L, idx, "lr");
        lua.lua_pushcfunction(L, l_ctx_sp);
        lua.lua_setfield(L, idx, "sp");
        lua.lua_pushcfunction(L, l_ctx_proceed);
        lua.lua_setfield(L, idx, "proceed");
        lua.lua_setfield(L, -2, "__index");
    }
    lua.lua_pop(L, 1);
}

fn onSyscallLuaDispatch(ctx: *seccomp.TrapContext, cb_ref: c_int) void {
    if (cb_ref == lua.LUA_NOREF) return;

    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;

    const base_top = lua.lua_gettop(L);
    defer lua.lua_settop(L, base_top);

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, cb_ref);
    if (!lua.lua_isfunction(L, -1)) return;

    ensureCtxMetatable(L);
    const raw_ud = lua.lua_newuserdata(L, @sizeOf(SyscallCtxUd)) orelse return;
    const ud: *SyscallCtxUd = @ptrCast(@alignCast(raw_ud));
    ud.* = .{ .ctx = ctx };
    _ = lua.luaL_getmetatable(L, CTX_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    defer ud.ctx = null;

    if (lua.lua_pcall(L, 1, 1, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const err = if (eptr != null and elen > 0) eptr[0..elen] else "unknown";
        log.eThrottled(TAG, "[Syscall.hook] callback error", err);
        return;
    }

    if (lua.lua_isnumber(L, -1) != 0) {
        ctx.result = @intFromFloat(lua.lua_tonumber(L, -1));
        ctx.handled = true;
    }
}

// ==================== SyscallHandle (统一 HookHandle 契约) ====================

fn checkHandleUd(L: ?*lua.lua_State) ?*SyscallHandleUd {
    const raw = lua.luaL_checkudata(L, 1, HANDLE_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn l_handle_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkHandleUd(L) orelse return 0;
    if (ud.unhooked) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    const en = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        lua.lua_toboolean(L, 2) != 0
    else
        true;
    var ok = true;
    for (0..ud.slot_cnt) |i| {
        if (!seccomp.setRuleEnabled(ud.slots[i], en)) ok = false;
    }
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

fn l_handle_is_enabled(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkHandleUd(L) orelse return 0;
    if (ud.unhooked or ud.slot_cnt == 0) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    var en = false;
    for (0..ud.slot_cnt) |i| {
        if (seccomp.isRuleEnabled(ud.slots[i])) {
            en = true;
            break;
        }
    }
    lua.lua_pushboolean(L, if (en) 1 else 0);
    return 1;
}

fn l_handle_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkHandleUd(L) orelse return 0;
    if (ud.unhooked) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    ud.unhooked = true;
    var removed_any = false;
    for (0..ud.slot_cnt) |i| {
        if (seccomp.removeRule(ud.slots[i], L)) removed_any = true;
    }
    lua.lua_pushboolean(L, if (removed_any) 1 else 0);
    return 1;
}

fn l_handle_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkHandleUd(L) orelse return 0;
    if (ud.unhooked) {
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    var all_removed = true;
    for (0..ud.slot_cnt) |i| {
        if (!seccomp.isRuleRemoved(ud.slots[i])) {
            all_removed = false;
            break;
        }
    }
    lua.lua_pushboolean(L, if (all_removed) 1 else 0);
    return 1;
}

fn l_handle_hits(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkHandleUd(L) orelse return 0;
    var total: u64 = 0;
    for (0..ud.slot_cnt) |i| {
        total += seccomp.ruleHits(ud.slots[i]);
    }
    lua.lua_pushnumber(L, @floatFromInt(total));
    return 1;
}

fn ensureHandleMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, HANDLE_MT_NAME) != 0) {
        lua.lua_createtable(L, 0, 7);
        const idx = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_handle_unhook);
        lua.lua_setfield(L, idx, "unhook");
        lua.lua_pushcfunction(L, l_handle_unhook);
        lua.lua_setfield(L, idx, "remove");
        lua.lua_pushcfunction(L, l_handle_enable);
        lua.lua_setfield(L, idx, "enable");
        lua.lua_pushcfunction(L, l_handle_is_enabled);
        lua.lua_setfield(L, idx, "isEnabled");
        lua.lua_pushcfunction(L, l_handle_is_unhooked);
        lua.lua_setfield(L, idx, "isUnhooked");
        lua.lua_pushcfunction(L, l_handle_hits);
        lua.lua_setfield(L, idx, "hits");
        lua.lua_setfield(L, -2, "__index");
    }
    lua.lua_pop(L, 1);
}

fn pushHandleUserdata(L: ?*lua.lua_State, slots: []const usize, label: []const u8) c_int {
    ensureHandleMetatable(L);
    const raw_ud = lua.lua_newuserdata(L, @sizeOf(SyscallHandleUd)) orelse {
        for (slots) |s| _ = seccomp.removeRule(s, L);
        return lua.luaL_error(L, "out of memory allocating SyscallHandle");
    };
    const ud: *SyscallHandleUd = @ptrCast(@alignCast(raw_ud));
    ud.* = .{
        .slot_cnt = @intCast(slots.len),
        .slots = @splat(0),
        .unhooked = false,
    };
    for (slots, 0..) |s, i| ud.slots[i] = @intCast(s);
    _ = lua.luaL_getmetatable(L, HANDLE_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    helpers.registerSessionResource(L, "syscall", -1, label);
    return 1;
}

fn pushSyscallError(L: ?*lua.lua_State, err: seccomp.SyscallError) c_int {
    const msg: [*:0]const u8 = switch (err) {
        error.UnsupportedArch => "Syscall seccomp hook only supports arm64-v8a Android",
        error.InvalidSyscallNr => "invalid or unsupported syscall number (0..511, excluding rt_sigreturn)",
        error.RulePoolFull => "Syscall rule pool full (max 32)",
        error.SigactionFailed => "sigaction(SIGSYS) failed",
        error.SeccompNoNewPrivsFailed => "prctl(PR_SET_NO_NEW_PRIVS) failed",
        error.SeccompFilterFailed => "seccomp(SECCOMP_SET_MODE_FILTER) failed",
    };
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, msg);
    return 2;
}

// ==================== Lua 模块 API ====================

fn l_is_supported(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushboolean(L, if (seccomp.isSupported()) 1 else 0);
    return 1;
}

fn l_tsync_used(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_pushboolean(L, if (seccomp.isSupported() and !seccomp.tsyncFallbackUsed()) 1 else 0);
    return 1;
}

/// Syscall.hook(nrOrName, cbOrOpts, [cb]) -> handle | (nil, err)
fn l_hook(L: ?*lua.lua_State) callconv(.c) c_int {
    const nr = resolveSyscallNr(L, 1) orelse {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "expected syscall number (0..511) or name (e.g. 'openat')");
        return 2;
    };

    var str_arg_idx: i8 = -1;
    var match_arg_idx: i8 = -1;
    var match_arg_val: u64 = 0;
    var match_str: []const u8 = "";
    var skip = true;
    var ret_val: i64 = -2;
    var cb_idx: ?c_int = null;

    const argc = lua.lua_gettop(L);
    if (argc < 2 or lua.lua_isnil(L, 2)) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "usage: Syscall.hook(nrOrName, cbOrOpts, [cb])");
        return 2;
    }

    if (lua.lua_isfunction(L, 2)) {
        cb_idx = 2;
    } else if (lua.lua_istable(L, 2)) {
        lua.lua_getfield(L, 2, "strArg");
        if (lua.lua_isnumber(L, -1) != 0) {
            const v = lua.lua_tointeger(L, -1);
            if (v >= 0 and v < 6) str_arg_idx = @intCast(v);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "match");
        if (lua.lua_isstring(L, -1) != 0) {
            var mlen: usize = 0;
            const mptr = lua.lua_tolstring(L, -1, &mlen);
            if (mptr != null and mlen > 0) {
                match_str = mptr[0..@min(mlen, seccomp.MAX_PATTERN_LEN)];
            }
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "matchArg");
        if (lua.lua_isnumber(L, -1) != 0) {
            const v = lua.lua_tointeger(L, -1);
            if (v >= 0 and v < 6) match_arg_idx = @intCast(v);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "matchVal");
        if (lua.lua_isnumber(L, -1) != 0) {
            const v: i64 = @intFromFloat(lua.lua_tonumber(L, -1));
            match_arg_val = @bitCast(v);
        } else if (tryPtrVal(L, -1)) |p| {
            match_arg_val = @intCast(p);
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "skip");
        if (!lua.lua_isnil(L, -1)) skip = lua.lua_toboolean(L, -1) != 0;
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, 2, "ret");
        if (lua.lua_isnumber(L, -1) != 0) {
            ret_val = @intFromFloat(lua.lua_tonumber(L, -1));
        }
        lua.lua_pop(L, 1);

        if (argc >= 3 and lua.lua_isfunction(L, 3)) {
            cb_idx = 3;
        } else {
            const cb_keys = [_][*:0]const u8{ "callback", "onEnter", "onHit" };
            for (cb_keys) |k| {
                lua.lua_getfield(L, 2, k);
                if (lua.lua_isfunction(L, -1)) {
                    cb_idx = lua.lua_gettop(L);
                    break;
                }
                lua.lua_pop(L, 1);
            }
        }
    } else {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "usage: Syscall.hook(nrOrName, cbOrOpts, [cb])");
        return 2;
    }

    if (match_str.len > 0 and str_arg_idx < 0) {
        str_arg_idx = if (nr == seccomp.NR_EXECVE) @as(i8, 0) else @as(i8, 1);
    }

    var cb_ref: c_int = lua.LUA_NOREF;
    if (cb_idx) |ci| {
        lua.lua_pushvalue(L, ci);
        cb_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    }

    const slot = seccomp.addRule(.{
        .nr = nr,
        .is_lua = cb_ref != lua.LUA_NOREF,
        .skip = skip,
        .str_arg_idx = str_arg_idx,
        .match_str = match_str,
        .match_arg_idx = match_arg_idx,
        .match_arg_val = match_arg_val,
        .ret_val = ret_val,
        .cb_ref = cb_ref,
    }) catch |err| {
        if (cb_ref != lua.LUA_NOREF) lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        return pushSyscallError(L, err);
    };

    var lbuf: [48]u8 = undefined;
    const label = std.fmt.bufPrint(&lbuf, "seccomp:nr={d}", .{nr}) catch "seccomp";
    return pushHandleUserdata(L, &.{slot}, label);
}

/// Syscall.hidePath(pattern, [ret=-2]) -> composite HookHandle | (nil, err)
fn l_hide_path(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const ptr = lua.luaL_checklstring(L, 1, &len);
    if (len == 0 or len > seccomp.MAX_PATTERN_LEN) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "hidePath pattern must be 1..128 bytes");
        return 2;
    }
    const pat = ptr[0..len];
    const ret_val: i64 = if (lua.lua_gettop(L) >= 2 and lua.lua_isnumber(L, 2) != 0)
        @intFromFloat(lua.lua_tonumber(L, 2))
    else
        -2; // -ENOENT

    const path_nrs = [_]u32{
        seccomp.NR_OPENAT,
        seccomp.NR_FACCESSAT,
        seccomp.NR_NEWFSTATAT,
        seccomp.NR_STATX,
        seccomp.NR_READLINKAT,
    };
    var added: [path_nrs.len]usize = undefined;
    var added_cnt: usize = 0;
    for (path_nrs) |nr| {
        const slot = seccomp.addRule(.{
            .nr = nr,
            .is_lua = false,
            .skip = true,
            .str_arg_idx = 1,
            .match_str = pat,
            .ret_val = ret_val,
        }) catch |err| {
            for (0..added_cnt) |i| _ = seccomp.removeRule(added[i], L);
            return pushSyscallError(L, err);
        };
        added[added_cnt] = slot;
        added_cnt += 1;
    }

    var lbuf: [96]u8 = undefined;
    const label = std.fmt.bufPrint(&lbuf, "seccomp:hidePath:{s}", .{pat[0..@min(pat.len, 48)]}) catch "seccomp:hidePath";
    return pushHandleUserdata(L, added[0..added_cnt], label);
}

fn l_hooks(L: ?*lua.lua_State) callconv(.c) c_int {
    var snaps: [seccomp.MAX_RULES]seccomp.RuleSnapshot = undefined;
    const n = seccomp.snapshotActiveRules(&snaps);
    lua.lua_createtable(L, @intCast(n), 0);
    const tbl = lua.lua_gettop(L);
    for (0..n) |i| {
        const s = snaps[i];
        lua.lua_createtable(L, 0, 6);
        const row = lua.lua_gettop(L);
        lua.lua_pushinteger(L, @intCast(s.slot));
        lua.lua_setfield(L, row, "slot");
        lua.lua_pushinteger(L, @intCast(s.nr));
        lua.lua_setfield(L, row, "nr");
        lua.lua_pushboolean(L, if (s.enabled) 1 else 0);
        lua.lua_setfield(L, row, "enabled");
        lua.lua_pushboolean(L, if (s.is_lua) 1 else 0);
        lua.lua_setfield(L, row, "lua");
        lua.lua_pushnumber(L, @floatFromInt(s.hits));
        lua.lua_setfield(L, row, "hits");
        if (s.pattern_len > 0) {
            lua.lua_pushlstring(L, &s.pattern, s.pattern_len);
            lua.lua_setfield(L, row, "match");
        }
        lua.lua_rawseti(L, tbl, @intCast(i + 1));
    }
    return 1;
}

fn l_clear(L: ?*lua.lua_State) callconv(.c) c_int {
    const n = seccomp.clearAllRules(L);
    lua.lua_pushinteger(L, @intCast(n));
    return 1;
}

fn readRawArg(L: ?*lua.lua_State, idx: c_int) usize {
    if (lua.lua_gettop(L) < idx or lua.lua_isnil(L, idx)) return 0;
    if (tryPtrVal(L, idx)) |p| return p;
    if (lua.lua_isnumber(L, idx) != 0) {
        const signed: i64 = @intFromFloat(lua.lua_tonumber(L, idx));
        return @bitCast(@as(isize, @intCast(signed)));
    }
    if (lua.lua_isstring(L, idx) != 0) {
        const ptr = lua.lua_tolstring(L, idx, null);
        return if (ptr != null) @intFromPtr(ptr) else 0;
    }
    return 0;
}

/// Syscall.raw(nrOrName, a0..a5) -> integer (通过白名单跳板直接执行，不触发递归 SIGSYS)
fn l_raw(L: ?*lua.lua_State) callconv(.c) c_int {
    const nr = resolveSyscallNr(L, 1) orelse return lua.luaL_error(L, "usage: Syscall.raw(nrOrName, [a0..a5])");
    const a0 = readRawArg(L, 2);
    const a1 = readRawArg(L, 3);
    const a2 = readRawArg(L, 4);
    const a3 = readRawArg(L, 5);
    const a4 = readRawArg(L, 6);
    const a5 = readRawArg(L, 7);
    const rc = seccomp.splyraRawSyscall6(nr, a0, a1, a2, a3, a4, a5);
    lua.lua_pushnumber(L, @floatFromInt(rc));
    return 1;
}

fn setNrConst(L: ?*lua.lua_State, tbl: c_int, key: [*:0]const u8, val: u32) void {
    lua.lua_pushinteger(L, @intCast(val));
    lua.lua_setfield(L, tbl, key);
}

pub fn luaopen_syscall(L: ?*lua.lua_State) callconv(.c) c_int {
    ensureHandleMetatable(L);
    ensureCtxMetatable(L);

    lua.lua_createtable(L, 0, 28);
    const tbl = lua.lua_gettop(L);

    lua.lua_pushcfunction(L, l_is_supported);
    lua.lua_setfield(L, tbl, "isSupported");
    lua.lua_pushcfunction(L, l_tsync_used);
    lua.lua_setfield(L, tbl, "tsyncUsed");
    lua.lua_pushcfunction(L, l_hook);
    lua.lua_setfield(L, tbl, "hook");
    lua.lua_pushcfunction(L, l_hide_path);
    lua.lua_setfield(L, tbl, "hidePath");
    lua.lua_pushcfunction(L, l_hooks);
    lua.lua_setfield(L, tbl, "hooks");
    lua.lua_pushcfunction(L, l_clear);
    lua.lua_setfield(L, tbl, "clear");
    lua.lua_pushcfunction(L, l_raw);
    lua.lua_setfield(L, tbl, "raw");

    setNrConst(L, tbl, "NR_FACCESSAT", seccomp.NR_FACCESSAT);
    setNrConst(L, tbl, "NR_OPENAT", seccomp.NR_OPENAT);
    setNrConst(L, tbl, "NR_CLOSE", seccomp.NR_CLOSE);
    setNrConst(L, tbl, "NR_READ", seccomp.NR_READ);
    setNrConst(L, tbl, "NR_WRITE", seccomp.NR_WRITE);
    setNrConst(L, tbl, "NR_READLINKAT", seccomp.NR_READLINKAT);
    setNrConst(L, tbl, "NR_NEWFSTATAT", seccomp.NR_NEWFSTATAT);
    setNrConst(L, tbl, "NR_PTRACE", seccomp.NR_PTRACE);
    setNrConst(L, tbl, "NR_KILL", seccomp.NR_KILL);
    setNrConst(L, tbl, "NR_TKILL", seccomp.NR_TKILL);
    setNrConst(L, tbl, "NR_TGKILL", seccomp.NR_TGKILL);
    setNrConst(L, tbl, "NR_UNAME", seccomp.NR_UNAME);
    setNrConst(L, tbl, "NR_PRCTL", seccomp.NR_PRCTL);
    setNrConst(L, tbl, "NR_SOCKET", seccomp.NR_SOCKET);
    setNrConst(L, tbl, "NR_CONNECT", seccomp.NR_CONNECT);
    setNrConst(L, tbl, "NR_SENDTO", seccomp.NR_SENDTO);
    setNrConst(L, tbl, "NR_RECVFROM", seccomp.NR_RECVFROM);
    setNrConst(L, tbl, "NR_EXECVE", seccomp.NR_EXECVE);
    setNrConst(L, tbl, "NR_MMAP", seccomp.NR_MMAP);
    setNrConst(L, tbl, "NR_MPROTECT", seccomp.NR_MPROTECT);
    setNrConst(L, tbl, "NR_STATX", seccomp.NR_STATX);
    return 1;
}

pub fn register(L: ?*lua.lua_State) void {
    seccomp.setLuaDispatchFn(onSyscallLuaDispatch);
    helpers.preloadModule(L, "Syscall", luaopen_syscall);
}
