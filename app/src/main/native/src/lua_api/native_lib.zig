const std = @import("std");
const builtin = @import("builtin");
const lua = @import("../head/luajit.zig");
const lsp = @import("../head/lsposed.zig");
const bionic = @import("../head/bionic.zig");
const jni = @import("../head/jni.zig");
const log = @import("../libs/log.zig");
const lua_engine = @import("../runtime/lua_engine.zig");
const module_registry = @import("../runtime/module_registry.zig");
const hook_manager = @import("../runtime/hook_manager.zig");
const hook_trampoline = @import("../runtime/hook_trampoline.zig");
const attach_trampoline = @import("../runtime/attach_trampoline.zig");
const watchpoint = @import("../runtime/watchpoint.zig");
const arm64_disasm = @import("../core/arm64_disasm.zig");
const memory = @import("../memory/mod.zig");
const helpers = @import("helpers.zig");
const memory_lib = @import("memory_lib.zig");
const log_lib = @import("log_lib.zig");

const TAG: [*:0]const u8 = "Splyra";
const HOOK_MT_NAME: [*:0]const u8 = "Splyra.NativeHook";
const ATTACH_ARGS_MT_NAME: [*:0]const u8 = "Splyra.AttachArgs";
const ATTACH_RETVAL_MT_NAME: [*:0]const u8 = "Splyra.AttachRetval";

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

const WATCH_MT_NAME: [*:0]const u8 = "Splyra.WatchHandle";

/// 注册 require("Native") 模块（已合并 Memory 相关能力）
pub fn register(L: ?*lua.lua_State) void {
    hook_manager.push_module_fn = pushModuleAdapter;
    attach_trampoline.enter_handler_fn = onAttachEnterLua;
    attach_trampoline.leave_handler_fn = onAttachLeaveLua;
    watchpoint.setDispatcherHandler(onWatchDispatchLua);
    helpers.preloadModule(L, "Native", luaopen_native);
}

/// [-0, +1, -] 标准 Lua 模块加载入口：创建 Native 表并留在栈顶返回
pub fn luaopen_native(L: ?*lua.lua_State) callconv(.c) c_int {
    ensureHookMetatable(L);
    ensureAttachMetatables(L);
    ensureWatchMetatable(L);

    lua.lua_createtable(L, 0, 52);
    const t_idx = lua.lua_gettop(L);
    lua.lua_pushcfunction(L, l_hook);
    lua.lua_setfield(L, t_idx, "hook");
    lua.lua_pushcfunction(L, l_spoof_props);
    lua.lua_setfield(L, t_idx, "spoofProps");
    lua.lua_pushcfunction(L, l_attach);
    lua.lua_setfield(L, t_idx, "attach");
    lua.lua_pushcfunction(L, l_got_hook);
    lua.lua_setfield(L, t_idx, "gotHook");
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
    lua.lua_pushcfunction(L, l_resolve);
    lua.lua_setfield(L, t_idx, "resolve");
    lua.lua_pushcfunction(L, l_hooks);
    lua.lua_setfield(L, t_idx, "hooks");
    lua.lua_pushcfunction(L, l_clear_onload);
    lua.lua_setfield(L, t_idx, "_clearOnLoad");
    lua.lua_pushcfunction(L, l_hook_register_natives);
    lua.lua_setfield(L, t_idx, "hookRegisterNatives");
    lua.lua_pushcfunction(L, l_jni_addr);
    lua.lua_setfield(L, t_idx, "jniAddr");
    lua.lua_pushcfunction(L, l_jni_list);
    lua.lua_setfield(L, t_idx, "jniList");
    lua.lua_pushcfunction(L, l_hook_jni);
    lua.lua_setfield(L, t_idx, "hookJni");
    lua.lua_pushcfunction(L, l_watch);
    lua.lua_setfield(L, t_idx, "watch");

    // 合并 KittyMemory / ELF / 指针 / 扫描 / 补丁 / Module 能力到 Native 表
    memory_lib.registerIntoTable(L, t_idx);

    // 为 Ptr 和 Module 对象挂载 :hook / :attach / :call / :fn / :hex / :watch 与 :gotHook 方法
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "hook", l_hook);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "attach", l_attach);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "call", l_call);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "fn", l_fn);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "hex", log_lib.l_hex);
    attachMethodToMetatable(L, helpers.PTR_MT_NAME, "watch", l_watch);
    installWatchWriteReadHelpers(L, t_idx);
    attachMethodToMetatable(L, helpers.MODULE_MT_NAME, "hook", l_mod_hook);
    attachMethodToMetatable(L, helpers.MODULE_MT_NAME, "attach", l_mod_attach);
    attachMethodToMetatable(L, helpers.MODULE_MT_NAME, "gotHook", l_mod_got_hook);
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

const GotHookEntry = struct {
    module_buf: [64]u8 = @splat(0),
    module_len: usize = 0,
    sym_buf: [64]u8 = @splat(0),
    sym_len: usize = 0,
    got_addr: usize = 0,
    enabled: bool = false,
};

var g_got_hooks: [64]?GotHookEntry = @splat(null);

const HookHandle = struct {
    target: ?*anyopaque = null,
    entry_ptr: ?*const anyopaque = null,
    slot_idx: ?usize = null,
    ctx_ref: c_int = lua.LUA_NOREF,
    is_attach: bool = false,
    is_got: bool = false,
    got_orig: usize = 0,
    got_entry: usize = 0,
    got_count: usize = 0,
    got_slots: [8]usize = @splat(0),
    got_reg_idx: ?usize = null,
    soft_disabled: bool = false,
    enabled: bool = false,
    unhooked: bool = false,
};

fn patchGotSlots(slots: []const usize, val: usize) bool {
    var all_ok = true;
    for (slots) |slot| {
        if (!memory.io.writeVal(usize, slot, val)) {
            all_ok = false;
        }
    }
    return all_ok;
}

fn slotSetSoftDisabled(is_attach: bool, sid: usize, disabled: bool) void {
    if (is_attach) {
        attach_trampoline.setSoftDisabled(sid, disabled);
    } else {
        hook_trampoline.setSoftDisabled(sid, disabled);
    }
}

fn slotFree(is_attach: bool, sid: usize) void {
    if (is_attach) {
        attach_trampoline.freeSlot(sid);
    } else {
        hook_trampoline.freeSlot(sid);
    }
}

fn slotBackupPtr(is_attach: bool, sid: usize) *?*anyopaque {
    return if (is_attach)
        attach_trampoline.getBackupSlotPtr(sid)
    else
        hook_trampoline.getBackupSlotPtr(sid);
}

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
//   ctx[3] = sig（FFI 函数指针 ctype，供 enable(true) 重新铸造 orig）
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
            log.eThrottled(TAG, "Lua orig callback error", err);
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
        log.eThrottled(TAG, "Lua hook callback error", err);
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

    if (h.is_got) {
        if (h.enabled) {
            if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, true);
            _ = patchGotSlots(h.got_slots[0..h.got_count], h.got_orig);
        }
        if (h.got_reg_idx) |ri| g_got_hooks[ri] = null;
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

    if (h.enabled or h.soft_disabled) {
        if (h.slot_idx) |sid| {
            slotSetSoftDisabled(h.is_attach, sid, true);
        }
        if (lsp.unhook_func) |unhook_fn| {
            if (unhook_fn(h.target) != 0) {
                if (h.slot_idx) |sid| slotSetSoftDisabled(h.is_attach, sid, h.soft_disabled);
                lua.lua_pushboolean(L, 0);
                return 1;
            }
        } else {
            // 若框架未提供 unhook_func，则标记为不可恢复的软旁路
            if (!h.is_attach) setCtxSoftDisabled(L, h.ctx_ref, true);
            h.soft_disabled = true;
            h.enabled = false;
            h.unhooked = true;
            lua.lua_pushboolean(L, 1);
            return 1;
        }
    }

    if (h.slot_idx) |sid| {
        slotFree(h.is_attach, sid);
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
    if (h.is_got) {
        if (want == h.enabled) {
            lua.lua_pushboolean(L, 1);
            return 1;
        }
        if (!want) {
            if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, true);
            _ = patchGotSlots(h.got_slots[0..h.got_count], h.got_orig);
            h.enabled = false;
            if (h.got_reg_idx) |ri| {
                if (g_got_hooks[ri]) |*e| e.enabled = false;
            }
            lua.lua_pushboolean(L, 1);
            return 1;
        }
        if (!patchGotSlots(h.got_slots[0..h.got_count], h.got_entry)) {
            lua.lua_pushboolean(L, 0);
            return 1;
        }
        if (h.slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);
        h.enabled = true;
        if (h.got_reg_idx) |ri| {
            if (g_got_hooks[ri]) |*e| e.enabled = true;
        }
        lua.lua_pushboolean(L, 1);
        return 1;
    }

    if (!want) {
        if (!h.enabled or h.soft_disabled) {
            lua.lua_pushboolean(L, 1);
            return 1;
        }

        // Keep the framework hook installed and bypass the Lua callback instead
        // of physically unhooking it.  LSPosed implementations may report a
        // non-zero status after restoring the target, which otherwise leaves
        // HookHandle.enabled stale and makes the next enable() a false quick-path.
        if (h.slot_idx) |sid| {
            slotSetSoftDisabled(h.is_attach, sid, true);
        } else if (!h.is_attach) {
            setCtxSoftDisabled(L, h.ctx_ref, true);
        } else {
            // Attach callbacks require their trampoline slot for safe bypass.
            lua.lua_pushboolean(L, 0);
            return 1;
        }
        h.soft_disabled = true;
        h.enabled = false;
        lua.lua_pushboolean(L, 1);
        return 1;
    }

    // want == true
    if (h.enabled and !h.soft_disabled) {
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    if (h.soft_disabled) {
        if (!h.is_attach) setCtxSoftDisabled(L, h.ctx_ref, false);
        if (h.slot_idx) |sid| slotSetSoftDisabled(h.is_attach, sid, false);
        h.soft_disabled = false;
        h.enabled = true;
        lua.lua_pushboolean(L, 1);
        return 1;
    }

    const hook_func = lsp.hook_func orelse {
        log.e(TAG, "[Native.Hook] enable failed: lsp.hook_func is not initialized", .{});
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    var local_backup: ?*anyopaque = null;
    const backup_dest: *?*anyopaque = if (h.slot_idx) |sid|
        slotBackupPtr(h.is_attach, sid)
    else
        &local_backup;

    const rc = hook_func(h.target, h.entry_ptr, backup_dest);
    if (rc != 0 or backup_dest.* == null) {
        log.e(TAG, "[Native.Hook] enable failed: hook_func target=0x{x} rc={d} backup={any}", .{
            @intFromPtr(h.target),
            rc,
            backup_dest.* != null,
        });
        lua.lua_pushboolean(L, 0);
        return 1;
    }

    if (!h.is_attach) {
        // 用新返回的 backup_ptr 更新 ctx[2] (orig)
        const base_top = lua.lua_gettop(L);
        lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, h.ctx_ref);
        const ctx_idx = lua.lua_gettop(L);
        lua.lua_rawgeti(L, ctx_idx, 4); // ffi
        lua.lua_getfield(L, -1, "cast");
        lua.lua_rawgeti(L, ctx_idx, 3); // sig
        const orig_target: ?*anyopaque = if (h.slot_idx) |sid|
            (if (hook_trampoline.getOrigStubPtr(sid)) |ostub| @constCast(ostub) else backup_dest.*)
        else
            backup_dest.*;
        lua.lua_pushlightuserdata(L, orig_target);
        if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
            var err_len: usize = 0;
            const err_ptr = lua.lua_tolstring(L, -1, &err_len);
            const err_msg = if (err_ptr != null) err_ptr[0..err_len] else "unknown";
            log.e(TAG, "[Native.Hook] enable ffi.cast failed: {s}", .{err_msg});
            lua.lua_settop(L, base_top);
            lua.lua_pushboolean(L, 0);
            return 1;
        }
        lua.lua_rawseti(L, ctx_idx, 2);
        lua.lua_settop(L, base_top);
    }

    if (h.slot_idx) |sid| slotSetSoftDisabled(h.is_attach, sid, false);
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

