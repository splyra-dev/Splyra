const std = @import("std");
const lua = @import("../head/luajit.zig");
const lsp = @import("../head/lsposed.zig");
const bionic = @import("../head/bionic.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const module_registry = @import("../runtime/module_registry.zig");
const hook_manager = @import("../runtime/hook_manager.zig");
const hook_trampoline = @import("../runtime/hook_trampoline.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");
const memory_lib = @import("memory_lib.zig");
const log_lib = @import("log_lib.zig");

const TAG: [*:0]const u8 = "ZIG";
const HOOK_MT_NAME: [*:0]const u8 = "Splyra.NativeHook";

fn pushModuleAdapter(L: ?*lua.lua_State, query: []const u8, handle: ?*anyopaque) bool {
    return memory_lib.pushModuleForOnLoad(L, query, handle);
}

fn attachMethodToMetatable(L: ?*lua.lua_State, mt_name: [*:0]const u8, method_name: [*:0]const u8, func: lua.lua_CFunction) void {
    _ = lua.luaL_getmetatable(L, mt_name);
    if (lua.lua_istable(L, -1)) {
        lua.lua_getfield(L, -1, "__index");
        if (lua.lua_istable(L, -1)) {
            lua.lua_pushcfunction(L, func);
            lua.lua_setfield(L, -2, method_name);
        }
        lua.lua_pop(L, 1);
    }
    lua.lua_pop(L, 1);
}

/// 注册 require("Native") 模块（已合并 Memory 相关能力）
pub fn register(L: ?*lua.lua_State) void {
    hook_manager.push_module_fn = pushModuleAdapter;
    helpers.preloadModule(L, "Native", luaopen_native);
}

/// [-0, +1, -] 标准 Lua 模块加载入口：创建 Native 表并留在栈顶返回
pub fn luaopen_native(L: ?*lua.lua_State) callconv(.c) c_int {
    ensureHookMetatable(L);

    lua.lua_createtable(L, 0, 48);
    const t_idx = lua.lua_gettop(L);
    lua.lua_pushnumber(L, 0.5);
    lua.lua_setfield(L, t_idx, "VERSION");
    lua.lua_pushcfunction(L, l_hook);
    lua.lua_setfield(L, t_idx, "hook");
    lua.lua_pushcfunction(L, l_call);
    lua.lua_setfield(L, t_idx, "call");
    lua.lua_pushcfunction(L, l_fn);
    lua.lua_setfield(L, t_idx, "fn");
    lua.lua_pushcfunction(L, l_symbol);
    lua.lua_setfield(L, t_idx, "symbol");
    lua.lua_pushcfunction(L, l_symbol);
    lua.lua_setfield(L, t_idx, "dlsym");
    lua.lua_pushcfunction(L, l_dlopen);
    lua.lua_setfield(L, t_idx, "dlopen");
    lua.lua_pushcfunction(L, l_on_load);
    lua.lua_setfield(L, t_idx, "onLoad");

    // 合并 KittyMemory / ELF / 指针 / 扫描 / 补丁 / Module 能力到 Native 表
    memory_lib.registerIntoTable(L, t_idx);

    // 为 Ptr 和 Module 对象挂载 :hook / :call / :fn / :hex 方法
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "hook", l_hook);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "call", l_call);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "fn", l_fn);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "hex", log_lib.l_hex);
    attachMethodToMetatable(L, helpers.MODULE_MT_NAME, "hook", l_mod_hook);
    attachMethodToMetatable(L, helpers.MODULE_MT_NAME, "call", l_mod_call);
    attachMethodToMetatable(L, helpers.MODULE_MT_NAME, "fn", l_mod_fn);
    return 1;
}

