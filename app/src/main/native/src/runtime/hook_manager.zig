const std = @import("std");
const lua = @import("../head/luajit.zig");
const log = @import("../libs/log.zig");

const TAG: [*:0]const u8 = "Splyra";

const OnLoadListener = struct {
    pattern: [128]u8 = undefined,
    pattern_len: usize = 0,
    cb_ref: c_int = 0,
};

var g_listeners: [32]?OnLoadListener = @splat(null);
var g_listener_count: usize = 0;

/// 由 lua_api 层注入的 Module 构造函数指针，避免 runtime -> lua_api 循环 @import
pub var push_module_fn: ?*const fn (?*lua.lua_State, []const u8, ?*anyopaque) bool = null;

// 线程局部标志：
// 1) tl_in_libc_onload: 当前线程正在执行 Native.onLoad("libc.so", ...) 回调
// 2) tl_libc_bypass_depth: 当前线程已进入 libc Hook / luaPrint 内部，防止 strcmp/fopen/malloc 等递归触发 Hook
threadlocal var tl_in_libc_onload: bool = false;
threadlocal var tl_libc_bypass_depth: u32 = 0;

pub fn isInLibcOnLoad() bool {
    return tl_in_libc_onload;
}

pub fn setInLibcOnLoad(active: bool) bool {
    const prev = tl_in_libc_onload;
    tl_in_libc_onload = active;
    return prev;
}

pub fn enterLibcBypass() void {
    tl_libc_bypass_depth +|= 1;
}

pub fn leaveLibcBypass() void {
    if (tl_libc_bypass_depth > 0) {
        tl_libc_bypass_depth -= 1;
    }
}

pub fn isLibcBypassActive() bool {
    return tl_libc_bypass_depth > 0;
}

pub const RegisterError = error{
    InvalidPatternLength,
    TooManyListeners,
};

/// 注册一个 Native.onLoad 监听器，将 Lua 回调存入注册表防 GC 回收
pub fn registerOnLoad(L: ?*lua.lua_State, pat: []const u8, fn_stack_idx: c_int) RegisterError!void {
    if (pat.len == 0 or pat.len > 128) return error.InvalidPatternLength;
    if (g_listener_count >= g_listeners.len) return error.TooManyListeners;

    lua.lua_pushvalue(L, fn_stack_idx);
    const ref_id = lua.luaL_ref(L, lua.LUA_REGISTRYINDEX);

    var item = OnLoadListener{
        .pattern_len = pat.len,
        .cb_ref = ref_id,
    };
    @memcpy(item.pattern[0..pat.len], pat);

    g_listeners[g_listener_count] = item;
    @atomicStore(usize, &g_listener_count, g_listener_count + 1, .release);
}

/// 快速检查是否注册过任何监听器（避免无关 .so 加载时无谓抢锁）
pub fn hasOnLoadListeners() bool {
    return @atomicLoad(usize, &g_listener_count, .acquire) > 0;
}

/// 清空所有 Native.onLoad 监听器并释放 Lua 回调引用（供 Soft Reset 使用）
pub fn clearOnLoadListeners(L: ?*lua.lua_State) usize {
    const count = @atomicLoad(usize, &g_listener_count, .acquire);
    var cleared: usize = 0;
    for (0..count) |i| {
        if (g_listeners[i]) |item| {
            if (L != null and item.cb_ref != 0 and item.cb_ref != lua.LUA_NOREF) {
                lua.luaL_unref(L, lua.LUA_REGISTRYINDEX, item.cb_ref);
            }
            g_listeners[i] = null;
            cleared += 1;
        }
    }
    @atomicStore(usize, &g_listener_count, 0, .release);
    return cleared;
}

/// 在持有 g_lua_lock 时调用，向匹配的 Native.onLoad 回调分发事件
pub fn dispatchSoLoaded(L: ?*lua.lua_State, so_name: []const u8, handle: ?*anyopaque) void {
    const count = @atomicLoad(usize, &g_listener_count, .acquire);
    const is_libc_so = std.mem.endsWith(u8, so_name, "/libc.so") or std.mem.eql(u8, so_name, "libc.so");

    for (0..count) |i| {
        const item = g_listeners[i] orelse continue;
        const pat = item.pattern[0..item.pattern_len];

        if (std.mem.endsWith(u8, so_name, pat)) {
            const prev_libc = tl_in_libc_onload;
            if (is_libc_so or std.mem.indexOf(u8, pat, "libc.so") != null) {
                tl_in_libc_onload = true;
            }
            defer tl_in_libc_onload = prev_libc;

            lua.lua_rawgeti(L, lua.LUA_REGISTRYINDEX, item.cb_ref);
            if (push_module_fn) |push_mod| {
                if (!push_mod(L, so_name, handle)) {
                    lua.lua_pushnil(L);
                }
            } else {
                lua.lua_pushnil(L);
            }

            if (lua.lua_pcall(L, 1, 0, 0) != lua.LUA_OK) {
                var err_len: usize = 0;
                const err_ptr = lua.lua_tolstring(L, -1, &err_len);
                const err: []const u8 = if (err_ptr != null) err_ptr[0..err_len] else "unknown error";
                log.e(TAG, "Native.onLoad callback error ({s}): {s}", .{ pat, err });
                lua.lua_pop(L, 1);
            }
        }
    }
}