/// Native.spoofProps({ ["ro.foo"] = "bar", ... }) -> HookHandle | (nil, err)
/// Intercepts Bionic __system_property_get in this process only.
fn pushSpoofPropsError(L: ?*lua.lua_State, message: [*:0]const u8) c_int {
    lua.lua_settop(L, 0);
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, message);
    return 2;
}

fn l_spoof_props(L: ?*lua.lua_State) callconv(.c) c_int {
    if (!lua.lua_istable(L, 1)) {
        return pushSpoofPropsError(L, "Native.spoofProps expects a table of property-name to string-value pairs");
    }
    const map_idx = 1;
    var count: usize = 0;
    lua.lua_pushnil(L);
    while (lua.lua_next(L, map_idx) != 0) {
        if (lua.lua_type(L, -2) != lua.LUA_TSTRING or lua.lua_type(L, -1) != lua.LUA_TSTRING) {
            return pushSpoofPropsError(L, "spoofProps keys and values must be strings");
        }
        var key_len: usize = 0;
        var val_len: usize = 0;
        const key = lua.lua_tolstring(L, -2, &key_len);
        const val = lua.lua_tolstring(L, -1, &val_len);
        if (key == null or val == null or key_len == 0 or key_len > 127 or val_len > 91 or
            std.mem.indexOfScalar(u8, key[0..key_len], 0) != null or
            std.mem.indexOfScalar(u8, val[0..val_len], 0) != null)
        {
            return pushSpoofPropsError(L, "spoofProps requires non-empty property keys <=127 bytes and values <=91 non-NUL bytes");
        }
        count += 1;
        lua.lua_pop(L, 1);
    }
    if (count == 0) {
        return pushSpoofPropsError(L, "spoofProps table must contain at least one property");
    }

    const target = helpers.resolveSymbolAddress(@as(?[]const u8, "libc.so"), null, "__system_property_get", "__system_property_get") orelse {
        return pushSpoofPropsError(L, "libc.so::__system_property_get is unavailable");
    };
    const factory_src = "return function(map) local ffi=require('ffi'); return function(orig,name,out) local value=map[ffi.string(name)]; if value~=nil then ffi.copy(out,value,#value+1); return #value end; return orig(name,out) end end";
    if (lua.luaL_loadstring(L, factory_src) != lua.LUA_OK or lua.lua_pcall(L, 0, 1, 0) != lua.LUA_OK) {
        return pushSpoofPropsError(L, "failed to prepare property spoof callback");
    }
    lua.lua_pushvalue(L, map_idx);
    if (lua.lua_pcall(L, 1, 1, 0) != lua.LUA_OK) {
        return pushSpoofPropsError(L, "failed to create property spoof callback");
    }
    const fake_idx = lua.lua_gettop(L);
    lua.lua_pushstring(L, "int(const char *, char *)");
    lua.lua_insert(L, fake_idx);
    const sig_idx = fake_idx;
    lua.lua_pushboolean(L, 1);
    return installHookWithOpts(L, @ptrFromInt(target), sig_idx, fake_idx + 1, fake_idx + 2, true, "__system_property_get");
}

fn installHook(
    L: ?*lua.lua_State,
    target: *anyopaque,
    sig_idx: c_int,
    fake_idx: c_int,
    guard_idx: c_int,
) c_int {
    return installHookWithOpts(L, target, sig_idx, fake_idx, guard_idx, null, null);
}

fn installHookWithOpts(
    L: ?*lua.lua_State,
    target: *anyopaque,
    sig_idx: c_int,
    fake_idx: c_int,
    guard_idx: c_int,
    default_guard_override: ?bool,
    label_opt: ?[]const u8,
) c_int {
    _ = lua.luaL_checklstring(L, sig_idx, null);
    lua.luaL_checktype(L, fake_idx, lua.LUA_TFUNCTION);

    const use_libc_guard = if (lua.lua_gettop(L) >= guard_idx and !lua.lua_isnil(L, guard_idx))
        lua.lua_toboolean(L, guard_idx) != 0
    else
        (default_guard_override orelse isLibcTarget(@intFromPtr(target)));

    const hook_func = lsp.hook_func orelse {
        log.e(TAG, "[Native.hook] failed: lsp.hook_func is not initialized", .{});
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

    // Public hook signatures use C prototypes (e.g. "int(int, void *)"),
    // while ffi.cast needs a function-pointer ctype. Convert once and keep
    // that ctype in the hook context for both fake and original casts.
    const sig_factory = "return function(ffi, sig) if sig:find('%(%s*%*') then return ffi.typeof(sig) end; local p = assert(sig:find('%('), 'signature must be a C function prototype'); return ffi.typeof(sig:sub(1, p - 1) .. ' (*)' .. sig:sub(p)) end";
    if (lua.luaL_loadstring(L, sig_factory) != lua.LUA_OK or lua.lua_pcall(L, 0, 1, 0) != lua.LUA_OK) {
        return lua.luaL_error(L, "failed to prepare hook signature parser: %s", lua.lua_tolstring(L, -1, null));
    }
    lua.lua_pushvalue(L, ffi_idx);
    lua.lua_pushvalue(L, sig_idx);
    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        return lua.luaL_error(L, "invalid hook signature: %s", lua.lua_tolstring(L, -1, null));
    }
    lua.lua_replace(L, sig_idx);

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
            hook_trampoline.setTargetAddr(sid, @intFromPtr(target));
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
        log.e(TAG, "[Native.hook] hook_func failed: target=0x{x} rc={d} backup={any}", .{
            @intFromPtr(target),
            res,
            backup_dest.* != null,
        });
        return lua.luaL_error(L, "lsp.hook_func failed with code: %d", res);
    }

    // 将 orig 函数指针 cast 为对应签名并放入 ctx[2]（ARM64/x86_64 通过 orig_stubs 在调用原函数期间释放全局 Lua 锁）
    lua.lua_getfield(L, ffi_idx, "cast");
    lua.lua_pushvalue(L, sig_idx);
    const orig_target: ?*anyopaque = if (slot_idx) |sid|
        (if (hook_trampoline.getOrigStubPtr(sid)) |ostub| @constCast(ostub) else backup_dest.*)
    else
        backup_dest.*;
    lua.lua_pushlightuserdata(L, orig_target);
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
        .is_attach = false,
        .soft_disabled = false,
        .enabled = true,
        .unhooked = false,
    };

    // ctx[2] 和 ctx_ref 全部就绪后，再放开跳板允许其他线程进入 Lua 回调
    if (slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);

    _ = lua.luaL_getmetatable(L, HOOK_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    var tbuf: [24]u8 = undefined;
    const tlabel = label_opt orelse (std.fmt.bufPrint(&tbuf, "0x{x}", .{@intFromPtr(target)}) catch "0x0");
    helpers.registerSessionResource(L, "native_hook", -1, tlabel);
    return 1;
}

// ==================== Frida 风格 Native.attach (onEnter / onLeave) ====================

const AttachArgsUd = struct {
    frame: ?*attach_trampoline.EnterFrame,
};

const AttachRetvalUd = struct {
    frame: ?*attach_trampoline.LeaveFrame,
    snapshot: usize,
    f32_snap: f32 = 0,
    f64_snap: f64 = 0,
};

fn valueToUsize(L: ?*lua.lua_State, idx: c_int) usize {
    const t = lua.lua_type(L, idx);
    if (t == lua.LUA_TBOOLEAN) {
        return if (lua.lua_toboolean(L, idx) != 0) 1 else 0;
    }
    if (t == lua.LUA_TNUMBER) {
        const n = lua.lua_tonumber(L, idx);
        if (n < 0) {
            const signed_val: isize = @intFromFloat(n);
            return @bitCast(signed_val);
        }
        return @intFromFloat(n);
    }
    return helpers.checkAddr(L, idx) orelse 0;
}

fn checkAttachArgs(L: ?*lua.lua_State) ?*AttachArgsUd {
    const raw = lua.luaL_checkudata(L, 1, ATTACH_ARGS_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn checkAttachRetval(L: ?*lua.lua_State) ?*AttachRetvalUd {
    const raw = lua.luaL_checkudata(L, 1, ATTACH_RETVAL_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn retvalCurrent(ud: *const AttachRetvalUd) usize {
    return if (ud.frame) |f| attach_trampoline.readLeaveRet0(f) else ud.snapshot;
}

fn l_attach_args_index(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    if (lua.lua_type(L, 2) == lua.LUA_TNUMBER) {
        const idx = lua.lua_tointeger(L, 2);
        const frame = ud.frame orelse {
            lua.lua_pushnil(L);
            return 1;
        };
        if (idx < 0 or idx >= 16) {
            lua.lua_pushnil(L);
            return 1;
        }
        return helpers.pushPtrRaw(L, attach_trampoline.readArg(frame, @intCast(idx)));
    }

    if (lua.lua_type(L, 2) == lua.LUA_TSTRING) {
        var len: usize = 0;
        const kptr = lua.lua_tolstring(L, 2, &len);
        const key = if (kptr != null) kptr[0..len] else "";
        if (std.mem.eql(u8, key, "get")) {
            lua.lua_pushcfunction(L, l_attach_args_get);
            return 1;
        }
        if (std.mem.eql(u8, key, "set")) {
            lua.lua_pushcfunction(L, l_attach_args_set);
            return 1;
        }
        if (std.mem.eql(u8, key, "cstr")) {
            lua.lua_pushcfunction(L, l_attach_args_cstr);
            return 1;
        }
        if (std.mem.eql(u8, key, "getFloat")) {
            lua.lua_pushcfunction(L, l_attach_args_get_float);
            return 1;
        }
        if (std.mem.eql(u8, key, "setFloat")) {
            lua.lua_pushcfunction(L, l_attach_args_set_float);
            return 1;
        }
        if (std.mem.eql(u8, key, "getDouble")) {
            lua.lua_pushcfunction(L, l_attach_args_get_double);
            return 1;
        }
        if (std.mem.eql(u8, key, "setDouble")) {
            lua.lua_pushcfunction(L, l_attach_args_set_double);
            return 1;
        }
    }
    lua.lua_pushnil(L);
    return 1;
}

fn l_attach_args_newindex(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse return lua.luaL_error(L, "AttachArgs expired outside onEnter");
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 16) {
        return lua.luaL_error(L, "arg index out of range (0..15)");
    }
    attach_trampoline.writeArg(frame, @intCast(idx), valueToUsize(L, 3));
    return 0;
}

fn l_attach_args_get(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 16) {
        lua.lua_pushnil(L);
        return 1;
    }
    return helpers.pushPtrRaw(L, attach_trampoline.readArg(frame, @intCast(idx)));
}

fn l_attach_args_set(L: ?*lua.lua_State) callconv(.c) c_int {
    return l_attach_args_newindex(L);
}

fn l_attach_args_cstr(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 16) {
        lua.lua_pushnil(L);
        return 1;
    }
    const addr = attach_trampoline.readArg(frame, @intCast(idx));
    if (addr == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    var buf: [512]u8 = undefined;
    const s = memory.io.readCStringFast(addr, &buf) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_attach_args_get_float(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 8) {
        lua.lua_pushnil(L);
        return 1;
    }
    lua.lua_pushnumber(L, @floatCast(attach_trampoline.readFloatArg(frame, @intCast(idx))));
    return 1;
}

fn l_attach_args_set_float(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse return lua.luaL_error(L, "AttachArgs expired outside onEnter");
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 8) {
        return lua.luaL_error(L, "float arg index out of range (0..7)");
    }
    const val: f32 = @floatCast(lua.luaL_checknumber(L, 3));
    attach_trampoline.writeFloatArg(frame, @intCast(idx), val);
    return 0;
}

fn l_attach_args_get_double(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 8) {
        lua.lua_pushnil(L);
        return 1;
    }
    lua.lua_pushnumber(L, attach_trampoline.readDoubleArg(frame, @intCast(idx)));
    return 1;
}