/// [-2..3, +0, e] Lua 调用: Native.onLoad("liba0x9.so", function(mod) ... end, [immediate=true])
fn l_on_load(L: ?*lua.lua_State) callconv(.c) c_int {
    var len: usize = 0;
    const pat_ptr = lua.luaL_checklstring(L, 1, &len);
    const pat = pat_ptr[0..len];
    lua.luaL_checktype(L, 2, lua.LUA_TFUNCTION);

    const immediate = if (lua.lua_gettop(L) >= 3 and !lua.lua_isnil(L, 3))
        lua.lua_toboolean(L, 3) != 0
    else
        true;

    hook_manager.registerOnLoad(L, pat, 2) catch |err| switch (err) {
        error.InvalidPatternLength => return lua.luaL_error(L, "arg #1 (so pattern) length must be 1..128"),
        error.TooManyListeners => return lua.luaL_error(L, "too many Native.onLoad listeners (max 32)"),
    };

    // 若目标 SO 已加载（如热重载或 REPL 附着场景），立即触发一次回调
    if (immediate and memory_lib.pushModuleByQuery(L, pat)) {
        const is_libc = std.mem.endsWith(u8, pat, "/libc.so") or
            std.mem.eql(u8, pat, "libc.so") or
            std.mem.indexOf(u8, pat, "libc.so") != null;
        const prev_libc = if (is_libc) hook_manager.setInLibcOnLoad(true) else false;
        defer if (is_libc) {
            _ = hook_manager.setInLibcOnLoad(prev_libc);
        };

        lua.lua_pushvalue(L, 2); // fn
        lua.lua_insert(L, -2); // [fn, mod]
        if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
            var err_len: usize = 0;
            const err_ptr = lua.lua_tolstring(L, -1, &err_len);
            const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
            log.e(TAG, "Native.onLoad immediate callback error ({s}): {s}", .{ pat, err });
            lua.lua_pop(L, 1);
        }
    }
    return 0;
}

/// [-2, +1, e] Lua 调用: Native.symbol(handle | "libxxx.so" | nil, "symbol") -> Ptr
fn l_symbol(L: ?*lua.lua_State) callconv(.c) c_int {
    var slen: usize = 0;
    const csymbol = lua.luaL_checklstring(L, 2, &slen);
    const symbol_cstr: [*:0]const u8 = @ptrCast(csymbol);

    var mod_name: ?[]const u8 = null;
    var handle: ?*anyopaque = null;
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING) {
        var mlen: usize = 0;
        const mptr = lua.luaL_checklstring(L, 1, &mlen);
        mod_name = mptr[0..mlen];
    } else if (!lua.lua_isnoneornil(L, 1)) {
        handle = lua.lua_touserdata(L, 1);
    }

    const addr = helpers.resolveSymbolAddress(mod_name, handle, csymbol[0..slen], symbol_cstr) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, addr);
}