fn l_attach_args_set_double(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachArgs(L) orelse return 0;
    const frame = ud.frame orelse return lua.luaL_error(L, "AttachArgs expired outside onEnter");
    const idx = lua.luaL_checkinteger(L, 2);
    if (idx < 0 or idx >= 8) {
        return lua.luaL_error(L, "float arg index out of range (0..7)");
    }
    const val: f64 = lua.luaL_checknumber(L, 3);
    attach_trampoline.writeDoubleArg(frame, @intCast(idx), val);
    return 0;
}

fn l_retval_tostring(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    var buf: [32]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "0x{x}", .{retvalCurrent(ud)}) catch return 0;
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_retval_replace(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const frame = ud.frame orelse return lua.luaL_error(L, "AttachRetval expired outside onLeave");
    const new_val = valueToUsize(L, 2);
    attach_trampoline.writeLeaveRet0(frame, new_val);
    ud.snapshot = new_val;
    return 0;
}

fn l_retval_to_ptr(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    return helpers.pushPtrRaw(L, retvalCurrent(ud));
}

fn l_retval_to_int(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const v = retvalCurrent(ud);
    if (v > @as(u64, @intCast(std.math.maxInt(lua.lua_Integer)))) {
        lua.lua_pushnumber(L, @floatFromInt(v));
    } else {
        lua.lua_pushinteger(L, @intCast(v));
    }
    return 1;
}

fn l_retval_to_int32(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const v32: i32 = @bitCast(@as(u32, @truncate(retvalCurrent(ud))));
    lua.lua_pushinteger(L, @intCast(v32));
    return 1;
}

fn l_retval_is_null(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    lua.lua_pushboolean(L, if (retvalCurrent(ud) == 0) 1 else 0);
    return 1;
}

fn l_retval_read_cstr(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const addr = retvalCurrent(ud);
    if (addr == 0) {
        lua.lua_pushnil(L);
        return 1;
    }
    var buf: [512]u8 = undefined;
    const s = memory.io.readCStringFast(addr, &buf) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    lua.lua_pushlstring(L, s.ptr, s.len);
    return 1;
}

fn l_retval_hex(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    _ = helpers.pushPtrRaw(L, retvalCurrent(ud));
    lua.lua_replace(L, 1);
    return log_lib.l_hex(L);
}

fn l_retval_to_float(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const v: f32 = if (ud.frame) |f| attach_trampoline.readFloatReturn(f) else ud.f32_snap;
    lua.lua_pushnumber(L, @floatCast(v));
    return 1;
}

fn l_retval_to_double(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const v: f64 = if (ud.frame) |f| attach_trampoline.readDoubleReturn(f) else ud.f64_snap;
    lua.lua_pushnumber(L, v);
    return 1;
}

fn l_retval_replace_float(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const frame = ud.frame orelse return lua.luaL_error(L, "AttachRetval expired outside onLeave");
    const v: f32 = @floatCast(lua.luaL_checknumber(L, 2));
    attach_trampoline.writeFloatReturn(frame, v);
    ud.f32_snap = v;
    return 0;
}

fn l_retval_replace_double(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkAttachRetval(L) orelse return 0;
    const frame = ud.frame orelse return lua.luaL_error(L, "AttachRetval expired outside onLeave");
    const v: f64 = lua.luaL_checknumber(L, 2);
    attach_trampoline.writeDoubleReturn(frame, v);
    ud.f64_snap = v;
    return 0;
}

fn ensureAttachMetatables(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, ATTACH_ARGS_MT_NAME) != 0) {
        const mt = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_attach_args_index);
        lua.lua_setfield(L, mt, "__index");
        lua.lua_pushcfunction(L, l_attach_args_newindex);
        lua.lua_setfield(L, mt, "__newindex");
    }
    lua.lua_pop(L, 1);

    if (lua.luaL_newmetatable(L, ATTACH_RETVAL_MT_NAME) != 0) {
        const mt = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_retval_tostring);
        lua.lua_setfield(L, mt, "__tostring");

        lua.lua_createtable(L, 0, 8);
        const idx_tbl = lua.lua_gettop(L);
        const Reg = struct { name: [*:0]const u8, func: lua.lua_CFunction };
        const methods = [_]Reg{
            .{ .name = "replace", .func = l_retval_replace },
            .{ .name = "replaceFloat", .func = l_retval_replace_float },
            .{ .name = "replaceDouble", .func = l_retval_replace_double },
            .{ .name = "toPtr", .func = l_retval_to_ptr },
            .{ .name = "toInt", .func = l_retval_to_int },
            .{ .name = "toInt32", .func = l_retval_to_int32 },
            .{ .name = "toFloat", .func = l_retval_to_float },
            .{ .name = "toDouble", .func = l_retval_to_double },
            .{ .name = "isNull", .func = l_retval_is_null },
            .{ .name = "addr", .func = l_retval_tostring },
            .{ .name = "readCString", .func = l_retval_read_cstr },
            .{ .name = "hex", .func = l_retval_hex },
        };
        for (methods) |m| {
            lua.lua_pushcfunction(L, m.func);
            lua.lua_setfield(L, idx_tbl, m.name);
        }
        lua.lua_setfield(L, mt, "__index");
    }
    lua.lua_pop(L, 1);
}

const AttachControl = struct {
    active: bool = true,
    frame: *attach_trampoline.EnterFrame,
    skip: *bool,
    skip_ret: *usize,
};

const AttachLeaveControl = struct {
    active: bool = true,
    frame: *attach_trampoline.LeaveFrame,
};

fn getAttachControl(L: ?*lua.lua_State) ?*AttachControl {
    const raw = lua.lua_touserdata(L, lua.lua_upvalueindex(1)) orelse return null;
    const ctrl: *AttachControl = @ptrCast(@alignCast(raw));
    if (!ctrl.active) return null;
    return ctrl;
}

fn getAttachLeaveControl(L: ?*lua.lua_State) ?*AttachLeaveControl {
    const raw = lua.lua_touserdata(L, lua.lua_upvalueindex(1)) orelse return null;
    const ctrl: *AttachLeaveControl = @ptrCast(@alignCast(raw));
    if (!ctrl.active) return null;
    return ctrl;
}

fn parseAttachRegArg(L: ?*lua.lua_State, idx: c_int) ?usize {
    const t = lua.lua_type(L, idx);
    if (t == lua.LUA_TNUMBER) {
        const v = lua.lua_tointeger(L, idx);
        if (v >= 0 and v <= 31) return @intCast(v);
        return null;
    }
    if (t == lua.LUA_TSTRING) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, idx, &len);
        if (ptr != null and len > 0) {
            return attach_trampoline.parseRegName(ptr[0..len]);
        }
    }
    return null;
}

fn pushAttachRegsTable(L: ?*lua.lua_State, frame: anytype, comptime is_leave: bool) c_int {
    lua.lua_createtable(L, 0, 34);
    const tbl = lua.lua_gettop(L);
    const reg_names = [_][*:0]const u8{
        "x0",  "x1",  "x2",  "x3",  "x4",  "x5",  "x6",  "x7",
        "x8",  "x9",  "x10", "x11", "x12", "x13", "x14", "x15",
        "x16", "x17", "x18", "x19", "x20", "x21", "x22", "x23",
        "x24", "x25", "x26", "x27", "x28", "x29", "x30",
    };
    for (reg_names, 0..) |rname, i| {
        const val_opt = if (is_leave) attach_trampoline.readLeaveReg(frame, i) else attach_trampoline.readReg(frame, i);
        if (val_opt) |val| {
            _ = helpers.pushPtrRaw(L, val);
            lua.lua_setfield(L, tbl, rname);
        }
    }
    if (if (is_leave) attach_trampoline.readLeaveReg(frame, 31) else attach_trampoline.readReg(frame, 31)) |sp_val| {
        _ = helpers.pushPtrRaw(L, sp_val);
        lua.lua_setfield(L, tbl, "sp");
    }
    if (if (is_leave) attach_trampoline.readLeaveReg(frame, 29) else attach_trampoline.readReg(frame, 29)) |fp_val| {
        _ = helpers.pushPtrRaw(L, fp_val);
        lua.lua_setfield(L, tbl, "fp");
    }
    if (if (is_leave) attach_trampoline.readLeaveReg(frame, 30) else attach_trampoline.readReg(frame, 30)) |lr_val| {
        _ = helpers.pushPtrRaw(L, lr_val);
        lua.lua_setfield(L, tbl, "lr");
    }
    return 1;
}

fn l_attach_ctx_reg_enter(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachControl(L) orelse {
        return lua.luaL_error(L, "ctx:reg() is only valid inside onEnter/onLeave");
    };
    const arg_idx: c_int = if (lua.lua_istable(L, 1)) 2 else 1;
    const ridx = parseAttachRegArg(L, arg_idx) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const val = attach_trampoline.readReg(ctrl.frame, ridx) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtrRaw(L, val);
}

fn l_attach_ctx_set_reg_enter(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachControl(L) orelse {
        return lua.luaL_error(L, "ctx:setReg() is only valid inside onEnter/onLeave");
    };
    const arg_idx: c_int = if (lua.lua_istable(L, 1)) 2 else 1;
    const ridx = parseAttachRegArg(L, arg_idx) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    const val = valueToUsize(L, arg_idx + 1);
    const ok = attach_trampoline.writeReg(ctrl.frame, ridx, val);
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

fn l_attach_ctx_regs_enter(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachControl(L) orelse {
        return lua.luaL_error(L, "ctx:regs() is only valid inside onEnter/onLeave");
    };
    return pushAttachRegsTable(L, ctrl.frame, false);
}

fn l_attach_ctx_reg_leave(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachLeaveControl(L) orelse {
        return lua.luaL_error(L, "ctx:reg() is only valid inside onEnter/onLeave");
    };
    const arg_idx: c_int = if (lua.lua_istable(L, 1)) 2 else 1;
    const ridx = parseAttachRegArg(L, arg_idx) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    const val = attach_trampoline.readLeaveReg(ctrl.frame, ridx) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtrRaw(L, val);
}

fn l_attach_ctx_set_reg_leave(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachLeaveControl(L) orelse {
        return lua.luaL_error(L, "ctx:setReg() is only valid inside onEnter/onLeave");
    };
    const arg_idx: c_int = if (lua.lua_istable(L, 1)) 2 else 1;
    const ridx = parseAttachRegArg(L, arg_idx) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    const val = valueToUsize(L, arg_idx + 1);
    const ok = attach_trampoline.writeLeaveReg(ctrl.frame, ridx, val);
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

fn l_attach_ctx_regs_leave(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachLeaveControl(L) orelse {
        return lua.luaL_error(L, "ctx:regs() is only valid inside onEnter/onLeave");
    };
    return pushAttachRegsTable(L, ctrl.frame, true);
}

fn l_attach_ctx_skip(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachControl(L) orelse {
        return lua.luaL_error(L, "ctx:skip() is only valid inside onEnter");
    };
    const val_idx: c_int = if (lua.lua_istable(L, 1)) 2 else 1;
    ctrl.skip.* = true;
    ctrl.skip_ret.* = if (lua.lua_gettop(L) >= val_idx and !lua.lua_isnil(L, val_idx))
        valueToUsize(L, val_idx)
    else
        0;
    return 0;
}

fn l_attach_ctx_backtrace(L: ?*lua.lua_State) callconv(.c) c_int {
    const ctrl = getAttachControl(L) orelse {
        return lua.luaL_error(L, "ctx:backtrace() is only valid inside onEnter");
    };
    const arg_idx: c_int = if (lua.lua_istable(L, 1)) 2 else 1;
    const req: usize = if (lua.lua_gettop(L) >= arg_idx and !lua.lua_isnil(L, arg_idx))
        @intCast(@max(1, @min(64, lua.luaL_checkinteger(L, arg_idx))))
    else
        16;
    var pcs: [64]usize = undefined;
    const count = helpers.walkFramePointerBacktrace(
        attach_trampoline.getOrigLr(ctrl.frame),
        attach_trampoline.getOrigFp(ctrl.frame),
        pcs[0..req],
    );
    return helpers.pushBacktraceTable(L, pcs[0..count]);
}

fn onAttachEnterLua(
    L: ?*lua.lua_State,
    slot_ctx_ref: c_int,
    has_enter: bool,
    has_leave: bool,
    frame: *attach_trampoline.EnterFrame,
    out_inv_ctx_ref: *c_int,
    out_skip: *bool,
    out_skip_ret: *usize,
) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);

    if (slot_ctx_ref == lua.LUA_NOREF) return;

    // 无论是否有 onEnter，若后续需要 onLeave 先准备好单次调用上下文 ctx
    if (has_leave) {
        lua.lua_createtable(L, 0, 8);
        lua.lua_pushvalue(L, -1);
        out_inv_ctx_ref.* = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    } else {
        lua.lua_createtable(L, 0, 6);
    }
    const inv_ctx_idx = lua.lua_gettop(L);

    if (!has_enter) return;

    _ = helpers.pushPtrRaw(L, attach_trampoline.getOrigLr(frame));
    lua.lua_setfield(L, inv_ctx_idx, "returnAddress");

    var ctrl = AttachControl{
        .active = true,
        .frame = frame,
        .skip = out_skip,
        .skip_ret = out_skip_ret,
    };
    defer ctrl.active = false;

    lua.lua_pushlightuserdata(L, &ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_skip, 1);
    lua.lua_setfield(L, inv_ctx_idx, "skip");

    lua.lua_pushlightuserdata(L, &ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_backtrace, 1);
    lua.lua_setfield(L, inv_ctx_idx, "backtrace");

    lua.lua_pushlightuserdata(L, &ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_reg_enter, 1);
    lua.lua_setfield(L, inv_ctx_idx, "reg");

    lua.lua_pushlightuserdata(L, &ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_set_reg_enter, 1);
    lua.lua_setfield(L, inv_ctx_idx, "setReg");

    lua.lua_pushlightuserdata(L, &ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_regs_enter, 1);
    lua.lua_setfield(L, inv_ctx_idx, "regs");

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, slot_ctx_ref);
    lua.lua_rawgeti(L, -1, 1); // slot_ctx[1] = onEnter
    if (!lua.lua_isfunction(L, -1)) return;

    const raw_ud = lua.lua_newuserdata(L, @sizeOf(AttachArgsUd)) orelse return;
    const args_ud: *AttachArgsUd = @ptrCast(@alignCast(raw_ud));
    args_ud.* = .{ .frame = frame };
    defer args_ud.frame = null;

    _ = lua.luaL_getmetatable(L, ATTACH_ARGS_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);

    lua.lua_pushvalue(L, inv_ctx_idx); // 第 2 参数为单次调用上下文 ctx
    if (lua.lua_pcall(L, 2, 0, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.eThrottled(TAG, "Native.attach onEnter error", err);
    }
}

fn onAttachLeaveLua(
    L: ?*lua.lua_State,
    slot_ctx_ref: c_int,
    inv_ctx_ref: c_int,
    frame: *attach_trampoline.LeaveFrame,
) void {
    const top = lua.lua_gettop(L);
    defer lua.lua_settop(L, top);
    defer if (inv_ctx_ref != lua.LUA_NOREF) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, inv_ctx_ref);
    };

    if (slot_ctx_ref == lua.LUA_NOREF) return;

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, slot_ctx_ref);
    lua.lua_rawgeti(L, -1, 2); // slot_ctx[2] = onLeave
    if (!lua.lua_isfunction(L, -1)) return;

    const raw_ud = lua.lua_newuserdata(L, @sizeOf(AttachRetvalUd)) orelse return;
    const ret_ud: *AttachRetvalUd = @ptrCast(@alignCast(raw_ud));
    ret_ud.* = .{
        .frame = frame,
        .snapshot = attach_trampoline.readLeaveRet0(frame),
        .f32_snap = attach_trampoline.readFloatReturn(frame),
        .f64_snap = attach_trampoline.readDoubleReturn(frame),
    };
    defer ret_ud.frame = null;

    _ = lua.luaL_getmetatable(L, ATTACH_RETVAL_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);

    if (inv_ctx_ref != lua.LUA_NOREF) {
        lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, inv_ctx_ref);
    } else {
        lua.lua_createtable(L, 0, 4);
    }
    const inv_ctx_idx = lua.lua_gettop(L);

    var leave_ctrl = AttachLeaveControl{
        .active = true,
        .frame = frame,
    };
    defer leave_ctrl.active = false;

    lua.lua_pushlightuserdata(L, &leave_ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_reg_leave, 1);
    lua.lua_setfield(L, inv_ctx_idx, "reg");

    lua.lua_pushlightuserdata(L, &leave_ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_set_reg_leave, 1);
    lua.lua_setfield(L, inv_ctx_idx, "setReg");

    lua.lua_pushlightuserdata(L, &leave_ctrl);
    lua.lua_pushcclosure(L, l_attach_ctx_regs_leave, 1);
    lua.lua_setfield(L, inv_ctx_idx, "regs");

    if (lua.lua_pcall(L, 2, 0, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
        log.eThrottled(TAG, "Native.attach onLeave error", err);
    }
}

/// Native.attach(target, opts_or_fn, [guard]) | Native.attach("lib.so", "sym", opts_or_fn, [guard]) | ptr:attach(...)
fn l_attach(L: ?*lua.lua_State) callconv(.c) c_int {
    const r = resolveNativeTarget(L);
    return installAttach(L, r.target, r.next_idx, r.next_idx + 1);
}

/// mod:attach(offset_or_symbol_or_ptr, opts_or_fn, [guard_libc]) -> HookHandle
fn l_mod_attach(L: ?*lua.lua_State) callconv(.c) c_int {
    const resolved = resolveModuleTarget(L, "mod:attach");
    return installAttach(L, resolved, 3, 4);
}

fn installAttach(
    L: ?*lua.lua_State,
    target: *anyopaque,
    opts_idx: c_int,
    guard_idx: c_int,
) c_int {
    return installAttachWithOpts(L, target, opts_idx, guard_idx, null, null);
}

fn installAttachWithOpts(
    L: ?*lua.lua_State,
    target: *anyopaque,
    opts_idx: c_int,
    guard_idx: c_int,
    default_guard_override: ?bool,
    label_opt: ?[]const u8,
) c_int {
    if (!attach_trampoline.supported) {
        return lua.luaL_error(L, "Native.attach currently supports arm64 and x86_64 only");
    }

    var has_enter = false;
    var has_leave = false;
    lua.lua_createtable(L, 2, 0);
    const slot_ctx_idx = lua.lua_gettop(L);

    if (lua.lua_isfunction(L, opts_idx)) {
        has_enter = true;
        lua.lua_pushvalue(L, opts_idx);
        lua.lua_rawseti(L, slot_ctx_idx, 1);
    } else if (lua.lua_istable(L, opts_idx)) {
        lua.lua_getfield(L, opts_idx, "onEnter");
        if (lua.lua_isfunction(L, -1)) {
            has_enter = true;
            lua.lua_rawseti(L, slot_ctx_idx, 1);
        } else {
            if (!lua.lua_isnil(L, -1)) {
                return lua.luaL_error(L, "attach.onEnter must be a function");
            }
            lua.lua_pop(L, 1);
        }

        lua.lua_getfield(L, opts_idx, "onLeave");
        if (lua.lua_isfunction(L, -1)) {
            has_leave = true;
            lua.lua_rawseti(L, slot_ctx_idx, 2);
        } else {
            if (!lua.lua_isnil(L, -1)) {
                return lua.luaL_error(L, "attach.onLeave must be a function");
            }
            lua.lua_pop(L, 1);
        }
    } else {
        return lua.luaL_error(L, "arg (callbacks) must be { onEnter = fn, onLeave = fn } or function");
    }

    if (!has_enter and !has_leave) {
        return lua.luaL_error(L, "Native.attach requires at least onEnter or onLeave");
    }

    const use_libc_guard = if (lua.lua_gettop(L) >= guard_idx and !lua.lua_isnil(L, guard_idx))
        lua.lua_toboolean(L, guard_idx) != 0
    else
        (default_guard_override orelse isLibcTarget(@intFromPtr(target)));

    const hook_func = lsp.hook_func orelse {
        log.e(TAG, "[Native.hook] failed: lsp.hook_func is not initialized", .{});
        return lua.luaL_error(L, "lsp.hook_func is not initialized");
    };

    lua.lua_pushvalue(L, slot_ctx_idx);
    const slot_ctx_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);

    const sid = attach_trampoline.allocSlot(slot_ctx_ref, has_enter, has_leave, use_libc_guard) orelse {
        log.e(TAG, "[Native.attach] slot pool full (max {d})", .{attach_trampoline.MAX_ATTACH_SLOTS});
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, slot_ctx_ref);
        return lua.luaL_error(L, "Native.attach slot pool full (max %d)", @as(c_int, attach_trampoline.MAX_ATTACH_SLOTS));
    };
    attach_trampoline.setTargetAddr(sid, @intFromPtr(target));
    const stub = attach_trampoline.getStubPtr(sid) orelse {
        attach_trampoline.freeSlot(sid);
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, slot_ctx_ref);
        return lua.luaL_error(L, "Native.attach stub unavailable");
    };
    const backup_dest = attach_trampoline.getBackupSlotPtr(sid);

    hook_manager.enterLibcBypass();
    const res = hook_func(target, stub, backup_dest);
    hook_manager.leaveLibcBypass();

    if (res != 0 or backup_dest.* == null) {
        attach_trampoline.freeSlot(sid);
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, slot_ctx_ref);
        log.e(TAG, "[Native.attach] hook_func failed: target=0x{x} rc={d} backup={any}", .{
            @intFromPtr(target),
            res,
            backup_dest.* != null,
        });
        return lua.luaL_error(L, "lsp.hook_func failed with code: %d", res);
    }

    const raw_ud = lua.lua_newuserdata(L, @sizeOf(HookHandle)) orelse {
        if (lsp.unhook_func) |unhook_fn| {
            _ = unhook_fn(target);
        }
        attach_trampoline.freeSlot(sid);
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, slot_ctx_ref);
        return lua.luaL_error(L, "out of memory allocating HookHandle");
    };
    const handle: *HookHandle = @ptrCast(@alignCast(raw_ud));
    handle.* = .{
        .target = target,
        .entry_ptr = stub,
        .slot_idx = sid,
        .ctx_ref = slot_ctx_ref,
        .is_attach = true,
        .soft_disabled = false,
        .enabled = true,
        .unhooked = false,
    };

    attach_trampoline.setSoftDisabled(sid, false);

    _ = lua.luaL_getmetatable(L, HOOK_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    var tbuf: [24]u8 = undefined;
    const tlabel = label_opt orelse (std.fmt.bufPrint(&tbuf, "0x{x}", .{@intFromPtr(target)}) catch "0x0");
    helpers.registerSessionResource(L, "native_attach", -1, tlabel);
    return 1;
}