/// [-1..2, +1, e] Lua 调用: Native.dlopen("libxxx.so", [noload=true])
fn l_dlopen(L: ?*lua.lua_State) callconv(.c) c_int {
    const filename: ?[*:0]const u8 = if (lua.lua_isnoneornil(L, 1))
        null
    else
        @ptrCast(lua.luaL_checklstring(L, 1, null));

    if (filename) |fname| {
        if (module_registry.findCachedHandle(std.mem.span(fname))) |cached_handle| {
            lua.lua_pushlightuserdata(L, cached_handle);
            return 1;
        }
    }

    const noload = if (lua.lua_gettop(L) >= 2) lua.lua_toboolean(L, 2) != 0 else true;
    const flags: c_int = if (noload) (bionic.RTLD_NOLOAD | bionic.RTLD_NOW) else bionic.RTLD_NOW;
    const handle = bionic.dlopen(filename, flags) orelse {
        if (bionic.dlerror()) |err| {
            log.d(TAG, "dlopen failed: {s}", .{err});
        }
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlightuserdata(L, handle);
    return 1;
}

// ==================== Hook 句柄与防递归转发 ====================

const HookHandle = struct {
    target: ?*anyopaque = null,
    entry_ptr: ?*const anyopaque = null,
    slot_idx: ?usize = null,
    ctx_ref: c_int = lua.LUA_NOREF,
    soft_disabled: bool = false,
    enabled: bool = false,
    unhooked: bool = false,
};

fn isLibcTarget(target_addr: usize) bool {
    if (hook_manager.isInLibcOnLoad()) return true;
    if (memory.maps.findMapByAddress(target_addr)) |m| {
        const p = m.pathname();
        if (std.mem.endsWith(u8, p, "/libc.so") or std.mem.eql(u8, p, "libc.so")) {
            return true;
        }
    }
    return false;
}

// ctx 表布局（存入 LUA_REGISTRYINDEX 防 GC 回收）：
//   ctx[1] = fake（Lua 回调函数）
//   ctx[2] = orig（ffi.cast(sig, backup_ptr)）
//   ctx[3] = sig（签名字符串，供 enable(true) 重新铸造 orig）
//   ctx[4] = ffi（require("ffi") 模块表）
//   ctx[5] = cdata（ffi.cast(sig, hookProxyWrapper) 回调实体）
//   ctx[6] = soft_disabled（仅当 unhook_func 不可用时的软旁路标志）
// upvalue(1) = ctx 表，upvalue(2) = use_libc_guard (bool)
fn hookProxyWrapper(L: ?*lua.lua_State) callconv(.c) c_int {
    lua_engine.lock();
    defer lua_engine.unlock();

    const args_count = lua.lua_gettop(L);
    const ctx_idx = lua.lua_upvalueindex(1);
    const use_libc_guard = lua.lua_toboolean(L, lua.lua_upvalueindex(2)) != 0;

    lua.lua_rawgeti(L, ctx_idx, 6);
    const soft_disabled = lua.lua_toboolean(L, -1) != 0;
    lua.lua_pop(L, 1);

    // 软禁用，或 libc 防递归守卫命中：跳过 Lua fake 回调，直接调用 orig(...) 返回
    if (soft_disabled or (use_libc_guard and hook_manager.isLibcBypassActive())) {
        lua.lua_rawgeti(L, ctx_idx, 2);
        lua.lua_insert(L, 1);

        if (lua.lua_pcall(L, args_count, lua.LUA_MULTRET, 0) != lua.LUA_OK) {
            var err_len: usize = 0;
            const err_ptr = lua.lua_tolstring(L, -1, &err_len);
            const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
            log.e(TAG, "Lua orig callback error: {s}", .{err});
            lua.lua_pop(L, 1);
            return 0;
        }
        return lua.lua_gettop(L);
    }

    if (use_libc_guard) hook_manager.enterLibcBypass();
    defer if (use_libc_guard) hook_manager.leaveLibcBypass();

    lua.lua_rawgeti(L, ctx_idx, 1);
    lua.lua_insert(L, 1);

    lua.lua_rawgeti(L, ctx_idx, 2);
    lua.lua_insert(L, 2);

    if (lua.lua_pcall(L, args_count + 1, lua.LUA_MULTRET, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.e(TAG, "Lua hook callback error: {s}", .{err});
        lua.lua_pop(L, 1);
        return 0;
    }

    return lua.lua_gettop(L);
}

fn ensureHookMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, HOOK_MT_NAME) != 0) {
        lua.lua_createtable(L, 0, 4);
        const idx_tbl = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_hook_unhook);
        lua.lua_setfield(L, idx_tbl, "unhook");
        lua.lua_pushcfunction(L, l_hook_enable);
        lua.lua_setfield(L, idx_tbl, "enable");
        lua.lua_pushcfunction(L, l_hook_is_enabled);
        lua.lua_setfield(L, idx_tbl, "isEnabled");
        lua.lua_pushcfunction(L, l_hook_is_unhooked);
        lua.lua_setfield(L, idx_tbl, "isUnhooked");
        lua.lua_setfield(L, -2, "__index");
    }
    lua.lua_pop(L, 1);
}

fn checkHookHandle(L: ?*lua.lua_State) ?*HookHandle {
    const raw = lua.luaL_checkudata(L, 1, HOOK_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn setCtxSoftDisabled(L: ?*lua.lua_State, ctx_ref: c_int, disabled: bool) void {
    if (ctx_ref == lua.LUA_NOREF) return;
    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, ctx_ref);
    lua.lua_pushboolean(L, if (disabled) 1 else 0);
    lua.lua_rawseti(L, -2, 6);
    lua.lua_pop(L, 1);
}

fn l_hook_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    const h = checkHookHandle(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    if (h.unhooked) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    if (h.enabled) {
        if (h.slot_idx) |sid| {
            hook_trampoline.setSoftDisabled(sid, true);
        }
        if (lsp.unhook_func) |unhook_fn| {
            if (unhook_fn(h.target) != 0) {
                if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);
                lua.lua_pushboolean(L, 0);
                return 1;
            }
        } else {
            // 若框架未提供 unhook_func，则标记为不可恢复的软旁路
            setCtxSoftDisabled(L, h.ctx_ref, true);
            h.soft_disabled = true;
            h.enabled = false;
            h.unhooked = true;
            lua.lua_pushboolean(L, 1);
            return 1;
        }
    }

    if (h.slot_idx) |sid| {
        hook_trampoline.freeSlot(sid);
        h.slot_idx = null;
    }
    if (h.ctx_ref != lua.LUA_NOREF) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, h.ctx_ref);
        h.ctx_ref = lua.LUA_NOREF;
    }
    h.enabled = false;
    h.soft_disabled = false;
    h.unhooked = true;
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_hook_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const h = checkHookHandle(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };

    // 无参数时返回当前启用状态
    if (lua.lua_gettop(L) < 2 or lua.lua_isnil(L, 2)) {
        lua.lua_pushboolean(L, if (!h.unhooked and h.enabled and !h.soft_disabled) 1 else 0);
        return 1;
    }

    if (h.unhooked) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    const want = lua.lua_toboolean(L, 2) != 0;
    if (!want) {
        if (!h.enabled or h.soft_disabled) {
            lua.lua_pushboolean(L, 1);
            return 1;
        }
        if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, true);
        if (lsp.unhook_func) |unhook_fn| {
            if (unhook_fn(h.target) != 0) {
                if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);
                lua.lua_pushboolean(L, 0);
                return 1;
            }
            h.enabled = false;
        } else {
            setCtxSoftDisabled(L, h.ctx_ref, true);
            h.soft_disabled = true;
            h.enabled = false;
        }
        lua.lua_pushboolean(L, 1);
        return 1;
    }

    // want == true
    if (h.enabled and !h.soft_disabled) {
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (h.soft_disabled) {
        setCtxSoftDisabled(L, h.ctx_ref, false);
        if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);
        h.soft_disabled = false;
        h.enabled = true;
        lua.lua_pushboolean(L, 1);
        return 1;
    }

    const hook_func = lsp.hook_func orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    var local_backup: ?*anyopaque = null;
    const backup_dest: *?*anyopaque = if (h.slot_idx) |sid|
        hook_trampoline.getBackupSlotPtr(sid)
    else
        &local_backup;

    if (hook_func(h.target, h.entry_ptr, backup_dest) != 0 or backup_dest.* == null) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    // 用新返回的 backup_ptr 更新 ctx[2] (orig)
    const base_top = lua.lua_gettop(L);
    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, h.ctx_ref);
    const ctx_idx = lua.lua_gettop(L);
    lua.lua_rawgeti(L, ctx_idx, 4); // ffi
    lua.lua_getfield(L, -1, "cast");
    lua.lua_rawgeti(L, ctx_idx, 3); // sig
    lua.lua_pushlightuserdata(L, backup_dest.*);
    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        lua.lua_settop(L, base_top);
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    lua.lua_rawseti(L, ctx_idx, 2);
    lua.lua_settop(L, base_top);

    if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);
    h.enabled = true;
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_hook_is_enabled(L: ?*lua.lua_State) callconv(.c) c_int {
    const h = checkHookHandle(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (!h.unhooked and h.enabled and !h.soft_disabled) 1 else 0);
    return 1;
}

fn l_hook_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    const h = checkHookHandle(L) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (h.unhooked) 1 else 0);
    return 1;
}

const ResolvedTarget = struct {
    target: *anyopaque,
    next_idx: c_int,
};

fn resolveNativeTarget(L: ?*lua.lua_State) ResolvedTarget {
    if (lua.lua_type(L, 1) == lua.LUA_TSTRING and lua.lua_type(L, 2) == lua.LUA_TSTRING) {
        var s2_len: usize = 0;
        const s2_ptr = lua.lua_tolstring(L, 2, &s2_len);
        const s2 = if (s2_ptr != null) s2_ptr[0..s2_len] else "";
        // C 函数签名总是包含 "("，借此无歧义区分 ("libxxx.so", "sym", sig) 与 (target, sig)
        if (std.mem.indexOfScalar(u8, s2, '(') == null) {
            var s1_len: usize = 0;
            const s1_ptr = lua.luaL_checklstring(L, 1, &s1_len);
            const addr = helpers.resolveSymbolAddress(s1_ptr[0..s1_len], null, s2, @ptrCast(s2_ptr)) orelse {
                _ = lua.luaL_error(L, "symbol '%s' not found in '%s'", @as([*:0]const u8, @ptrCast(s2_ptr)), @as([*:0]const u8, @ptrCast(s1_ptr)));
                unreachable;
            };
            return .{ .target = @ptrFromInt(addr), .next_idx = 3 };
        }
    }

    const target = helpers.toPtr(L, 1) orelse {
        _ = lua.luaL_error(L, "arg #1 (target) must be a valid pointer");
        unreachable;
    };
    return .{ .target = target, .next_idx = 2 };
}