// ==================== 单模块 GOT Hook & 地址解析 / 活跃 Hook 枚举 ====================

fn basenameMod(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| {
        if (idx + 1 < path.len) return path[idx + 1 ..];
    }
    return path;
}

/// Native.gotHook("libtarget.so", "strcmp", sig, fake, [guard_libc])
fn l_got_hook(L: ?*lua.lua_State) callconv(.c) c_int {
    var mlen: usize = 0;
    const mptr = lua.luaL_checklstring(L, 1, &mlen);
    return installGotHook(L, mptr[0..mlen], 2, 3, 4, 5);
}

/// mod:gotHook("strcmp", sig, fake, [guard_libc])
fn l_mod_got_hook(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.lua_getfield(L, 1, "path");
    var mlen: usize = 0;
    const mptr = lua.lua_tolstring(L, -1, &mlen);
    if (mptr == null or mlen == 0) {
        lua.lua_pop(L, 1);
        return lua.luaL_error(L, "mod.path missing for mod:gotHook");
    }
    var path_buf: [256]u8 = undefined;
    const copy_len = @min(mlen, path_buf.len);
    @memcpy(path_buf[0..copy_len], mptr[0..copy_len]);
    lua.lua_pop(L, 1);

    return installGotHook(L, path_buf[0..copy_len], 2, 3, 4, 5);
}

fn installGotHook(
    L: ?*lua.lua_State,
    mod_query: []const u8,
    sym_idx: c_int,
    sig_idx: c_int,
    fake_idx: c_int,
    guard_idx: c_int,
) c_int {
    var slen: usize = 0;
    const sptr = lua.luaL_checklstring(L, sym_idx, &slen);
    const sym_name = sptr[0..slen];
    _ = lua.luaL_checklstring(L, sig_idx, null);
    lua.luaL_checktype(L, fake_idx, lua.LUA_TFUNCTION);

    var slots: [8]usize = @splat(0);
    const slot_count = memory.elf.findGotSlots(mod_query, sym_name, &slots);
    if (slot_count == 0) {
        return lua.luaL_error(L, "GOT slot for '%s' not found", @as([*:0]const u8, @ptrCast(sptr)));
    }

    const orig_addr = @as(*const usize, @ptrFromInt(slots[0])).*;
    if (orig_addr == 0) {
        return lua.luaL_error(L, "GOT slot for '%s' is null", @as([*:0]const u8, @ptrCast(sptr)));
    }

    const use_libc_guard = if (lua.lua_gettop(L) >= guard_idx and !lua.lua_isnil(L, guard_idx))
        lua.lua_toboolean(L, guard_idx) != 0
    else
        isLibcTarget(orig_addr);

    hook_manager.enterLibcBypass();
    defer hook_manager.leaveLibcBypass();

    lua.lua_getglobal(L, "require");
    lua.lua_pushstring(L, "ffi");
    if (lua.lua_pcall(L, 1, 1, 0) != lua.LUA_OK) {
        return lua.luaL_error(L, "require('ffi') failed: %s", lua.lua_tolstring(L, -1, null));
    }
    const ffi_idx = lua.lua_gettop(L);

    lua.lua_createtable(L, 6, 0);
    const ctx_idx = lua.lua_gettop(L);
    lua.lua_pushvalue(L, fake_idx);
    lua.lua_rawseti(L, ctx_idx, 1);
    lua.lua_pushvalue(L, sig_idx);
    lua.lua_rawseti(L, ctx_idx, 3);
    lua.lua_pushvalue(L, ffi_idx);
    lua.lua_rawseti(L, ctx_idx, 4);
    lua.lua_pushboolean(L, 0);
    lua.lua_rawseti(L, ctx_idx, 6);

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
    lua.lua_rawseti(L, ctx_idx, 5);

    const fake_ptr = helpers.toPtr(L, cdata_idx) orelse {
        return lua.luaL_error(L, "ffi.cast callback pointer is null");
    };

    var slot_idx: ?usize = null;
    var entry_ptr: ?*const anyopaque = fake_ptr;
    if (will_try_trampoline) {
        if (hook_trampoline.allocSlot(fake_ptr, use_libc_guard)) |sid| {
            // 不写入 target，避免与 g_got_hooks 在 Native.hooks() 中重复枚举
            if (hook_trampoline.getStubPtr(sid)) |stub| {
                slot_idx = sid;
                entry_ptr = stub;
                hook_trampoline.getBackupSlotPtr(sid).* = @ptrFromInt(orig_addr);
            } else {
                hook_trampoline.freeSlot(sid);
            }
        }
    }

    lua.lua_getfield(L, ffi_idx, "cast");
    lua.lua_pushvalue(L, sig_idx);
    const orig_target: ?*anyopaque = if (slot_idx) |sid|
        (if (hook_trampoline.getOrigStubPtr(sid)) |ostub| @constCast(ostub) else @ptrFromInt(orig_addr))
    else
        @ptrFromInt(orig_addr);
    lua.lua_pushlightuserdata(L, orig_target);
    if (lua.lua_pcall(L, 2, 1, 0) != lua.LUA_OK) {
        if (slot_idx) |sid| hook_trampoline.freeSlot(sid);
        return lua.luaL_error(L, "ffi.cast(sig, orig) failed: %s", lua.lua_tolstring(L, -1, null));
    }
    lua.lua_rawseti(L, ctx_idx, 2);

    const entry_addr = @intFromPtr(entry_ptr.?);
    if (!patchGotSlots(slots[0..slot_count], entry_addr)) {
        _ = patchGotSlots(slots[0..slot_count], orig_addr);
        if (slot_idx) |sid| hook_trampoline.freeSlot(sid);
        return lua.luaL_error(L, "failed to write GOT slot at 0x%lx", @as(c_ulong, @intCast(slots[0])));
    }

    lua.lua_pushvalue(L, ctx_idx);
    const ctx_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);

    var reg_idx: ?usize = null;
    for (&g_got_hooks, 0..) |*slot_entry, idx| {
        if (slot_entry.* == null) {
            var item = GotHookEntry{ .got_addr = slots[0], .enabled = true };
            const mod_short = basenameMod(mod_query);
            const mn = @min(mod_short.len, item.module_buf.len);
            @memcpy(item.module_buf[0..mn], mod_short[0..mn]);
            item.module_len = mn;
            const sn = @min(sym_name.len, item.sym_buf.len);
            @memcpy(item.sym_buf[0..sn], sym_name[0..sn]);
            item.sym_len = sn;
            slot_entry.* = item;
            reg_idx = idx;
            break;
        }
    }

    const raw_ud = lua.lua_newuserdata(L, @sizeOf(HookHandle)) orelse {
        _ = patchGotSlots(slots[0..slot_count], orig_addr);
        if (reg_idx) |ri| g_got_hooks[ri] = null;
        if (slot_idx) |sid| hook_trampoline.freeSlot(sid);
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, ctx_ref);
        return lua.luaL_error(L, "out of memory allocating HookHandle");
    };
    const handle: *HookHandle = @ptrCast(@alignCast(raw_ud));
    handle.* = .{
        .target = @ptrFromInt(slots[0]),
        .entry_ptr = entry_ptr,
        .slot_idx = slot_idx,
        .ctx_ref = ctx_ref,
        .is_got = true,
        .got_orig = orig_addr,
        .got_entry = entry_addr,
        .got_count = slot_count,
        .got_slots = slots,
        .got_reg_idx = reg_idx,
        .enabled = true,
        .unhooked = false,
    };

    if (slot_idx) |sid| hook_trampoline.setSoftDisabled(sid, false);

    _ = lua.luaL_getmetatable(L, HOOK_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);
    var lbuf: [192]u8 = undefined;
    const label = std.fmt.bufPrint(&lbuf, "{s}!{s}", .{ basenameMod(mod_query), sym_name }) catch sym_name;
    helpers.registerSessionResource(L, "native_got", -1, label);
    return 1;
}

fn l_clear_onload(L: ?*lua.lua_State) callconv(.c) c_int {
    const cleared = hook_manager.clearOnLoadListeners(L);
    lua.lua_pushinteger(L, @intCast(cleared));
    return 1;
}

/// Native.resolve(addr) -> { addr, module, path, base, offset, symbol, symbolOffset, text }
fn l_resolve(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushResolvedAddrTable(L, addr);
}

/// Native.hooks() -> 当前活跃 Hook / Attach / GOT 列表
fn l_hooks(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 0);
    const arr = lua.lua_gettop(L);
    var out_idx: lua.lua_Integer = 1;

    for (0..hook_trampoline.MAX_HOOK_SLOTS) |i| {
        if (hook_trampoline.readSlotInfo(i)) |info| {
            if (info.target == 0) continue;
            lua.lua_createtable(L, 0, 4);
            const row = lua.lua_gettop(L);
            lua.lua_pushstring(L, "hook");
            lua.lua_setfield(L, row, "type");
            lua.lua_pushinteger(L, @intCast(info.slot));
            lua.lua_setfield(L, row, "slot");
            _ = helpers.pushPtr(L, info.target);
            lua.lua_setfield(L, row, "target");
            lua.lua_pushboolean(L, if (info.enabled) 1 else 0);
            lua.lua_setfield(L, row, "enabled");
            lua.lua_rawseti(L, arr, @intCast(out_idx));
            out_idx += 1;
        }
    }

    for (0..attach_trampoline.MAX_ATTACH_SLOTS) |i| {
        if (attach_trampoline.readSlotInfo(i)) |info| {
            lua.lua_createtable(L, 0, 4);
            const row = lua.lua_gettop(L);
            lua.lua_pushstring(L, "attach");
            lua.lua_setfield(L, row, "type");
            lua.lua_pushinteger(L, @intCast(info.slot));
            lua.lua_setfield(L, row, "slot");
            _ = helpers.pushPtr(L, info.target);
            lua.lua_setfield(L, row, "target");
            lua.lua_pushboolean(L, if (info.enabled) 1 else 0);
            lua.lua_setfield(L, row, "enabled");
            lua.lua_rawseti(L, arr, @intCast(out_idx));
            out_idx += 1;
        }
    }

    for (g_got_hooks, 0..) |opt_entry, idx| {
        if (opt_entry) |e| {
            lua.lua_createtable(L, 0, 6);
            const row = lua.lua_gettop(L);
            lua.lua_pushstring(L, "got");
            lua.lua_setfield(L, row, "type");
            lua.lua_pushinteger(L, @intCast(idx));
            lua.lua_setfield(L, row, "slot");
            _ = helpers.pushPtr(L, e.got_addr);
            lua.lua_setfield(L, row, "target");
            lua.lua_pushlstring(L, &e.module_buf, e.module_len);
            lua.lua_setfield(L, row, "module");
            lua.lua_pushlstring(L, &e.sym_buf, e.sym_len);
            lua.lua_setfield(L, row, "symbol");
            lua.lua_pushboolean(L, if (e.enabled) 1 else 0);
            lua.lua_setfield(L, row, "enabled");
            lua.lua_rawseti(L, arr, @intCast(out_idx));
            out_idx += 1;
        }
    }

    return 1;
}

// ==================== JNI RegisterNatives 动态监听 ====================

const RegisterNativesFn = *const fn ([*c]jni.JNIEnv, jni.jclass, [*c]const jni.JNINativeMethod, jni.jint) callconv(.c) jni.jint;

var g_jni_functions: ?*const jni.struct_JNINativeInterface = null;
var g_jni_register_natives_ptr: ?*const anyopaque = null;
var g_orig_register_natives: ?RegisterNativesFn = null;
var g_reg_natives_hooked: bool = false;
var g_reg_natives_enabled: bool = false;
var g_reg_natives_unhooked: bool = true;
var g_reg_natives_cb_ref: c_int = lua.LUA_NOREF;
var g_reg_natives_filter_buf: [256]u8 = @splat(0);
var g_reg_natives_filter_len: usize = 0;
var g_reg_natives_gen: u64 = 0;

threadlocal var tl_in_reg_natives: bool = false;

pub fn initJniRegisterNatives(env: [*c]jni.JNIEnv) void {
    if (env == null) return;
    if (g_jni_functions == null) {
        g_jni_functions = env.*;
    }
    if (g_jni_register_natives_ptr != null) return;
    if (env.*.*.RegisterNatives) |fn_ptr| {
        g_jni_register_natives_ptr = @ptrCast(fn_ptr);
    }
}

fn resolveJniFuncByName(name: []const u8) ?*anyopaque {
    const tbl = g_jni_functions orelse return null;
    inline for (@typeInfo(jni.struct_JNINativeInterface).@"struct".field_names) |fname| {
        if (!std.mem.startsWith(u8, fname, "reserved")) {
            if (std.mem.eql(u8, name, fname)) {
                if (@field(tbl.*, fname)) |fp| {
                    return @ptrCast(@constCast(fp));
                }
                return null;
            }
        }
    }
    return null;
}

/// Native.jniAddr(name) -> Ptr | nil
fn l_jni_addr(L: ?*lua.lua_State) callconv(.c) c_int {
    var nlen: usize = 0;
    const nptr = lua.luaL_checklstring(L, 1, &nlen);
    const name = nptr[0..nlen];
    if (g_jni_functions == null) {
        lua.lua_pushnil(L);
        return 1;
    }
    const target = resolveJniFuncByName(name) orelse {
        lua.lua_pushnil(L);
        return 1;
    };
    return helpers.pushPtr(L, @intFromPtr(target));
}

/// Native.jniList([filter]) -> { { name, addr, index }, ... }
fn l_jni_list(L: ?*lua.lua_State) callconv(.c) c_int {
    var filter: ?[]const u8 = null;
    if (!lua.lua_isnoneornil(L, 1)) {
        var flen: usize = 0;
        const fptr = lua.luaL_checklstring(L, 1, &flen);
        if (flen > 0) filter = fptr[0..flen];
    }

    lua.lua_createtable(L, 0, 0);
    const arr_idx = lua.lua_gettop(L);
    const tbl = g_jni_functions orelse return 1;

    var out_idx: c_int = 1;
    inline for (@typeInfo(jni.struct_JNINativeInterface).@"struct".field_names, 0..) |fname, slot| {
        if (!std.mem.startsWith(u8, fname, "reserved")) {
            const matched = if (filter) |flt| std.mem.indexOf(u8, fname, flt) != null else true;
            if (matched) {
                if (@field(tbl.*, fname)) |fp| {
                    const addr = @intFromPtr(@as(*const anyopaque, @ptrCast(fp)));
                    lua.lua_createtable(L, 0, 3);
                    const row = lua.lua_gettop(L);
                    lua.lua_pushlstring(L, fname.ptr, fname.len);
                    lua.lua_setfield(L, row, "name");
                    _ = helpers.pushPtr(L, addr);
                    lua.lua_setfield(L, row, "addr");
                    lua.lua_pushinteger(L, @intCast(slot));
                    lua.lua_setfield(L, row, "index");
                    lua.lua_rawseti(L, arr_idx, out_idx);
                    out_idx += 1;
                }
            }
        }
    }
    return 1;
}

/// Native.hookJni(name, cbOrOptsOrSig, [fakeOrGuard], [guard]) -> HookHandle
fn l_hook_jni(L: ?*lua.lua_State) callconv(.c) c_int {
    if (g_jni_functions == null) {
        return lua.luaL_error(L, "JNIEnv function table is not initialized yet");
    }
    var nlen: usize = 0;
    const nptr = lua.luaL_checklstring(L, 1, &nlen);
    const name = nptr[0..nlen];
    const target = resolveJniFuncByName(name) orelse {
        return lua.luaL_error(L, "unknown or null JNINativeInterface function: %s", nptr);
    };

    var label_buf: [96]u8 = undefined;
    const label = std.fmt.bufPrint(&label_buf, "jni:{s}", .{name}) catch name;

    if (lua.lua_type(L, 2) == lua.LUA_TSTRING) {
        return installHookWithOpts(L, target, 2, 3, 4, true, label);
    }
    return installAttachWithOpts(L, target, 2, 3, true, label);
}

fn readJniClassName(env: [*c]jni.JNIEnv, clazz: jni.jclass, buf: *[256]u8) []const u8 {
    if (env == null or clazz == null) return "<null>";
    if (env.*.*.PushLocalFrame.?(env, 8) != jni.JNI_OK) return "<unknown>";
    defer _ = env.*.*.PopLocalFrame.?(env, null);

    const cls_cls = env.*.*.FindClass.?(env, "java/lang/Class") orelse {
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        return "<unknown>";
    };
    const mid_get_name = env.*.*.GetMethodID.?(env, cls_cls, "getName", "()Ljava/lang/String;") orelse {
        if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
        return "<unknown>";
    };
    const jname = env.*.*.CallObjectMethod.?(env, clazz, mid_get_name);
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        env.*.*.ExceptionClear.?(env);
        return "<unknown>";
    }
    if (jname == null) return "<unknown>";

    const cptr = env.*.*.GetStringUTFChars.?(env, jname, null) orelse return "<unknown>";
    defer env.*.*.ReleaseStringUTFChars.?(env, jname, cptr);

    const span = std.mem.span(@as([*:0]const u8, @ptrCast(cptr)));
    const n = @min(span.len, buf.len);
    @memcpy(buf[0..n], span[0..n]);
    return buf[0..n];
}

fn resolveModShortText(addr: usize, buf: *[256]u8) []const u8 {
    if (addr == 0) return "0x0";
    var dl_info: bionic.DlInfo = .{};
    if (bionic.dladdr(@ptrFromInt(addr), &dl_info) != 0) {
        if (dl_info.dli_fname) |cf| {
            const p = std.mem.span(cf);
            const mod = if (std.mem.lastIndexOfScalar(u8, p, '/')) |i| p[i + 1 ..] else p;
            const base = if (dl_info.dli_fbase) |fb| @intFromPtr(fb) else 0;
            const off = if (base != 0 and addr >= base) addr - base else 0;
            return std.fmt.bufPrint(buf, "{s}+0x{x}", .{ mod, off }) catch "0x0";
        }
    }
    if (memory.maps.findMapByAddress(addr)) |m| {
        const p = m.pathname();
        const mod = if (std.mem.lastIndexOfScalar(u8, p, '/')) |i| p[i + 1 ..] else p;
        const off = if (addr >= m.start) addr - m.start else 0;
        if (mod.len > 0) return std.fmt.bufPrint(buf, "{s}+0x{x}", .{ mod, off }) catch "0x0";
    }
    return std.fmt.bufPrint(buf, "0x{x}", .{addr}) catch "0x0";
}

fn regNativesProxy(
    env: [*c]jni.JNIEnv,
    clazz: jni.jclass,
    methods: [*c]const jni.JNINativeMethod,
    n_methods: jni.jint,
) callconv(.c) jni.jint {
    const orig = g_orig_register_natives orelse return -1;
    if (tl_in_reg_natives) {
        return orig(env, clazz, methods, n_methods);
    }
    tl_in_reg_natives = true;
    defer tl_in_reg_natives = false;

    const rc = orig(env, clazz, methods, n_methods);
    if (!g_reg_natives_enabled or n_methods <= 0 or methods == null) {
        return rc;
    }

    var cls_buf: [256]u8 = undefined;
    const cls_name = readJniClassName(env, clazz, &cls_buf);
    if (g_reg_natives_filter_len > 0) {
        const filter = g_reg_natives_filter_buf[0..g_reg_natives_filter_len];
        if (std.mem.indexOf(u8, cls_name, filter) == null) {
            return rc;
        }
    }

    const count: usize = @intCast(n_methods);
    if (g_reg_natives_cb_ref == lua.LUA_NOREF) {
        var mod_buf: [256]u8 = undefined;
        for (0..count) |i| {
            const m = methods[i];
            const mname = if (m.name != null) std.mem.span(m.name) else "?";
            const msig = if (m.signature != null) std.mem.span(m.signature) else "?";
            const addr: usize = if (m.fnPtr != null) @intFromPtr(m.fnPtr) else 0;
            const loc = resolveModShortText(addr, &mod_buf);
            log.i(TAG, "[RegisterNatives] {s}.{s}{s} -> {s} (rc={d})", .{ cls_name, mname, msig, loc, rc });
        }
        return rc;
    }

    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return rc;
    if (lua.lua_checkstack(L, 16) == 0) return rc;
    const base_top = lua.lua_gettop(L);
    defer lua.lua_settop(L, base_top);

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, g_reg_natives_cb_ref);
    if (!lua.lua_isfunction(L, -1)) return rc;

    lua.lua_pushlstring(L, cls_name.ptr, cls_name.len);
    lua.lua_createtable(L, @intCast(count), 0);
    const arr_idx = lua.lua_gettop(L);
    for (0..count) |i| {
        const m = methods[i];
        const mname = if (m.name != null) std.mem.span(m.name) else "";
        const msig = if (m.signature != null) std.mem.span(m.signature) else "";
        const addr: usize = if (m.fnPtr != null) @intFromPtr(m.fnPtr) else 0;

        lua.lua_createtable(L, 0, 5);
        const row = lua.lua_gettop(L);

        lua.lua_pushlstring(L, mname.ptr, mname.len);
        lua.lua_setfield(L, row, "name");

        lua.lua_pushlstring(L, msig.ptr, msig.len);
        lua.lua_setfield(L, row, "sig");
        lua.lua_pushlstring(L, msig.ptr, msig.len);
        lua.lua_setfield(L, row, "signature");

        _ = helpers.pushPtrRaw(L, addr);
        lua.lua_setfield(L, row, "fnPtr");

        _ = helpers.pushResolvedAddrTable(L, addr);
        lua.lua_setfield(L, row, "resolved");

        lua.lua_rawseti(L, arr_idx, @intCast(i + 1));
    }
    lua.lua_pushinteger(L, rc);

    if (lua.lua_pcall(L, 3, 0, 0) != lua.LUA_OK) {
        var err_len: usize = 0;
        const err_ptr = lua.lua_tolstring(L, -1, &err_len);
        const err = if (err_ptr != null and err_len > 0) err_ptr[0..err_len] else "unknown";
        log.eThrottled(TAG, "[Native.hookRegisterNatives] callback error", err);
    }
    return rc;
}

fn checkRegNativesGen(L: ?*lua.lua_State, idx: c_int) ?u64 {
    if (!lua.lua_istable(L, idx)) return null;
    lua.lua_getfield(L, idx, "_gen");
    const has = lua.lua_isnumber(L, -1) != 0;
    const gen: u64 = if (has) @intFromFloat(lua.lua_tonumber(L, -1)) else 0;
    lua.lua_pop(L, 1);
    if (!has or gen != g_reg_natives_gen) return null;
    return gen;
}

fn l_reg_natives_is_enabled(L: ?*lua.lua_State) callconv(.c) c_int {
    const valid = checkRegNativesGen(L, 1) != null;
    lua.lua_pushboolean(L, if (valid and !g_reg_natives_unhooked and g_reg_natives_enabled) 1 else 0);
    return 1;
}