fn resolveModuleTarget(L: ?*lua.lua_State, err_prefix: [*:0]const u8) *anyopaque {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);

    var target: ?*anyopaque = null;
    const t2 = lua.lua_type(L, 2);
    if (t2 == lua.LUA_TSTRING) {
        lua.lua_getfield(L, 1, "symbol");
        lua.lua_pushvalue(L, 1);
        lua.lua_pushvalue(L, 2);
        if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
            _ = lua.luaL_error(L, "%s symbol lookup failed: %s", err_prefix, lua.lua_tolstring(L, -1, null));
            unreachable;
        }
        target = helpers.toPtr(L, -1);
        lua.lua_pop(L, 1);
    } else if (t2 == lua.LUA_TNUMBER) {
        lua.lua_getfield(L, 1, "base");
        const base = helpers.checkAddr(L, -1) orelse 0;
        lua.lua_pop(L, 1);
        if (base != 0) {
            const off: isize = @intCast(lua.luaL_checkinteger(L, 2));
            const addr: usize = if (off >= 0) base +% @as(usize, @intCast(off)) else base -% @as(usize, @intCast(-off));
            target = if (addr != 0) @ptrFromInt(addr) else null;
        }
    } else {
        target = helpers.toPtr(L, 2);
    }

    return target orelse {
        _ = lua.luaL_error(L, "%s target (arg #2) could not be resolved", err_prefix);
        unreachable;
    };
}

/// 将 [sig_idx] + target 铸造为 LuaJIT callable cdata 留在栈顶，调用期间临时避开 libc 递归
fn pushCastCdataFn(L: ?*lua.lua_State, target: *anyopaque, sig_idx: c_int) void {
    _ = lua.luaL_checklstring(L, sig_idx, null);

    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    lua.lua_getglobal(L, "require");
    lua.lua_pushstring(L, "ffi");
    if (lua.lua_pcall(L, 1, 1, 0) != lua.LUA_OK) {
        _ = lua.luaL_error(L, "require('ffi') failed: %s", lua.lua_tolstring(L, -1, null));
        unreachable;
    }

    lua.lua_getfield(L, -1, "cast");
    lua.lua_pushvalue(L, sig_idx);
    lua.lua_pushlightuserdata(L, target);
    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        _ = lua.luaL_error(L, "ffi.cast(sig, addr) failed: %s", lua.lua_tolstring(L, -1, null));
        unreachable;
    }
    lua.lua_remove(L, -2); // 移除 ffi 表，仅留 callable cdata 在栈顶
}

/// 包装可复用 Native 函数：自动将参数中的 Splyra.Ptr 转为 lightuserdata 再转发给 FFI cdata
fn nativeFnInvoker(L: ?*lua.lua_State) callconv(.c) c_int {
    const nargs = lua.lua_gettop(L);
    lua.lua_pushvalue(L, lua.lua_upvalueindex(1));
    lua.lua_insert(L, 1);

    var i: c_int = 2;
    while (i <= nargs + 1) : (i += 1) {
        if (lua.lua_type(L, i) == lua.LUA_TUSERDATA and lua.luaL_testudata(L, i, helpers.PTR_MT_NAME) != null) {
            lua.lua_pushlightuserdata(L, helpers.toPtr(L, i));
            lua.lua_replace(L, i);
        }
    }

    lua.lua_call(L, nargs, lua.LUA_MULTRET);
    return lua.lua_gettop(L);
}

fn callNativeAt(L: ?*lua.lua_State, target: *anyopaque, sig_idx: c_int, first_arg_idx: c_int) c_int {
    const orig_top = lua.lua_gettop(L);
    const call_argc: c_int = if (orig_top >= first_arg_idx) (orig_top - first_arg_idx + 1) else 0;

    pushCastCdataFn(L, target, sig_idx);

    var i: c_int = first_arg_idx;
    while (i <= orig_top) : (i += 1) {
        if (lua.lua_type(L, i) == lua.LUA_TUSERDATA and lua.luaL_testudata(L, i, helpers.PTR_MT_NAME) != null) {
            lua.lua_pushlightuserdata(L, helpers.toPtr(L, i));
        } else {
            lua.lua_pushvalue(L, i);
        }
    }

    lua.lua_call(L, call_argc, lua.LUA_MULTRET);
    return lua.lua_gettop(L) - orig_top;
}

/// Native.call(ptr_or_mod, [sym], sig, ...args) / ptr:call(sig, ...args)
fn l_call(L: ?*lua.lua_State) callconv(.c) c_int {
    const r = resolveNativeTarget(L);
    return callNativeAt(L, r.target, r.next_idx, r.next_idx + 1);
}

/// mod:call(sym_or_off_or_ptr, sig, ...args)
fn l_mod_call(L: ?*lua.lua_State) callconv(.c) c_int {
    const target = resolveModuleTarget(L, "mod:call");
    return callNativeAt(L, target, 3, 4);
}

/// Native.fn(ptr_or_mod, [sym], sig) / ptr:fn(sig) -> 可复用 Lua 函数
fn l_fn(L: ?*lua.lua_State) callconv(.c) c_int {
    const r = resolveNativeTarget(L);
    pushCastCdataFn(L, r.target, r.next_idx);
    lua.lua_pushcclosure(L, nativeFnInvoker, 1);
    return 1;
}

/// mod:fn(sym_or_off_or_ptr, sig) -> 可复用 Lua 函数
fn l_mod_fn(L: ?*lua.lua_State) callconv(.c) c_int {
    const target = resolveModuleTarget(L, "mod:fn");
    pushCastCdataFn(L, target, 3);
    lua.lua_pushcclosure(L, nativeFnInvoker, 1);
    return 1;
}

/// Lua 调用: Native.hook(target, sig, fake, [guard]) | Native.hook("lib.so", "sym", sig, fake, [guard]) | ptr:hook(...)
fn l_hook(L: ?*lua.lua_State) callconv(.c) c_int {
    const r = resolveNativeTarget(L);
    return installHook(L, r.target, r.next_idx, r.next_idx + 1, r.next_idx + 2);
}

/// Lua 调用: mod:hook(offset_or_symbol_or_ptr, sig, fake, [guard_libc]) -> HookHandle
fn l_mod_hook(L: ?*lua.lua_State) callconv(.c) c_int {
    const resolved = resolveModuleTarget(L, "mod:hook");
    return installHook(L, resolved, 3, 4, 5);
}