fn l_reg_natives_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    const valid = checkRegNativesGen(L, 1) != null;
    lua.lua_pushboolean(L, if (!valid or g_reg_natives_unhooked) 1 else 0);
    return 1;
}

fn l_reg_natives_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkRegNativesGen(L, 1) == null) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    if (lua.lua_gettop(L) < 2 or lua.lua_isnil(L, 2)) {
        lua.lua_pushboolean(L, if (!g_reg_natives_unhooked and g_reg_natives_enabled) 1 else 0);
        return 1;
    }
    if (g_reg_natives_unhooked) {
        lua.lua_pushboolean(L, 0);
        return 1;
    }
    g_reg_natives_enabled = lua.lua_toboolean(L, 2) != 0;
    lua.lua_pushboolean(L, 1);
    return 1;
}

fn l_reg_natives_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkRegNativesGen(L, 1) == null or g_reg_natives_unhooked) {
        lua.lua_pushboolean(L, 1);
        return 1;
    }
    g_reg_natives_enabled = false;
    g_reg_natives_unhooked = true;
    g_reg_natives_filter_len = 0;
    if (g_reg_natives_cb_ref != lua.LUA_NOREF) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, g_reg_natives_cb_ref);
        g_reg_natives_cb_ref = lua.LUA_NOREF;
    }
    if (g_reg_natives_hooked) {
        if (g_jni_register_natives_ptr) |target| {
            if (lsp.unhook_func) |unhook_fn| {
                if (unhook_fn(@constCast(target)) == 0) {
                    g_reg_natives_hooked = false;
                    g_orig_register_natives = null;
                }
            }
        }
    }
    lua.lua_pushboolean(L, 1);
    return 1;
}

/// Native.hookRegisterNatives([cb], [opts]) -> HookHandle
fn l_hook_register_natives(L: ?*lua.lua_State) callconv(.c) c_int {
    const target = g_jni_register_natives_ptr orelse {
        log.e(TAG, "[Native.hookRegisterNatives] JNI RegisterNatives pointer is not initialized", .{});
        return lua.luaL_error(L, "JNI RegisterNatives pointer is not initialized");
    };
    const hook_func = lsp.hook_func orelse {
        log.e(TAG, "[Native.hookRegisterNatives] lsp.hook_func is not initialized", .{});
        return lua.luaL_error(L, "lsp.hook_func is not initialized");
    };

    var cb_idx: ?c_int = null;
    var opts_idx: ?c_int = null;
    const argc = lua.lua_gettop(L);
    if (argc >= 1 and !lua.lua_isnil(L, 1)) {
        if (lua.lua_isfunction(L, 1)) {
            cb_idx = 1;
            if (argc >= 2 and lua.lua_istable(L, 2)) opts_idx = 2;
        } else if (lua.lua_istable(L, 1)) {
            opts_idx = 1;
        } else {
            return lua.luaL_error(L, "usage: Native.hookRegisterNatives([cb], [opts])");
        }
    }

    var filter_slice: []const u8 = "";
    if (opts_idx) |oi| {
        lua.lua_getfield(L, oi, "filter");
        if (lua.lua_isstring(L, -1) != 0) {
            var flen: usize = 0;
            const fptr = lua.lua_tolstring(L, -1, &flen);
            if (fptr != null and flen > 0) filter_slice = fptr[0..flen];
        }
        lua.lua_pop(L, 1);
    }

    if (g_reg_natives_cb_ref != lua.LUA_NOREF) {
        lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, g_reg_natives_cb_ref);
        g_reg_natives_cb_ref = lua.LUA_NOREF;
    }
    if (cb_idx) |ci| {
        lua.lua_pushvalue(L, ci);
        g_reg_natives_cb_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    }

    const fn_copy = @min(filter_slice.len, g_reg_natives_filter_buf.len);
    if (fn_copy > 0) @memcpy(g_reg_natives_filter_buf[0..fn_copy], filter_slice[0..fn_copy]);
    g_reg_natives_filter_len = fn_copy;

    if (!g_reg_natives_hooked) {
        var backup_ptr: ?*anyopaque = null;
        const res = hook_func(@constCast(target), @ptrCast(&regNativesProxy), &backup_ptr);
        if (res != 0 or backup_ptr == null) {
            if (g_reg_natives_cb_ref != lua.LUA_NOREF) {
                lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, g_reg_natives_cb_ref);
                g_reg_natives_cb_ref = lua.LUA_NOREF;
            }
            log.e(TAG, "[Native.hookRegisterNatives] hook_func failed rc={d}", .{res});
            return lua.luaL_error(L, "Native.hookRegisterNatives failed with code: %d", res);
        }
        g_orig_register_natives = @ptrCast(@alignCast(backup_ptr));
        g_reg_natives_hooked = true;
    }

    g_reg_natives_gen +%= 1;
    g_reg_natives_enabled = true;
    g_reg_natives_unhooked = false;

    lua.lua_createtable(L, 0, 5);
    const h = lua.lua_gettop(L);
    lua.lua_pushnumber(L, @floatFromInt(g_reg_natives_gen));
    lua.lua_setfield(L, h, "_gen");
    lua.lua_pushcfunction(L, l_reg_natives_unhook);
    lua.lua_setfield(L, h, "unhook");
    lua.lua_pushcfunction(L, l_reg_natives_enable);
    lua.lua_setfield(L, h, "enable");
    lua.lua_pushcfunction(L, l_reg_natives_is_enabled);
    lua.lua_setfield(L, h, "isEnabled");
    lua.lua_pushcfunction(L, l_reg_natives_is_unhooked);
    lua.lua_setfield(L, h, "isUnhooked");
    helpers.registerSessionResource(L, "native_regnatives", h, if (filter_slice.len > 0) filter_slice else "RegisterNatives");
    return 1;
}

// ==================== 实验性内存页断点 Native.watch / ptr:watch ====================

const WatchHandleUd = struct {
    slot: usize,
};

fn checkWatchHandle(L: ?*lua.lua_State, idx: c_int) ?*WatchHandleUd {
    const raw = lua.luaL_checkudata(L, idx, WATCH_MT_NAME) orelse return null;
    return @ptrCast(@alignCast(raw));
}

fn l_watch_unhook(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkWatchHandle(L, 1) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    const ok = watchpoint.removeWatch(ud.slot, L);
    lua.lua_pushboolean(L, if (ok) 1 else 0);
    return 1;
}

fn l_watch_enable(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkWatchHandle(L, 1) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    if (lua.lua_gettop(L) < 2 or lua.lua_isnil(L, 2)) {
        lua.lua_pushboolean(L, if (watchpoint.isWatchActive(ud.slot)) 1 else 0);
        return 1;
    }
    const en = lua.lua_toboolean(L, 2) != 0;
    lua.lua_pushboolean(L, if (watchpoint.setWatchEnabled(ud.slot, en)) 1 else 0);
    return 1;
}

fn l_watch_is_enabled(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkWatchHandle(L, 1) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (watchpoint.isWatchActive(ud.slot)) 1 else 0);
    return 1;
}

fn l_watch_is_unhooked(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkWatchHandle(L, 1) orelse {
        lua.lua_pushboolean(L, 1);
        return 1;
    };
    lua.lua_pushboolean(L, if (watchpoint.isWatchRemoved(ud.slot)) 1 else 0);
    return 1;
}

fn l_watch_hits(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkWatchHandle(L, 1) orelse {
        lua.lua_pushinteger(L, 0);
        return 1;
    };
    lua.lua_pushinteger(L, @intCast(watchpoint.watchHits(ud.slot)));
    return 1;
}

fn l_watch_rearm(L: ?*lua.lua_State) callconv(.c) c_int {
    const ud = checkWatchHandle(L, 1) orelse {
        lua.lua_pushboolean(L, 0);
        return 1;
    };
    lua.lua_pushboolean(L, if (watchpoint.rearmWatch(ud.slot)) 1 else 0);
    return 1;
}

fn l_watch_backend(L: ?*lua.lua_State) callconv(.c) c_int {
    if (checkWatchHandle(L, 1) == null) {
        lua.lua_pushnil(L);
        return 1;
    }
    lua.lua_pushstring(L, "pageguard");
    return 1;
}

fn ensureWatchMetatable(L: ?*lua.lua_State) void {
    if (lua.luaL_newmetatable(L, WATCH_MT_NAME) != 0) {
        const mt = lua.lua_gettop(L);
        lua.lua_createtable(L, 0, 9);
        const idx = lua.lua_gettop(L);
        lua.lua_pushcfunction(L, l_watch_unhook);
        lua.lua_setfield(L, idx, "unhook");
        lua.lua_pushcfunction(L, l_watch_unhook);
        lua.lua_setfield(L, idx, "stop");
        lua.lua_pushcfunction(L, l_watch_enable);
        lua.lua_setfield(L, idx, "enable");
        lua.lua_pushcfunction(L, l_watch_is_enabled);
        lua.lua_setfield(L, idx, "isEnabled");
        lua.lua_pushcfunction(L, l_watch_is_unhooked);
        lua.lua_setfield(L, idx, "isUnhooked");
        lua.lua_pushcfunction(L, l_watch_hits);
        lua.lua_setfield(L, idx, "hits");
        lua.lua_pushcfunction(L, l_watch_rearm);
        lua.lua_setfield(L, idx, "rearm");
        lua.lua_pushcfunction(L, l_watch_backend);
        lua.lua_setfield(L, idx, "backend");
        lua.lua_setfield(L, mt, "__index");
    }
    lua.lua_pop(L, 1);
}

fn onWatchDispatchLua(ev: watchpoint.WatchEvent, cb_ref: c_int) void {
    if (cb_ref == lua.LUA_NOREF) {
        var abuf: [256]u8 = undefined;
        const pc_sym = helpers.formatAddrAnnotation(ev.pc, &abuf) orelse "unknown";
        log.i(TAG, "[Native.watch] hit #{d} mode={s} tid={d} fault=0x{x} pc=0x{x} ({s})", .{
            ev.hit_seq,
            ev.mode.name(),
            ev.tid,
            ev.fault_addr,
            ev.pc,
            pc_sym,
        });
        return;
    }

    lua_engine.lock();
    defer lua_engine.unlock();

    const L = lua_engine.getThreadState() orelse return;
    if (lua.lua_checkstack(L, 16) == 0) return;

    const base_top = lua.lua_gettop(L);
    defer lua.lua_settop(L, base_top);

    lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, cb_ref);
    if (!lua.lua_isfunction(L, -1)) return;

    lua.lua_createtable(L, 0, 8);
    const tbl = lua.lua_gettop(L);

    _ = helpers.pushPtrRaw(L, ev.watch_addr);
    lua.lua_setfield(L, tbl, "addr");
    _ = helpers.pushPtrRaw(L, ev.fault_addr);
    lua.lua_setfield(L, tbl, "faultAddr");
    _ = helpers.pushPtrRaw(L, ev.pc);
    lua.lua_setfield(L, tbl, "pc");
    _ = helpers.pushPtrRaw(L, ev.lr);
    lua.lua_setfield(L, tbl, "lr");

    lua.lua_pushinteger(L, ev.tid);
    lua.lua_setfield(L, tbl, "tid");
    lua.lua_pushinteger(L, @intCast(ev.hit_seq));
    lua.lua_setfield(L, tbl, "hit");
    lua.lua_pushinteger(L, @intCast(ev.watch_size));
    lua.lua_setfield(L, tbl, "size");
    lua.lua_pushlstring(L, ev.mode.name().ptr, ev.mode.name().len);
    lua.lua_setfield(L, tbl, "mode");
    lua.lua_pushstring(L, "pageguard");
    lua.lua_setfield(L, tbl, "backend");

    if (ev.pc != 0) {
        _ = helpers.pushResolvedAddrTable(L, ev.pc);
        lua.lua_setfield(L, tbl, "resolved");

        if (builtin.cpu.arch == .aarch64) {
            var raw4: [4]u8 = undefined;
            if (memory.io.readBytesSafe(ev.pc, &raw4)) {
                const dec = arm64_disasm.decode(@intCast(ev.pc), std.mem.readInt(u32, &raw4, .little));
                var ibuf: [128]u8 = undefined;
                const itext = dec.formatText(&ibuf);
                lua.lua_pushlstring(L, itext.ptr, itext.len);
                lua.lua_setfield(L, tbl, "insn");
            }
        }
    }

    if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
        var elen: usize = 0;
        const eptr = lua.lua_tolstring(L, -1, &elen);
        const err = if (eptr != null and elen > 0) eptr[0..elen] else "unknown";
        log.eThrottled(TAG, "[Native.watch] callback error", err);
    }
}