fn installHook(
    L: ?*lua.lua_State,
    target: *anyopaque,
    sig_idx: c_int,
    fake_idx: c_int,
    guard_idx: c_int,
) c_int {
    _ = lua.luaL_checklstring(L, sig_idx, null);
    lua.luaL_checktype(L, fake_idx, lua.LUA_TFUNCTION);

    const use_libc_guard = if (lua.lua_gettop(L) >= guard_idx and !lua.lua_isnil(L, guard_idx))
        lua.lua_toboolean(L, guard_idx) != 0
    else
        isLibcTarget(@intFromPtr(target));

    const hook_func = lsp.hook_func orelse {
        return lua.luaL_error(L, "lsp.hook_func is not initialized");
    };

    // 安装 Hook 期间临时抑制 libc 触发，防止 ffi.cast 等内部动作撞上已存在的 libc Hook
    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    // 拿到 ffi 模块
    lua.lua_getglobal(L, "require");
    lua.lua_pushstring(L, "ffi");
    if (lua.lua_pcall(L, 1, 1, 0) != lua.LUA_OK) {
        return lua.luaL_error(L, "require('ffi') failed: %s", lua.lua_tolstring(L, -1, null));
    }
    const ffi_idx = lua.lua_gettop(L);

    lua.lua_createtable(L, 6, 0);
    const ctx_idx = lua.lua_gettop(L);
    lua.lua_pushvalue(L, fake_idx);
    lua.lua_rawseti(L, ctx_idx, 1); // ctx[1] = fake
    lua.lua_pushvalue(L, sig_idx);
    lua.lua_rawseti(L, ctx_idx, 3); // ctx[3] = sig
    lua.lua_pushvalue(L, ffi_idx);
    lua.lua_rawseti(L, ctx_idx, 4); // ctx[4] = ffi
    lua.lua_pushboolean(L, 0);
    lua.lua_rawseti(L, ctx_idx, 6); // ctx[6] = soft_disabled

    // 生成 C 函数回调: ffi.cast(sig, hookProxyWrapper)
    // 注意：ARM64/x86_64 Android 由 hook_trampoline 在进入 LuaJIT 前加锁与做 libc 防递归，
    // 仅在 32 位回退或槽位用尽时才由 hookProxyWrapper 自行处理 libc 守卫。
    const will_try_trampoline = hook_trampoline.use_trampoline;
    lua.lua_getfield(L, ffi_idx, "cast");
    lua.lua_pushvalue(L, sig_idx);
    lua.lua_pushvalue(L, ctx_idx);
    lua.lua_pushboolean(L, if (use_libc_guard and !will_try_trampoline) 1 else 0);
    lua.lua_pushcclosure(L, hookProxyWrapper, 2);
    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        return lua.luaL_error(L, "ffi.cast(sig, fake) failed: %s", lua.lua_tolstring(L, -1, null));
    }
    const cdata_idx = lua.lua_gettop(L);
    lua.lua_pushvalue(L, cdata_idx);
    lua.lua_rawseti(L, ctx_idx, 5); // ctx[5] = cdata 保活

    const fake_ptr = helpers.toPtr(L, cdata_idx) orelse {
        return lua.luaL_error(L, "ffi.cast callback pointer is null");
    };

    var slot_idx: ?usize = null;
    var entry_ptr: ?*const anyopaque = fake_ptr;
    var local_backup: ?*anyopaque = null;
    var backup_dest: *?*anyopaque = &local_backup;

    if (will_try_trampoline) {
        if (hook_trampoline.allocSlot(fake_ptr, use_libc_guard)) |sid| {
            if (hook_trampoline.getStubPtr(sid)) |stub| {
                slot_idx = sid;
                entry_ptr = stub;
                backup_dest = hook_trampoline.getBackupSlotPtr(sid);
            } else {
                hook_trampoline.freeSlot(sid);
            }
        }
    }

    const res = hook_func(target, entry_ptr, backup_dest);
    if (res != 0 or backup_dest.* == null) {
        if (slot_idx) |sid| hook_trampoline.freeSlot(sid);
        return lua.luaL_error(L, "lsp.hook_func failed with code: %d", res);
    }

    // 将 orig 函数指针 cast 为对应签名并放入 ctx[2]
    lua.lua_getfield(L, ffi_idx, "cast");
    lua.lua_pushvalue(L, sig_idx);
    lua.lua_pushlightuserdata(L, backup_dest.*);
    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        if (lsp.unhook_func) |unhook_fn| {
            _ = unhook_fn(target);
        }
        if (slot_idx) |sid| hook_trampoline.freeSlot(sid);
        return lua.luaL_error(L, "ffi.cast(sig, orig) failed: %s", lua.lua_tolstring(L, -1, null));
    }
    lua.lua_rawseti(L, ctx_idx, 2);

    // 把 ctx 存入注册表保活，直到显式调用 :unhook() 才释放
    lua.lua_pushvalue(L, ctx_idx);
    const ctx_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);

    const raw_ud = lua.lua_newuserdata(L, @sizeOf(HookHandle)) orelse {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, ctx_ref);
        if (slot_idx) |sid| hook_trampoline.freeSlot(sid);
        return lua.luaL_error(L, "out of memory allocating HookHandle");
    };
    const handle: *HookHandle = @ptrCast(@alignCast(raw_ud));
    handle.* = .{
        .target = target,
        .entry_ptr = entry_ptr,
        .slot_idx = slot_idx,
        .ctx_ref = ctx_ref,
        .soft_disabled = false,
        .enabled = true,
        .unhooked = false,
    };

    // ctx[2] 和 ctx_ref 全部就绪后，再放开跳板允许其他线程进入 Lua 回调
    if (slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);

    _ = lua.luaL_getmetatable(L, HOOK_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    return 1;
}