fn parseWatchModeStr(s: []const u8) ?watchpoint.WatchMode {
    if (std.ascii.eqlIgnoreCase(s, "w") or std.ascii.eqlIgnoreCase(s, "write")) return .write;
    if (std.ascii.eqlIgnoreCase(s, "r") or std.ascii.eqlIgnoreCase(s, "read")) return .read;
    if (std.ascii.eqlIgnoreCase(s, "rw") or std.ascii.eqlIgnoreCase(s, "read_write") or std.ascii.eqlIgnoreCase(s, "readwrite")) return .read_write;
    return null;
}

/// Native.watch(addr, [sizeOrOpts], [cb]) / ptr:watch([sizeOrOpts], [cb])
fn l_watch(L: ?*lua.lua_State) callconv(.c) c_int {
    const addr = helpers.checkAddr(L, 1) orelse {
        return lua.luaL_error(L, "usage: Native.watch(addr, [sizeOrOpts], [cb])");
    };

    var size: usize = @sizeOf(usize);
    var mode: watchpoint.WatchMode = .write;
    var once = false;
    var max_hits: u32 = 0;
    var cb_idx: ?c_int = null;

    const argc = lua.lua_gettop(L);
    if (argc >= 2 and !lua.lua_isnil(L, 2)) {
        if (lua.lua_isnumber(L, 2) != 0) {
            const s = lua.lua_tointeger(L, 2);
            if (s <= 0) return lua.luaL_error(L, "watch size must be >= 1");
            size = @intCast(s);
            if (argc >= 3 and lua.lua_isfunction(L, 3)) cb_idx = 3;
        } else if (lua.lua_isfunction(L, 2)) {
            cb_idx = 2;
        } else if (lua.lua_istable(L, 2)) {
            lua.lua_getfield(L, 2, "size");
            if (lua.lua_isnumber(L, -1) != 0) {
                const s = lua.lua_tointeger(L, -1);
                if (s > 0) size = @intCast(s);
            }
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "mode");
            if (lua.lua_isstring(L, -1) != 0) {
                var mlen: usize = 0;
                const mptr = lua.lua_tolstring(L, -1, &mlen);
                if (mptr != null and mlen > 0) {
                    mode = parseWatchModeStr(mptr[0..mlen]) orelse return lua.luaL_error(L, "invalid watch mode (expected 'w', 'r', or 'rw')");
                }
            }
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "once");
            if (!lua.lua_isnil(L, -1)) once = lua.lua_toboolean(L, -1) != 0;
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "maxHits");
            if (lua.lua_isnumber(L, -1) != 0) {
                const mh = lua.lua_tointeger(L, -1);
                if (mh > 0) max_hits = @intCast(@min(mh, std.math.maxInt(u32)));
            }
            lua.lua_pop(L, 1);

            lua.lua_getfield(L, 2, "callback");
            if (lua.lua_isfunction(L, -1)) {
                cb_idx = lua.lua_gettop(L);
            } else {
                lua.lua_pop(L, 1);
                lua.lua_getfield(L, 2, "onHit");
                if (lua.lua_isfunction(L, -1)) {
                    cb_idx = lua.lua_gettop(L);
                } else {
                    lua.lua_pop(L, 1);
                }
            }

            if (argc >= 3 and lua.lua_isfunction(L, 3)) {
                cb_idx = 3;
            }
        } else {
            return lua.luaL_error(L, "usage: Native.watch(addr, [sizeOrOpts], [cb])");
        }
    }

    var cb_ref: c_int = lua.LUA_NOREF;
    if (cb_idx) |ci| {
        lua.lua_pushvalue(L, ci);
        cb_ref = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);
    }

    const slot = watchpoint.addWatch(addr, size, mode, once, max_hits, cb_ref) catch |err| {
        if (cb_ref != lua.LUA_NOREF) lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, cb_ref);
        const msg: [*:0]const u8 = switch (err) {
            error.InvalidAddress => "watch address is null or invalid",
            error.InvalidSize => "watch size must be 1..65536",
            error.PageNotFound => "watch target page not mapped",
            error.ExecutablePageForbidden => "refusing to watch executable code page",
            error.InconsistentPagePerms => "watch range spans pages with inconsistent permissions",
            error.InternalOrStackPageForbidden => "refusing to watch Splyra internal or stack page",
            error.PageAlreadyWatched => "target page is already watched by another handle",
            error.NotWritable => "cannot watch mode='w' on non-writable page",
            error.SlotPoolFull => "watchpoint slot pool full (max 16)",
            error.SigactionFailed => "sigaction(SIGSEGV) failed",
            error.DispatcherThreadFailed => "failed to start watchpoint dispatcher thread",
            error.ProtectFailed => "mprotect failed to arm watchpoint page",
        };
        return lua.luaL_error(L, "%s", msg);
    };

    ensureWatchMetatable(L);
    const raw_ud = lua.lua_newuserdata(L, @sizeOf(WatchHandleUd)) orelse {
        _ = watchpoint.removeWatch(slot, L);
        return lua.luaL_error(L, "out of memory allocating WatchHandle");
    };
    const ud: *WatchHandleUd = @ptrCast(@alignCast(raw_ud));
    ud.* = .{ .slot = slot };
    _ = lua.luaL_getmetatable(L, WATCH_MT_NAME);
    _ = lua.lua_setmetatable(L, -2);

    var lbuf: [64]u8 = undefined;
    const label = std.fmt.bufPrint(&lbuf, "watch:0x{x}({s})", .{ addr, mode.name() }) catch "watch";
    helpers.registerSessionResource(L, "native_watch", -1, label);
    return 1;
}

fn installWatchWriteReadHelpers(L: ?*lua.lua_State, native_tbl_idx: c_int) void {
    const src =
        \\return function(Native, ptrMt)
        \\  local function wrapKpmHandle(kh)
        \\    return {
        \\      unhook = function() return kh:unhook() end,
        \\      remove = function() return kh:unhook() end,
        \\      enable = function(_, en) return kh:enable(en) end,
        \\      isEnabled = function() return kh:isEnabled() end,
        \\      isUnhooked = function() return kh:isUnhooked() end,
        \\      hits = function() return kh.hits and kh:hits() or 0 end,
        \\      backend = function() return "kpm" end,
        \\    }
        \\  end
        \\  local function parseArgs(a2, a3, a4)
        \\    local sz, opts, cb = 4, {}, nil
        \\    if type(a2) == "number" then
        \\      sz = a2
        \\      if type(a3) == "function" then cb = a3
        \\      elseif type(a3) == "table" then opts = a3; if type(a4) == "function" then cb = a4 end end
        \\    elseif type(a2) == "function" then
        \\      cb = a2
        \\    elseif type(a2) == "table" then
        \\      opts = a2
        \\      if opts.size then sz = opts.size end
        \\      if type(a3) == "function" then cb = a3 elseif type(opts.callback) == "function" then cb = opts.callback end
        \\    elseif a2 ~= nil then
        \\      error("usage: Native.watchWrite/Read(addr, [sizeOrOpts], [cb])", 3)
        \\    end
        \\    if not cb then
        \\      if type(opts.callback) == "function" then cb = opts.callback
        \\      elseif type(opts.onHit) == "function" then cb = opts.onHit end
        \\    end
        \\    return sz, opts, cb
        \\  end
        \\  local function canTryKpm(addr, sz)
        \\    if sz ~= 1 and sz ~= 2 and sz ~= 4 and sz ~= 8 then return false, nil end
        \\    local hex = tostring(Native.ptr(addr))
        \\    local low = tonumber(hex:sub(-1), 16)
        \\    if not low or (low % sz) ~= 0 then return false, nil end
        \\    local ok, K = pcall(require, "Kernel")
        \\    if not ok or not K or not K.isAvailable or not K.isAvailable() then return false, nil end
        \\    local d = K.diag and K.diag()
        \\    local useKpm = d and (d.hwbpMode or 0) ~= 0 and (d.wrpSlots or 0) > 0
        \\    return useKpm and true or false, K
        \\  end
        \\  local function install(mode, addr, a2, a3, a4)
        \\    local sz, opts, cb = parseArgs(a2, a3, a4)
        \\    local backend = opts.backend or "auto"
        \\    if backend ~= "auto" and backend ~= "kpm" and backend ~= "pageguard" then
        \\      error("invalid watch backend: " .. tostring(backend), 2)
        \\    end
        \\    if backend == "kpm" or backend == "auto" then
        \\      local okK, K = canTryKpm(addr, sz)
        \\      if not okK then
        \\        if backend == "kpm" then error("kpm hwbp backend unavailable or unaligned for size=" .. tostring(sz), 2) end
        \\      else
        \\        local wrappedCb = cb and function(ev)
        \\          local out = {
        \\            addr = ev.addr, faultAddr = ev.addr, pc = ev.pc, lr = ev.lr,
        \\            size = sz, tid = ev.tid, hit = ev.hits or 1, mode = mode,
        \\            backend = "kpm", insn = ev.pc and Native.disasm and Native.disasm(ev.pc, { count = 1 }) or nil,
        \\            resolved = ev.pc and Native.resolve and Native.resolve(ev.pc) or nil,
        \\          }
        \\          cb(out)
        \\        end or nil
        \\        local h, err = K.watchHw(addr, {
        \\          mode = mode, size = sz, tid = opts.tid, once = opts.once,
        \\          allThreads = opts.allThreads, setRegs = opts.setRegs,
        \\        }, wrappedCb)
        \\        if h then return wrapKpmHandle(h) end
        \\        if backend == "kpm" then error(tostring(err or "Kernel.watchHw failed"), 2) end
        \\      end
        \\    end
        \\    return Native.watch(addr, {
        \\      mode = mode, size = sz, once = opts.once, maxHits = opts.maxHits,
        \\    }, cb)
        \\  end
        \\  Native.watchWrite = function(addr, a2, a3, a4) return install("w", addr, a2, a3, a4) end
        \\  Native.watchRead = function(addr, a2, a3, a4) return install("r", addr, a2, a3, a4) end
        \\  if ptrMt and type(ptrMt.__index) == "table" then
        \\    ptrMt.__index.watchWrite = Native.watchWrite
        \\    ptrMt.__index.watchRead = Native.watchRead
        \\  end
        \\end
    ;
    const base_top = lua.lua_gettop(L);
    defer lua.lua_settop(L, base_top);
    if (lua.luaL_loadstring(L, src) == lua.LUA_OK and lua.lua_pcall(L, 0, 1, 0) == lua.LUA_OK) {
        lua.lua_pushvalue(L, native_tbl_idx);
        _ = lua.luaL_getmetatable(L, helpers.PTR_MT_NAME);
        if (lua.lua_pcall(L, 2, 0, 0) != lua.LUA_OK) {
            lua.lua_pop(L, 1);
        }
    }
}
